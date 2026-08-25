import AlertsCore
import Foundation
import Synchronization

enum KubeProxyError: LocalizedError {
    case kubectlNotFound
    case startTimeout(String)
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .kubectlNotFound:
            "kubectl을 찾지 못함. 설정에서 경로를 직접 지정하세요."
        case .startTimeout(let output):
            "kubectl proxy 시작 실패: \(output.isEmpty ? "출력 없음" : output)"
        case .commandFailed(let message):
            message
        }
    }
}

/// Owns the `kubectl proxy` child process and runs one-off kubectl commands.
/// GUI apps get a minimal PATH, so the binary is located by probing known paths.
@MainActor
final class KubeProxyController {
    private var process: Process?
    private(set) var localPort: Int?

    /// GUI apps inherit a minimal PATH; kubeconfig auth plugins (aws,
    /// gke-gcloud-auth-plugin, doodlin2aws, …) often call further tools from
    /// homebrew paths, so prepend them for every kubectl we spawn.
    static func kubectlEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extra = ["/opt/homebrew/bin", "/usr/local/bin"]
        let parts = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
            .split(separator: ":")
            .map(String.init)
        env["PATH"] = (extra.filter { !parts.contains($0) } + parts).joined(separator: ":")
        return env
    }

    static func findKubectl(explicitPath: String) -> String? {
        var candidates = ["/opt/homebrew/bin/kubectl", "/usr/local/bin/kubectl", "/usr/bin/kubectl"]
        if !explicitPath.isEmpty {
            candidates.insert(explicitPath, at: 0)
        }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    var isRunning: Bool {
        process?.isRunning == true
    }

    /// Starts `kubectl proxy -p 0` and returns the local port it bound.
    func start(kubectlPath: String, context: String) async throws -> Int {
        stop()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: kubectlPath)
        var arguments = ["proxy", "-p", "0"]
        if !context.isEmpty {
            arguments = ["--context", context] + arguments
        }
        process.arguments = arguments
        process.environment = Self.kubectlEnvironment()

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        self.process = process

        // First stdout line announces the bound port; give auth plugins time.
        let port: Int? = await withTaskGroup(of: Int?.self) { group in
            group.addTask {
                do {
                    for try await line in stdout.fileHandleForReading.bytes.lines {
                        if let port = KubectlProxy.parsePort(fromOutput: line) {
                            return port
                        }
                    }
                } catch {}
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(15))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }

        guard let port else {
            let errorOutput = String(
                decoding: stderr.fileHandleForReading.availableData,
                as: UTF8.self
            )
            stop()
            throw KubeProxyError.startTimeout(errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        localPort = port
        return port
    }

    func stop() {
        process?.terminate()
        process = nil
        localPort = nil
    }

    /// Runs `kubectl get svc -A -o json` and returns Prometheus-looking services.
    static func detectPrometheusServices(
        kubectlPath: String,
        context: String
    ) async throws -> [PrometheusServiceCandidate] {
        var arguments = ["get", "svc", "-A", "-o", "json", "--request-timeout=15s"]
        if !context.isEmpty {
            arguments = ["--context", context] + arguments
        }
        let data = try await runCommand(kubectlPath: kubectlPath, arguments: arguments, timeout: 20)
        return try PrometheusServiceDetector.candidates(fromServiceListJSON: data)
    }

    /// Runs a one-off kubectl command. Kills the process after `timeout`
    /// seconds — auth plugins on an unreachable cluster otherwise hang for
    /// minutes with no output.
    static func runCommand(
        kubectlPath: String,
        arguments: [String],
        stdin: Data? = nil,
        timeout: TimeInterval = 60
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: kubectlPath)
            process.arguments = arguments
            process.environment = kubectlEnvironment()
            let stdout = Pipe()
            let stderr = Pipe()
            let stdinPipe = stdin.map { _ in Pipe() }
            process.standardOutput = stdout
            process.standardError = stderr
            if let stdinPipe {
                process.standardInput = stdinPipe
            }
            let timedOut = Mutex(false)
            // Drain both pipes while the process runs: output larger than the
            // 64KB pipe buffer would otherwise block kubectl forever.
            let collected = Mutex<(out: Data, err: Data)>((Data(), Data()))
            let drainGroup = DispatchGroup()
            let stdoutHandle = stdout.fileHandleForReading
            let stderrHandle = stderr.fileHandleForReading
            drainGroup.enter()
            DispatchQueue.global().async {
                let data = stdoutHandle.readDataToEndOfFile()
                collected.withLock { $0.out = data }
                drainGroup.leave()
            }
            drainGroup.enter()
            DispatchQueue.global().async {
                let data = stderrHandle.readDataToEndOfFile()
                collected.withLock { $0.err = data }
                drainGroup.leave()
            }
            process.terminationHandler = { finished in
                let status = finished.terminationStatus
                drainGroup.notify(queue: .global()) {
                    if timedOut.withLock({ $0 }) {
                        continuation.resume(throwing: KubeProxyError.commandFailed(
                            "kubectl 응답 없음 (\(Int(timeout))초 초과) — 클러스터 접속/인증 확인"
                        ))
                        return
                    }
                    if status == 0 {
                        continuation.resume(returning: collected.withLock { $0.out })
                    } else {
                        let message = String(decoding: collected.withLock { $0.err }, as: UTF8.self)
                        continuation.resume(throwing: KubeProxyError.commandFailed(
                            message.trimmingCharacters(in: .whitespacesAndNewlines)
                        ))
                    }
                }
            }
            do {
                try process.run()
                if let stdinPipe, let stdin {
                    stdinPipe.fileHandleForWriting.write(stdin)
                    stdinPipe.fileHandleForWriting.closeFile()
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if process.isRunning {
                        timedOut.withLock { $0 = true }
                        process.terminate()
                    }
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
