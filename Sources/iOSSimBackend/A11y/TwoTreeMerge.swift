// SPDX-License-Identifier: Apache-2.0
import FBSimulatorControl
import Foundation

/// Spike: adds the elements that an app gives only to a test client.
///
/// An app answers a test client with a deeper tree than other clients: map
/// markers, segments, links in a text, buttons in a group. The deeper tree
/// also has the elements below a sheet or an alert, so a hit-test must find
/// each new element, or an element of its own branch, before it is added.
@MainActor
enum TwoTreeMerge {
    enum Mode: String {
        /// `merge` reads the second tree after the probes, and `confirm` before them.
        case main, xctest, merge, confirm
        static let current = ProcessInfo.processInfo.environment["SIM_USE_SPIKE"].flatMap(Mode.init) ?? .main
    }

    static let testClient: UInt64 = 4
    static let testReader = 2

    /// Only requests that `body` makes have this identity, also when another read runs at the same time.
    static func asTestClient<T>(_ body: () async throws -> T) async rethrows -> T {
        try await FBAXSpike.$client.withValue(testClient) {
            try await FBAXSpike.$reader.withValue(testReader, operation: body)
        }
    }

    struct Node {
        let index: Int
        let parent: Int?
        let raw: [String: Any]
        let frame: CGRect?
        let role: String
        let label: String
        let identifier: String

        /// One tree has the text of a read-only text view in the label, and the other one in the value.
        var text: String {
            role == "AXStaticText" && label.isEmpty ? raw["AXValue"] as? String ?? "" : label
        }

        var isContainer: Bool { ["AXGroup", "AXScrollArea", "AXApplication", "AXWindow", "AXSheet"].contains(role) }
        var isInteractive: Bool {
            ["AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXTextField", "AXTextArea", "AXSlider", "AXPopUpButton",
             "AXSwitch", "AXMenuItem", "AXSecureTextField", "AXCell"].contains(role)
        }
    }

    /// Why an element of the second tree was added or not.
    enum Verdict: String {
        case known, noise, detail, offscreen, same, descendant, ancestor, passThrough, covered, nothing, unknownHit, budget
        var isAdded: Bool { [.same, .descendant, .ancestor, .passThrough].contains(self) }
    }

    struct Outcome {
        /// Leaf elements that only the second tree has and that the hit-test confirmed.
        var added: [Node] = []
        var verdicts: [(Node, Verdict, String)] = []
        var probes = 0
        /// Elements that both trees have at different places: the screen moved
        /// between the two reads, so the trees cannot be put together.
        var moved = 0
        /// The two trees are of different screens.
        var isStale = false
    }

    static func flatten(_ roots: [[String: Any]]) -> [Node] {
        var nodes: [Node] = []
        func visit(_ raw: [String: Any], _ parent: Int?) {
            let index = nodes.count
            let frame = CollapsedChildrenRecovery.rect(of: raw).flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
            nodes.append(Node(index: index, parent: parent, raw: raw, frame: frame, role: raw["role"] as? String ?? "",
                              label: raw["AXLabel"] as? String ?? "", identifier: raw["AXUniqueId"] as? String ?? ""))
            for child in raw["children"] as? [[String: Any]] ?? [] { visit(child, index) }
        }
        roots.forEach { visit($0, nil) }
        return nodes
    }

    static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let shared = a.intersection(b)
        guard !shared.isNull else { return 0 }
        let area = shared.width * shared.height
        return area / (a.width * a.height + b.width * b.height - area)
    }

    static func isSame(_ a: Node, _ b: Node) -> Bool {
        guard let left = a.frame, let right = b.frame else { return false }
        if a.role == "AXStaticText", b.role == a.role, !a.text.isEmpty, a.text == b.text, overlap(left, right) > 0.5 { return true }
        guard a.label == b.label else { return false }
        if a.role == b.role, overlap(left, right) > 0.5 { return true }
        // A row and the control in it can both report the name of the row.
        if a.role == b.role, !a.identifier.isEmpty, a.identifier == b.identifier,
           left.insetBy(dx: -1, dy: -1).contains(right) || right.insetBy(dx: -1, dy: -1).contains(left) { return true }
        // One tree can call the same control a button and the other a cell.
        return !a.label.isEmpty && overlap(left, right) > 0.8
    }

    /// Reads no tree and changes no tree: finds the elements of `extra` to add to `base`.
    static func confirm(
        base: [[String: Any]],
        extra: [[String: Any]],
        display: CGRect,
        maxProbes: Int,
        probe: @escaping CollapsedChildrenRecovery.PointProbe,
        nestedProbe: CollapsedChildrenRecovery.PointProbe
    ) async -> Outcome {
        let known = flatten(base), nodes = flatten(extra)
        var outcome = Outcome()
        func ancestors(_ node: Node) -> [Node] {
            Array(sequence(first: node) { $0.parent.map { nodes[$0] } }.dropFirst())
        }

        outcome.moved = moved(from: known, to: nodes)
        outcome.isStale = !isSameScreen(known, nodes, display: display)
        guard outcome.moved == 0, !outcome.isStale else { return outcome }
        var parents = Set<Int>()  // Controls that contain other controls.
        for node in nodes where node.isInteractive {
            parents.formUnion(ancestors(node).map(\.index))
        }
        var rejected: [(Node, Verdict, String)] = []
        var openContainers: [String: Bool] = [:]

        /// A sheet that does not dim the screen has a container of the size of the
        /// screen. The hit-test stops at the container, but touches go through it.
        /// Its dimming view is there and does not take the hit; when the sheet does
        /// dim the screen, the dimming view itself is the hit.
        func isOpenContainer(_ hit: Node, at point: CGPoint) async -> Bool {
            guard hit.role == "AXGroup", hit.label.isEmpty, let frame = hit.frame, frame.contains(display),
                  let key = CollapsedChildrenRecovery.identityKey(for: hit.raw) else { return false }
            if let answer = openContainers[key] { return answer }
            outcome.probes += 1
            let children = (try? await nestedProbe(point))?["children"] as? [[String: Any]] ?? []
            let answer = children.contains { child in
                (child["children"] as? [[String: Any]] ?? []).isEmpty
                    && CollapsedChildrenRecovery.rect(of: child)?.contains(display) == true
            }
            openContainers[key] = answer
            return answer
        }

        // Without the rules that need earlier answers, so some of these points are not used.
        let ahead = ProbeAhead(probe)
        defer { ahead?.close() }
        let candidates = ahead == nil ? [] : nodes.filter { node in
            guard node.role != "AXApplication", let frame = node.frame, !node.label.isEmpty || (node.isInteractive && !node.identifier.isEmpty),
                  !node.isContainer, !isScrollBar(node), !(node.label.isEmpty && parents.contains(node.index)),
                  display.contains(CGPoint(x: frame.midX, y: frame.midY)), !known.contains(where: { isSame($0, node) }) else { return false }
            return node.isInteractive || !ancestors(node).contains { $0.isInteractive }
        }

        for node in nodes where node.role != "AXApplication" {
            guard let frame = node.frame, !node.label.isEmpty || (node.isInteractive && !node.identifier.isEmpty) else { continue }
            func note(_ verdict: Verdict, _ hit: String = "") { outcome.verdicts.append((node, verdict, hit)) }
            if known.contains(where: { isSame($0, node) }) || outcome.added.contains(where: { isSame($0, node) }) { note(.known); continue }
            // A container name is not a target, and a scroll bar is not in the default tree on purpose.
            // So is a control without a name that only holds other controls.
            if node.isContainer || isScrollBar(node) || (node.label.isEmpty && parents.contains(node.index)) { note(.noise); continue }
            // The text and the image of a control repeat the control.
            if !node.isInteractive, ancestors(node).contains(where: { parent in
                parent.isInteractive && (known + outcome.added).contains { isSame($0, parent) }
            }) { note(.detail); continue }
            // A covered control covers its parts, and the same control can be in the tree two times.
            if let earlier = rejected.first(where: { past, _, _ in
                isSame(past, node) || ancestors(node).contains { $0.index == past.index }
            }) { note(earlier.1, "no probe: " + earlier.2); continue }
            let center = CGPoint(x: frame.midX, y: frame.midY)
            guard display.contains(center) else { note(.offscreen); continue }
            guard outcome.probes < maxProbes else { note(.budget); continue }
            outcome.probes += 1
            ahead?.prepare(center)
            ahead?.guess(candidates.lazy.filter { $0.index > node.index }.map { CGPoint(x: $0.frame!.midX, y: $0.frame!.midY) })
            let answer = if let ahead { await ahead.answer(center) } else { try? await probe(center) }
            guard let raw = answer, let hit = flatten([raw]).first else {
                note(.nothing); rejected.append((node, .nothing, "")); continue
            }
            let name = "\(hit.role) \(hit.label)"
            if isSame(hit, node) {
                note(.same, name)
            } else if nodes.contains(where: { isSame($0, hit) && ancestors($0).contains { $0.index == node.index } }) {
                note(.descendant, name)
            } else if ancestors(node).contains(where: { !$0.isContainer && isSame($0, hit) }) {
                note(.ancestor, name)
            } else if await isOpenContainer(hit, at: center) {
                note(.passThrough, name)
            } else {
                // A hit that neither tree has means that the screen changed after the trees were read.
                let verdict: Verdict = (nodes + known).contains { isSame($0, hit) } ? .covered : .unknownHit
                note(verdict, name)
                rejected.append((node, verdict, name))
                continue
            }
            outcome.added.append(node)
        }
        return outcome
    }

    /// Compares two reads of the default tree, before and after the second tree.
    static func hasScreenChanged(adding added: [Node], from old: [[String: Any]], to new: [[String: Any]], display: CGRect) -> Bool {
        let before = flatten(old), after = flatten(new)
        // The first tree did not have the elements to add, because only a test client gets them.
        return !isSameScreen(before, after, display: display) || moved(from: before, to: after) > 0
            || added.contains { node in after.contains { isSame($0, node) } }
    }

    /// The entries are flat, and a tree with one more level would not change them.
    static func append(_ added: [Node], to tree: [[String: Any]]) -> [[String: Any]] {
        let known = flatten(tree)
        let new = added.filter { node in !known.contains { isSame($0, node) } }.map { node -> [String: Any] in
            var raw = node.raw
            raw["children"] = [[String: Any]]()
            raw["synthesized"] = true
            raw["testClient"] = true
            return raw
        }
        guard !new.isEmpty, !tree.isEmpty else { return tree }
        var result = tree
        result[0]["children"] = (tree[0]["children"] as? [[String: Any]] ?? []) + new
        return result
    }

    /// The default tree has each real slider, so a slider that only the test client gets is a scroll bar.
    private static func isScrollBar(_ node: Node) -> Bool {
        node.role == "AXSlider" && node.identifier.isEmpty
    }

    /// The test client gets almost all elements of the default tree. When most of
    /// them are not in the second tree, another screen came between the two reads,
    /// and the hit-tests would then add elements of that screen to the old one.
    static func isSameScreen(_ old: [Node], _ new: [Node], display: CGRect) -> Bool {
        if let a = old.first?.raw["pid"] as? NSNumber, let b = new.first?.raw["pid"] as? NSNumber, a != b { return false }
        // The probes also find elements of other processes, and those are not in the second tree.
        let own = old.filter { node in
            node.raw["synthesized"] as? Bool != true && !node.label.isEmpty && !node.isContainer
                && node.frame.map { display.intersects($0) } == true
        }
        let shared = own.count { node in new.contains { isSame($0, node) } }
        return shared * 2 >= own.count
    }

    /// How many elements have one place in each tree, and not the same one.
    static func moved(from old: [Node], to new: [Node]) -> Int {
        func unique(_ nodes: [Node]) -> [String: Node] {
            let named = nodes.filter { $0.frame != nil && !$0.label.isEmpty && !$0.isContainer }
            return Dictionary(grouping: named) { "\($0.role)|\($0.label)|\($0.identifier)" }
                .compactMapValues { $0.count == 1 ? $0[0] : nil }
        }
        let places = unique(new)
        return unique(old).count { key, node in
            guard let other = places[key], let a = node.frame, let b = other.frame, !isSame(node, other) else { return false }
            return abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
        }
    }

    /// `SIM_USE_SPIKE_TREES=<file>`: both trees as they were read, before any probe.
    static func dumpTrees(first: AnyObject, second: AnyObject, display: CGRect) {
        guard let path = ProcessInfo.processInfo.environment["SIM_USE_SPIKE_TREES"] else { return }
        let trees: [String: Any] = ["first": first, "second": second, "display": [display.minX, display.minY, display.width, display.height]]
        guard JSONSerialization.isValidJSONObject(trees) else { return }
        try? JSONSerialization.data(withJSONObject: trees).write(to: URL(fileURLWithPath: path))
    }

    static func dump(_ outcome: Outcome) {
        guard let path = ProcessInfo.processInfo.environment["SIM_USE_SPIKE_DUMP"] else { return }
        let rows = outcome.verdicts.map { node, verdict, hit -> [String: Any] in
            ["role": node.role, "label": node.label, "id": node.identifier, "verdict": verdict.rawValue, "hit": hit,
             "frame": node.frame.map { [$0.minX, $0.minY, $0.width, $0.height] } ?? []]
        }
        let data = try? JSONSerialization.data(withJSONObject: ["probes": outcome.probes, "moved": outcome.moved, "stale": outcome.isStale, "rows": rows], options: [.sortedKeys])
        try? data?.write(to: URL(fileURLWithPath: path))
    }
}
