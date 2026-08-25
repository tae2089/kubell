import Foundation
import Testing
@testable import AlertsCore

struct TriageTests {
    private let profileID = UUID()
    private let ruleID = UUID()
    private let labels = ["namespace": "default", "pod": "crash-pod", "reason": "CrashLoopBackOff"]

    private func makeSilence(until: Date? = nil, untilResolved: Bool = false) -> Silence {
        Silence(profileID: profileID, ruleID: ruleID, labels: labels, until: until, untilResolved: untilResolved)
    }

    @Test func silenceMatchesOnlyExactIdentity() {
        let silence = makeSilence()
        #expect(silence.matches(profileID: profileID, ruleID: ruleID, labels: labels))
        #expect(!silence.matches(profileID: UUID(), ruleID: ruleID, labels: labels))
        #expect(!silence.matches(profileID: profileID, ruleID: UUID(), labels: labels))
        #expect(!silence.matches(profileID: profileID, ruleID: ruleID, labels: ["pod": "other"]))
    }

    @Test func silenceActivityHonorsUntilDate() {
        let now = Date()
        #expect(makeSilence(until: nil).isActive(at: now))
        #expect(makeSilence(until: now.addingTimeInterval(60)).isActive(at: now))
        #expect(!makeSilence(until: now.addingTimeInterval(-60)).isActive(at: now))
    }

    @Test func stateSilenceCheckSkipsExpiredEntries() {
        let now = Date()
        var state = TriageState()
        state.silences = [makeSilence(until: now.addingTimeInterval(-1))]
        #expect(!state.isSilenced(profileID: profileID, ruleID: ruleID, labels: labels, at: now))

        state.silences = [makeSilence(until: now.addingTimeInterval(3600))]
        #expect(state.isSilenced(profileID: profileID, ruleID: ruleID, labels: labels, at: now))
    }

    @Test func pruneDropsExpiredSilencesOnly() {
        let now = Date()
        var state = TriageState()
        let keep = makeSilence(until: now.addingTimeInterval(3600))
        let forever = makeSilence()
        state.silences = [keep, forever, makeSilence(until: now.addingTimeInterval(-1))]
        state.pruneExpired(at: now)
        #expect(state.silences == [keep, forever])
    }

    @Test func resolvingRemovesOnlyUntilResolvedSilencesForThatAlert() {
        var state = TriageState()
        let untilResolved = makeSilence(untilResolved: true)
        let forever = makeSilence()
        let otherAlert = Silence(profileID: profileID, ruleID: UUID(), labels: labels, untilResolved: true)
        state.silences = [untilResolved, forever, otherAlert]

        state.alertResolved(profileID: profileID, ruleID: ruleID, labels: labels, ackKey: "k")
        #expect(state.silences == [forever, otherAlert])
    }

    @Test func resolvingClearsAckForThatAlert() {
        var state = TriageState()
        state.ackedKeys = ["gone", "stays"]
        state.alertResolved(profileID: profileID, ruleID: ruleID, labels: labels, ackKey: "gone")
        #expect(state.ackedKeys == ["stays"])
    }

    @Test func storeRoundtripAndMissingFileBehavior() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("triage-tests-\(UUID().uuidString)")
        let store = TriageStore(fileURL: dir.appendingPathComponent("triage.json"))

        #expect(try store.load() == TriageState())

        var state = TriageState()
        state.ackedKeys = ["a|b|c"]
        state.silences = [makeSilence(until: Date(timeIntervalSince1970: 1_800_000_000), untilResolved: false)]
        try store.save(state)
        #expect(try store.load() == state)

        try? FileManager.default.removeItem(at: dir)
    }
}
