// SPDX-License-Identifier: Apache-2.0
import FBSimulatorControl
import Foundation

/// Spike: asks hit-tests before the search needs them, some at the same time.
///
/// The search does not change: it asks for the same points in the same order and
/// uses each answer at the same step. So on a still screen the result is the
/// result of one hit-test after the other, and only the wait is shorter.
/// `EXP_AHEAD=<k>`: at most k hit-tests at the same time. The default is off.
@MainActor
final class ProbeAhead {
    static let width = ProcessInfo.processInfo.environment["EXP_AHEAD"].flatMap(Int.init) ?? 0
    /// `EXP_GUESS=0`: ask only for points that a region already waits for.
    static let guesses = ProcessInfo.processInfo.environment["EXP_GUESS"] != "0"

    private struct Answer: @unchecked Sendable {
        let hit: [String: Any]?
    }

    private let probe: CollapsedChildrenRecovery.PointProbe
    /// Each lane has its own elements, because two hit-tests can return the same one.
    private var lanes: [ElementStore.Box]
    private var queue: [CheckedContinuation<ElementStore.Box?, Never>] = []
    private var answers: [String: Task<Answer, Never>] = [:]
    private var used = Set<String>()
    private var isClosed = false
    var unused: Int { answers.count - used.count }

    init?(_ probe: @escaping CollapsedChildrenRecovery.PointProbe) {
        guard Self.width > 1, ElementStore.isInstalled else { return nil }
        self.probe = probe
        lanes = (0..<Self.width).map { _ in ElementStore.Box() }
    }

    /// The search will ask for this point.
    func prepare(_ point: CGPoint) {
        let key = Self.key(point)
        guard answers[key] == nil else { return }
        answers[key] = Task {
            guard let lane = await take() else { return Answer(hit: nil) }
            defer { release(lane) }
            return await ElementStore.$current.withValue(lane) { Answer(hit: try? await probe(point)) }
        }
    }

    /// The search will perhaps ask for these points: only when nothing else waits.
    func guess(_ points: some Sequence<CGPoint>) {
        guard Self.guesses else { return }
        var free = Self.width - (answers.count - finished)
        for point in points {
            guard free > 0 else { return }
            guard answers[Self.key(point)] == nil else { continue }
            prepare(point)
            free -= 1
        }
    }
    private var finished = 0

    func answer(_ point: CGPoint) async -> [String: Any]? {
        prepare(point)
        used.insert(Self.key(point))
        return await answers[Self.key(point)]!.value.hit
    }

    /// Hit-tests that did not start yet do not start.
    func close() {
        isClosed = true
        queue.forEach { $0.resume(returning: nil) }
        queue = []
    }

    private func take() async -> ElementStore.Box? {
        if isClosed { return nil }
        if let lane = lanes.popLast() { return lane }
        return await withCheckedContinuation { queue.append($0) }
    }

    private func release(_ lane: ElementStore.Box) {
        finished += 1
        if queue.isEmpty { lanes.append(lane) } else { queue.removeFirst().resume(returning: lane) }
    }

    private static func key(_ point: CGPoint) -> String { "\(point.x),\(point.y)" }
}
