// SPDX-License-Identifier: Apache-2.0
import FBControlCore
import FBSimulatorControl
import Foundation
import ObjectiveC

/// Spike: a store of platform elements for one read.
///
/// The translation framework keeps all platform elements in one dictionary of a
/// process-wide translator, by process and element id. Two reads that run at the
/// same time then get the same objects, each with the token of the last read that
/// asked, and the dictionary itself is not safe for two threads. With a store of
/// its own, a read shares no element and no dictionary with another read.
enum ElementStore {
    @TaskLocal static var current: Box?
    final class Box: @unchecked Sendable {
        let elements = NSMutableDictionary()
    }

    /// Whether the framework asks this process for the store. False: do not read in parallel.
    static let isInstalled: Bool = {
        guard let kind = NSClassFromString("AXPTranslator_macOS"),
              let method = class_getInstanceMethod(kind, NSSelectorFromString("fakeElementCache")) else { return false }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        let original = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        let replacement: @convention(block) (AnyObject) -> AnyObject? = { translator in
            // The framework calls this on the thread of the read, so the task-local value is that of the read.
            current?.elements ?? original(translator, NSSelectorFromString("fakeElementCache"))?.takeUnretainedValue()
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
        if ProcessInfo.processInfo.environment["EXP_REMOTE"] == "skip" { skipRemoteCheck() }
        return true
    }()

    /// `EXP_REMOTE=skip`: the tree for a test client does not ask whether each element is a remote one.
    /// The framework asks that with a request of its own (attribute 66), and uses the
    /// answer only to replace the role of a remote element with a fixed one.
    private static func skipRemoteCheck() {
        let selector = NSSelectorFromString("_isRemoteElement")
        guard let kind = NSClassFromString("AXPMacPlatformElement"), let method = class_getInstanceMethod(kind, selector) else { return }
        typealias Check = @convention(c) (AnyObject, Selector) -> Bool
        let original = unsafeBitCast(method_getImplementation(method), to: Check.self)
        let replacement: @convention(block) (AnyObject) -> Bool = { element in
            FBAXSpike.client == TwoTreeMerge.testClient ? false : original(element, selector)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }
}

/// Spike: the tree for a test client, read while other reads run.
///
/// `SIM_USE_SPIKE_READ=parallel` starts it together with the first tree.
/// `SIM_USE_SPIKE=confirm` waits for it before the probes, and `merge` after them.
@MainActor
enum SecondRead {
    struct Result: @unchecked Sendable {
        let tree: AnyObject
        let milliseconds: Double
    }

    private struct Target: @unchecked Sendable {
        let simulator: FBSimulator
    }

    private static let environment = ProcessInfo.processInfo.environment
    static let isParallel = environment["SIM_USE_SPIKE_READ"] == "parallel"
    static let isDuringRouting = environment["SIM_USE_SPIKE_READ"] == "routing"

    private static let usesOwnStore = environment["SIM_USE_SPIKE_STORE"] != "shared"

    static func start(_ simulator: FBSimulator) throws -> Task<Result, Error> {
        // Two reads that start together must not both load the frameworks.
        try FBSimulatorControlFrameworkLoader.accessibilityFrameworks.loadPrivateFrameworks(nil)
        if usesOwnStore { precondition(ElementStore.isInstalled) }
        let target = Target(simulator: simulator)
        let pause = environment["SIM_USE_SPIKE_PAUSE"].flatMap(Double.init) ?? 0
        return read(target, client: TwoTreeMerge.testClient, reader: TwoTreeMerge.testReader, pause: pause)
    }

    /// The task takes the identity with it, so it does not change when the caller goes on.
    private static func read(_ target: Target, client: UInt64, reader: Int, pause: Double = 0, isAlone: Bool = false) -> Task<Result, Error> {
        let store = usesOwnStore && !(isAlone && environment["SIM_USE_SPIKE_LOOP_ALONE"] != "own") ? ElementStore.Box() : nil
        return FBAXSpike.$client.withValue(client) {
            FBAXSpike.$reader.withValue(reader) {
                ElementStore.$current.withValue(store) { Task {
                    // For tests: time to change the screen between the two reads.
                    if pause > 0 { try await Task.sleep(nanoseconds: UInt64(pause * 1e9)) }
                    let start = DispatchTime.now()
                    let tree = try await target.simulator.legacyAccessibilityElements(nestedFormat: true)
                    return Result(tree: tree, milliseconds: Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6)
                } }
            }
        }
    }

    /// `SIM_USE_SPIKE_LOOP_PROBES=<widths>`, such as `1,2,4`: 96 hit-tests with that many at the same time.
    private static func compareProbes(_ target: Target) async throws {
        guard let widths = environment["SIM_USE_SPIKE_LOOP_PROBES"]?.split(separator: ",").compactMap({ Int($0) }) else { return }
        let frame = try await target.simulator.frontmostApplicationFrame()
        let points = (0..<96).map { i in
            CGPoint(x: frame.width * (Double(i % 6) + 0.5) / 6, y: frame.height * (Double(i / 6) + 0.5) / 16)
        }
        var expected: [Data]?
        for round in 0..<5 {
            for width in round.isMultiple(of: 2) ? widths : widths.reversed() {
                _ = FBAXSpike.take()
                let begin = DispatchTime.now()
                let answers = try await withThrowingTaskGroup(of: [(Int, Data)].self) { group in
                    for lane in 0..<width {
                        group.addTask {
                            try await FBAXSpike.$reader.withValue(10 + lane) {
                                try await ElementStore.$current.withValue(ElementStore.Box()) {
                                    var found: [(Int, Data)] = []
                                    for i in stride(from: lane, to: points.count, by: width) {
                                        var hit = (try? await target.simulator.legacyAccessibilityElement(at: points[i], nestedFormat: false)) as? [String: Any] ?? [:]
                                        hit["traits"] = (hit["traits"] as? [String])?.sorted()
                                        found.append((i, try JSONSerialization.data(withJSONObject: hit, options: [.sortedKeys])))
                                    }
                                    return found
                                }
                            }
                        }
                    }
                    var all: [(Int, Data)] = []
                    for try await part in group { all += part }
                    return all.sorted { $0.0 < $1.0 }.map(\.1)
                }
                let wall = Double(DispatchTime.now().uptimeNanoseconds - begin.uptimeNanoseconds) / 1e6
                let counts = FBAXSpike.take()
                let reference = expected ?? answers
                expected = reference
                print("[PROBES] width=\(width) wall=\(Int(wall)) different=\(zip(answers, reference).count { $0 != $1 }) empty=\(answers.count { $0.count < 5 })"
                    + " sent=\(counts.sent) crossed=\(counts.crossed) gone=\(counts.gone) late=\(counts.late) none=\(counts.none)")
            }
        }
    }

    /// `SIM_USE_SPIKE_LOOP=<n>`: reads both trees one after the other and at the
    /// same time, `n` times in turns, and compares each tree with the first one.
    static func compareIfAsked(_ simulator: FBSimulator) async throws {
        guard let count = environment["SIM_USE_SPIKE_LOOP"].flatMap(Int.init) else { return }
        _ = try await start(simulator).value
        let target = Target(simulator: simulator)
        func text(_ result: Result) throws -> Data {
            // The traits come from a set, so their order is different in each read.
            func sorted(_ value: Any) -> Any {
                if let list = value as? [Any] { return list.map(sorted) }
                guard var node = value as? [String: Any] else { return value }
                for (key, item) in node { node[key] = (key == "traits" ? (item as? [String])?.sorted() : nil) ?? sorted(item) }
                return node
            }
            return try JSONSerialization.data(withJSONObject: sorted(result.tree), options: [.sortedKeys])
        }
        try await compareProbes(target)
        var expected: [Data] = []
        for round in 0..<count {
            for isParallel in round.isMultiple(of: 2) ? [false, true] : [true, false] {
                _ = FBAXSpike.take()
                let begin = DispatchTime.now()
                let first, second: Result
                if isParallel {
                    let a = read(target, client: 0, reader: 1), b = read(target, client: 4, reader: 2)
                    (first, second) = (try await a.value, try await b.value)
                } else {
                    first = try await read(target, client: 0, reader: 1, isAlone: true).value
                    second = try await read(target, client: 4, reader: 2, isAlone: true).value
                }
                let wall = Double(DispatchTime.now().uptimeNanoseconds - begin.uptimeNanoseconds) / 1e6
                let counts = FBAXSpike.take()
                let trees = [try text(first), try text(second)]
                if expected.isEmpty { expected = trees }
                let same = zip(trees, expected).map { $0 == $1 }
                print("[LOOP] parallel=\(isParallel ? 1 : 0) first=\(Int(first.milliseconds)) second=\(Int(second.milliseconds)) wall=\(Int(wall))"
                    + " same_first=\(same[0] ? 1 : 0) same_second=\(same[1] ? 1 : 0) bytes=\(trees[0].count),\(trees[1].count)"
                    + " sent=\(counts.sent) crossed=\(counts.crossed) gone=\(counts.gone) late=\(counts.late) none=\(counts.none)")
                if let folder = environment["SIM_USE_SPIKE_LOOP_KEEP"], same.contains(false) || round == 0 {
                    for (name, tree) in zip(["first", "second"], trees) {
                        try? tree.write(to: URL(fileURLWithPath: "\(folder)/\(round)-\(isParallel ? "par" : "seq")-\(name).json"))
                    }
                }
            }
        }
    }
}
