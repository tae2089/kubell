import AlertsCore
import Foundation
import Observation

extension ConnectionMode {
    var displayName: String {
        switch self {
        case .direct: "직접 URL"
        case .kubeProxy: "kubectl proxy (자동)"
        }
    }
}

/// App-wide settings shared by every cluster profile.
struct GlobalSettings: Codable, Equatable {
    var pollIntervalSeconds: Int = 30
    var kubectlPath: String = ""

    static let storageKey = "app.settings"

    init() {}

    // The same storage key previously held per-cluster connection fields;
    // decode only what still lives here and ignore the rest.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = GlobalSettings()
        pollIntervalSeconds = try container.decodeIfPresent(Int.self, forKey: .pollIntervalSeconds)
            ?? defaults.pollIntervalSeconds
        kubectlPath = try container.decodeIfPresent(String.self, forKey: .kubectlPath) ?? defaults.kubectlPath
    }

    static func load() -> GlobalSettings {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let settings = try? JSONDecoder().decode(GlobalSettings.self, from: data)
        else { return GlobalSettings() }
        return settings
    }

    func persist() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

/// Pre-profile builds stored one connection in UserDefaults; read once to migrate.
private struct LegacyAppSettings: Decodable {
    var prometheusURLString: String?
    var connectionMode: ConnectionMode?
    var kubeContext: String?
    var kubeNamespace: String?
    var kubeService: String?
    var kubeServicePort: Int?

    static func load() -> LegacyAppSettings? {
        guard let data = UserDefaults.standard.data(forKey: GlobalSettings.storageKey) else { return nil }
        return try? JSONDecoder().decode(LegacyAppSettings.self, from: data)
    }
}

/// One (rule, label set) currently in the firing state.
struct FiringAlert: Identifiable, Hashable {
    var profileID: UUID
    var profileName: String
    var ruleID: UUID
    var ruleName: String
    var labels: [String: String]
    var value: Double?
    var since: Date

    var id: String { "\(profileID)|\(ruleID)|\(labels.sorted { $0.key < $1.key })" }
}

/// An alert event tagged with the cluster it came from.
struct ProfileEvent: Identifiable {
    let id = UUID()
    let profileID: UUID
    let profileName: String
    let event: AlertEvent
}

/// How long a silence lasts, as offered in the UI.
enum SilenceDuration {
    case oneHour
    case oneDay
    case untilResolved
    case forever
}

@MainActor
@Observable
final class AppModel {
    private(set) var profiles: [ClusterProfile] = []
    private(set) var firingAlerts: [FiringAlert] = []
    private(set) var triage = TriageState()
    private(set) var recentEvents: [ProfileEvent] = []
    private(set) var latestSamples: [UUID: [Sample]] = [:]
    private(set) var ruleErrors: [UUID: String] = [:]
    private(set) var connectionErrors: [UUID: String] = [:]
    private(set) var lastPollDate: Date?
    private(set) var storeError: String?

    var selectedProfileID: UUID? {
        didSet {
            UserDefaults.standard.set(selectedProfileID?.uuidString, forKey: "app.selectedProfile")
        }
    }

    var selectedProfile: ClusterProfile? {
        profiles.first { $0.id == selectedProfileID } ?? profiles.first
    }

    var settings: GlobalSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.persist()
            restartPolling()
        }
    }

    private let store: ProfileStore
    private let triageStore: TriageStore
    private let notifier: Notifier
    private var proxies: [UUID: KubeProxyController] = [:]
    private var monitors: [UUID: AlertMonitor] = [:]
    private var pollTask: Task<Void, Never>?

    init(
        store: ProfileStore = .defaultStore(),
        triageStore: TriageStore = .defaultStore(),
        notifier: Notifier = Notifier()
    ) {
        self.store = store
        self.triageStore = triageStore
        self.notifier = notifier
        self.settings = GlobalSettings.load()

        do {
            profiles = try store.load()
        } catch {
            storeError = "profiles.json 읽기 실패: \(error.localizedDescription)"
        }
        triage = (try? triageStore.load()) ?? TriageState()
        triage.pruneExpired(at: Date())
        if profiles.isEmpty, storeError == nil {
            migrateLegacyData()
        }
        if let saved = UserDefaults.standard.string(forKey: "app.selectedProfile"),
           let id = UUID(uuidString: saved),
           profiles.contains(where: { $0.id == id }) {
            selectedProfileID = id
        } else {
            selectedProfileID = profiles.first?.id
        }
        start()
    }

    /// Builds the first profile from the pre-profile rules.json + settings, so
    /// an upgrade keeps the existing cluster and rules. rules.json is left in
    /// place as a backup.
    private func migrateLegacyData() {
        let legacyRules = (try? RuleStore.defaultStore().load()) ?? []
        let legacy = LegacyAppSettings.load()

        var name = "기본 클러스터"
        if let context = legacy?.kubeContext, !context.isEmpty {
            name = context
        }
        let profile = ClusterProfile(
            name: name,
            connectionMode: legacy?.connectionMode ?? .direct,
            prometheusURLString: legacy?.prometheusURLString ?? "http://localhost:9090",
            kubeContext: legacy?.kubeContext ?? "",
            kubeNamespace: legacy?.kubeNamespace ?? "",
            kubeService: legacy?.kubeService ?? "",
            kubeServicePort: legacy?.kubeServicePort ?? 9090,
            rules: legacyRules
        )
        profiles = [profile]
        persistProfiles()
    }

    private var started = false

    func start() {
        guard !started else { return }
        started = true
        notifier.requestPermission()
        restartPolling()
    }

    // MARK: - Profile CRUD

    func saveProfile(_ profile: ClusterProfile) {
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            let connectionChanged = !hasSameConnection(profiles[index], profile)
            profiles[index] = profile
            persistProfiles()
            if connectionChanged {
                reconnectProfile(profile.id)
            }
        } else {
            profiles.append(profile)
            persistProfiles()
            selectedProfileID = profile.id
            reconnectProfile(profile.id)
        }
    }

    func deleteProfile(_ id: UUID) {
        proxies[id]?.stop()
        proxies[id] = nil
        monitors[id] = nil
        connectionErrors[id] = nil
        if let profile = profiles.first(where: { $0.id == id }) {
            for rule in profile.rules {
                latestSamples[rule.id] = nil
                ruleErrors[rule.id] = nil
            }
        }
        firingAlerts.removeAll { $0.profileID == id }
        recentEvents.removeAll { $0.profileID == id }
        profiles.removeAll { $0.id == id }
        persistProfiles()
        triage.silences.removeAll { $0.profileID == id }
        triage.ackedKeys = triage.ackedKeys.filter { !$0.hasPrefix("\(id)|") }
        persistTriage()
        if selectedProfileID == id {
            selectedProfileID = profiles.first?.id
        }
    }

    func clearEvents(profileID: UUID) {
        recentEvents.removeAll { $0.profileID == profileID }
    }

    func setProfileEnabled(_ id: UUID, enabled: Bool) {
        guard var profile = profiles.first(where: { $0.id == id }), profile.isEnabled != enabled else { return }
        profile.isEnabled = enabled
        if let index = profiles.firstIndex(where: { $0.id == id }) {
            profiles[index] = profile
        }
        persistProfiles()
        if !enabled {
            firingAlerts.removeAll { $0.profileID == id }
        }
        reconnectProfile(id)
    }

    private func hasSameConnection(_ a: ClusterProfile, _ b: ClusterProfile) -> Bool {
        a.isEnabled == b.isEnabled
            && a.connectionMode == b.connectionMode
            && a.prometheusURLString == b.prometheusURLString
            && a.kubeContext == b.kubeContext
            && a.kubeNamespace == b.kubeNamespace
            && a.kubeService == b.kubeService
            && a.kubeServicePort == b.kubeServicePort
    }

    private func persistProfiles() {
        do {
            try store.save(profiles)
            storeError = nil
        } catch {
            storeError = "profiles.json 저장 실패: \(error.localizedDescription)"
        }
    }

    // MARK: - Rule CRUD

    func upsert(_ rule: AlertRule, in profileID: UUID) {
        guard let index = profiles.firstIndex(where: { $0.id == profileID }) else { return }
        if let ruleIndex = profiles[index].rules.firstIndex(where: { $0.id == rule.id }) {
            profiles[index].rules[ruleIndex] = rule
        } else {
            profiles[index].rules.append(rule)
        }
        persistProfiles()
    }

    func deleteRule(_ rule: AlertRule, in profileID: UUID) {
        guard let index = profiles.firstIndex(where: { $0.id == profileID }) else { return }
        profiles[index].rules.removeAll { $0.id == rule.id }
        firingAlerts.removeAll { $0.ruleID == rule.id }
        latestSamples[rule.id] = nil
        ruleErrors[rule.id] = nil
        persistProfiles()
        triage.silences.removeAll { $0.ruleID == rule.id }
        triage.ackedKeys = triage.ackedKeys.filter { !$0.contains("|\(rule.id)|") }
        persistTriage()
    }

    // MARK: - Polling

    func restartPolling() {
        pollTask?.cancel()
        pollTask = nil
        for proxy in proxies.values {
            proxy.stop()
        }
        proxies = [:]
        monitors = [:]
        connectionErrors = [:]

        let interval = max(5, settings.pollIntervalSeconds)
        pollTask = Task { [weak self] in
            guard let self else { return }
            await self.connectAll()
            while !Task.isCancelled {
                await self.pollOnce()
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    /// Reconnects a single profile without touching the others' proxies.
    private func reconnectProfile(_ id: UUID) {
        proxies[id]?.stop()
        proxies[id] = nil
        monitors[id] = nil
        connectionErrors[id] = nil
        guard let profile = profiles.first(where: { $0.id == id }), profile.isEnabled else { return }
        Task { [weak self] in
            guard let self else { return }
            await self.connect(profile)
            await self.pollOnce(profileID: id)
        }
    }

    private func connectAll() async {
        for profile in profiles where profile.isEnabled {
            await connect(profile)
        }
    }

    /// Builds the monitor for one profile. Failures land in connectionErrors
    /// keyed by profile, so one broken cluster never blocks the others.
    private func connect(_ profile: ClusterProfile) async {
        switch profile.connectionMode {
        case .direct:
            guard let url = URL(string: profile.prometheusURLString), url.scheme != nil else {
                connectionErrors[profile.id] = "Prometheus URL 형식이 올바르지 않음"
                return
            }
            monitors[profile.id] = AlertMonitor(client: PrometheusClient(baseURL: url))

        case .kubeProxy:
            guard !profile.kubeNamespace.isEmpty, !profile.kubeService.isEmpty else {
                connectionErrors[profile.id] = "네임스페이스/서비스 미지정 — 프로필 편집에서 자동 탐지 실행"
                return
            }
            guard let kubectl = KubeProxyController.findKubectl(explicitPath: settings.kubectlPath) else {
                connectionErrors[profile.id] = KubeProxyError.kubectlNotFound.errorDescription
                return
            }
            let proxy = KubeProxyController()
            do {
                let port = try await proxy.start(kubectlPath: kubectl, context: profile.kubeContext)
                let baseURL = KubectlProxy.serviceProxyURL(
                    localPort: port,
                    namespace: profile.kubeNamespace,
                    service: profile.kubeService,
                    servicePort: profile.kubeServicePort
                )
                proxies[profile.id] = proxy
                monitors[profile.id] = AlertMonitor(client: PrometheusClient(baseURL: baseURL))
            } catch {
                proxy.stop()
                connectionErrors[profile.id] = error.localizedDescription
            }
        }
    }

    /// Polls every connected profile concurrently; pass profileID to poll one.
    func pollOnce(profileID: UUID? = nil) async {
        let targets = profiles
            .filter { $0.isEnabled && (profileID == nil || $0.id == profileID) }
            .compactMap { profile in monitors[profile.id].map { (profile, $0) } }
        guard !targets.isEmpty else { return }

        let outcomes = await withTaskGroup(
            of: (UUID, String, [AlertRule], EvaluationOutcome).self,
            returning: [(UUID, String, [AlertRule], EvaluationOutcome)].self
        ) { group in
            for (profile, monitor) in targets {
                group.addTask {
                    (profile.id, profile.name, profile.rules, await monitor.evaluateOnce(rules: profile.rules))
                }
            }
            var collected: [(UUID, String, [AlertRule], EvaluationOutcome)] = []
            for await result in group {
                collected.append(result)
            }
            return collected
        }

        lastPollDate = Date()
        let pruned = {
            var state = triage
            state.pruneExpired(at: Date())
            return state
        }()
        if pruned != triage {
            triage = pruned
            persistTriage()
        }
        for (id, name, rules, outcome) in outcomes {
            latestSamples.merge(outcome.samples) { _, new in new }
            for rule in rules {
                ruleErrors[rule.id] = outcome.errors[rule.id]
            }
            for event in outcome.events {
                apply(event, profileID: id, profileName: name)
            }
        }
    }

    private func apply(_ event: AlertEvent, profileID: UUID, profileName: String) {
        // Triage decisions are read before cleanup so a silenced/acked resolve
        // stays quiet even though its entries are removed below.
        let silenced = triage.isSilenced(
            profileID: profileID, ruleID: event.ruleID, labels: event.labels, at: Date()
        )
        var shouldNotify = !silenced

        switch event.kind {
        case .fired:
            let alert = FiringAlert(
                profileID: profileID,
                profileName: profileName,
                ruleID: event.ruleID,
                ruleName: event.ruleName,
                labels: event.labels,
                value: event.value,
                since: event.at
            )
            // A relaunch re-fires alerts the user already acknowledged; don't
            // notify again for those.
            if triage.ackedKeys.contains(alert.id) {
                shouldNotify = false
            }
            firingAlerts.removeAll { $0.id == alert.id }
            firingAlerts.append(alert)
        case .resolved:
            let resolvedID = FiringAlert(
                profileID: profileID,
                profileName: profileName,
                ruleID: event.ruleID,
                ruleName: event.ruleName,
                labels: event.labels,
                value: nil,
                since: event.at
            ).id
            firingAlerts.removeAll { $0.id == resolvedID }
            let before = triage
            triage.alertResolved(
                profileID: profileID, ruleID: event.ruleID, labels: event.labels, ackKey: resolvedID
            )
            if triage != before {
                persistTriage()
            }
        }

        recentEvents.insert(ProfileEvent(profileID: profileID, profileName: profileName, event: event), at: 0)
        if recentEvents.count > 200 {
            recentEvents.removeLast(recentEvents.count - 200)
        }
        if shouldNotify {
            notifier.send(event, clusterName: profileName)
        }
    }

    // MARK: - Triage (ack / silence)

    /// Firing alerts minus silenced ones — what the UI lists.
    var visibleFiringAlerts: [FiringAlert] {
        let now = Date()
        return firingAlerts.filter {
            !triage.isSilenced(profileID: $0.profileID, ruleID: $0.ruleID, labels: $0.labels, at: now)
        }
    }

    /// Visible and not yet acknowledged — drives the menubar badge.
    var attentionCount: Int {
        visibleFiringAlerts.count { !isAcked($0) }
    }

    func attentionCount(profileID: UUID) -> Int {
        visibleFiringAlerts.count { $0.profileID == profileID && !isAcked($0) }
    }

    func isAcked(_ alert: FiringAlert) -> Bool {
        triage.ackedKeys.contains(alert.id)
    }

    func markAllRead() {
        let unread = visibleFiringAlerts.filter { !triage.ackedKeys.contains($0.id) }
        guard !unread.isEmpty else { return }
        for alert in unread {
            triage.ackedKeys.insert(alert.id)
        }
        persistTriage()
    }

    func toggleAck(_ alert: FiringAlert) {
        if triage.ackedKeys.contains(alert.id) {
            triage.ackedKeys.remove(alert.id)
        } else {
            triage.ackedKeys.insert(alert.id)
        }
        persistTriage()
    }

    func silence(_ alert: FiringAlert, duration: SilenceDuration) {
        triage.silences.append(Silence(
            profileID: alert.profileID,
            ruleID: alert.ruleID,
            labels: alert.labels,
            until: expiry(for: duration),
            untilResolved: duration == .untilResolved
        ))
        triage.ackedKeys.remove(alert.id)
        persistTriage()
    }

    /// Re-times an existing silence from now, e.g. 1h → 24h.
    func updateSilence(_ id: UUID, duration: SilenceDuration) {
        guard let index = triage.silences.firstIndex(where: { $0.id == id }) else { return }
        triage.silences[index].until = expiry(for: duration)
        triage.silences[index].untilResolved = duration == .untilResolved
        persistTriage()
    }

    private func expiry(for duration: SilenceDuration) -> Date? {
        switch duration {
        case .oneHour: Date().addingTimeInterval(3600)
        case .oneDay: Date().addingTimeInterval(86400)
        case .untilResolved, .forever: nil
        }
    }

    func removeSilence(_ id: UUID) {
        triage.silences.removeAll { $0.id == id }
        persistTriage()
    }

    func activeSilences(for profileID: UUID) -> [Silence] {
        let now = Date()
        return triage.silences.filter { $0.profileID == profileID && $0.isActive(at: now) }
    }

    private func persistTriage() {
        try? triageStore.save(triage)
    }

    func shutdown() {
        pollTask?.cancel()
        for proxy in proxies.values {
            proxy.stop()
        }
    }

    // MARK: - Cluster helpers (used by the profile editor on its draft)

    /// Lens-style auto-detection against the given context. The caller applies
    /// the returned candidate to its draft profile.
    func detectPrometheusService(context: String) async -> (message: String, candidate: PrometheusServiceCandidate?) {
        guard let kubectl = KubeProxyController.findKubectl(explicitPath: settings.kubectlPath) else {
            return (KubeProxyError.kubectlNotFound.errorDescription ?? "kubectl 없음", nil)
        }
        do {
            let candidates = try await KubeProxyController.detectPrometheusServices(
                kubectlPath: kubectl,
                context: context
            )
            guard let first = candidates.first else {
                return ("Prometheus 서비스를 찾지 못함", nil)
            }
            let extras = candidates.count > 1 ? " (후보 \(candidates.count)개 중 첫 번째)" : ""
            return ("발견: \(first.namespace)/\(first.service):\(first.port)\(extras)", first)
        } catch {
            return ("탐지 실패: \(error.localizedDescription)", nil)
        }
    }

    /// Installs the bundled Prometheus stack into the given context and waits
    /// for the deployments. Returns whether connection fields should now point
    /// at the stack.
    func installMetricsStack(context: String) async -> (message: String, installed: Bool) {
        guard let kubectl = KubeProxyController.findKubectl(explicitPath: settings.kubectlPath) else {
            return (KubeProxyError.kubectlNotFound.errorDescription ?? "kubectl 없음", false)
        }
        do {
            _ = try await KubeProxyController.runCommand(
                kubectlPath: kubectl,
                arguments: kubeArguments(["apply", "-f", "-"], context: context),
                stdin: Data(MetricsStack.manifest.utf8)
            )
        } catch {
            return ("설치 실패: \(error.localizedDescription)", false)
        }

        var lastSummary = "기동 대기 중"
        for _ in 0..<18 {
            try? await Task.sleep(for: .seconds(5))
            guard let data = try? await KubeProxyController.runCommand(
                kubectlPath: kubectl,
                arguments: kubeArguments(["get", "deploy", "-n", MetricsStack.namespace, "-o", "json"], context: context)
            ), let status = try? MetricsStack.parseDeploymentStatus(data) else { continue }
            lastSummary = status.summary
            if status.isReady {
                return ("설치 완료 (\(status.summary)) — 연결 설정 적용됨", true)
            }
        }
        return ("설치됨, 아직 기동 중 (\(lastSummary)) — 준비되면 자동으로 붙음", true)
    }

    /// Removes everything the manifest created, cluster-scoped RBAC included.
    func uninstallMetricsStack(context: String) async -> String {
        guard let kubectl = KubeProxyController.findKubectl(explicitPath: settings.kubectlPath) else {
            return KubeProxyError.kubectlNotFound.errorDescription ?? "kubectl 없음"
        }
        do {
            _ = try await KubeProxyController.runCommand(
                kubectlPath: kubectl,
                arguments: kubeArguments(["delete", "-f", "-", "--ignore-not-found=true", "--wait=false"], context: context),
                stdin: Data(MetricsStack.manifest.utf8)
            )
            return "제거 요청 완료 (백그라운드에서 삭제됨)"
        } catch {
            return "제거 실패: \(error.localizedDescription)"
        }
    }

    private func kubeArguments(_ arguments: [String], context: String) -> [String] {
        context.isEmpty ? arguments : ["--context", context] + arguments
    }
}
