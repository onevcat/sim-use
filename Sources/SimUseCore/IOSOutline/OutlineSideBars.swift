// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Detects a vertical bar of system chrome along one side of the app —
/// what an iOS 27.1 SDK app shows on the iPhone Duo cover display, and on
/// the inner display in landscape: the back button, trailing toolbar items
/// and the tab bar stacked in a narrow strip (Apple: 84 pt) at the edge.
///
/// The bar is gated on evidence, not on a device table, so a tree without
/// one renders exactly as before:
///
/// 1. An anchor sits in a narrow strip at the edge: the `BackButton`
///    identifier, or a tab item (`RadioButton` / `Tab`) with no sibling
///    tab beside it outside the strip — that is a horizontal tab bar.
/// 2. Vertical chrome in the anchor's column: the back button with at
///    least one more element above or below it, reaching below the top
///    band — a regular navigation bar keeps the status clock and the back
///    button both inside it — or at least two tabs stacked vertically.
/// 3. Content stays clear of the bar's inner edge, except containers
///    (full screen, or a full-width group) and an app header above the bar
///    in the top band. On a regular iPhone the back button and row icons
///    share the leading strip, but every row runs across it. Small content
///    cards do not need a single wide node to prove a bar.
///
/// Side-bar evidence uses the horizontal bounds of full-height content
/// panes. AX child frames can extend past those panes without being visible
/// in the bar; printed frames and hit targets remain unchanged.
///
/// Work records: docs/ai/010-display-routing/002-side-bar-content-overflow.md,
/// docs/ai/010-display-routing/004-remove-wide-content-gate.md.
enum OutlineSideBars {
    enum Edge: String {
        case leading = "Leading"
        case trailing = "Trailing"
    }

    struct Bar: Equatable {
        let edge: Edge
        /// The bar's inner edge: elements at `x <= boundary` (leading) or
        /// `x >= boundary` (trailing) belong to it.
        let boundary: Int

        func contains(_ frame: Outline.Frame) -> Bool {
            guard frame.width <= OutlineSideBars.maxBarWidth else { return false }
            switch edge {
            case .leading: return frame.x + frame.width <= boundary
            case .trailing: return frame.x >= boundary
            }
        }
    }

    struct Item {
        let frame: Outline.Frame
        let role: String?
        let uniqueId: String?
        var contentPanes: [Outline.Frame] = []

        var visibleFrame: Outline.Frame? {
            let left = contentPanes.reduce(frame.x) { max($0, $1.x) }
            let right = contentPanes.reduce(frame.x + frame.width) { min($0, $1.x + $1.width) }
            guard right > left else { return nil }
            return Outline.Frame(x: left, y: frame.y, width: right - left, height: frame.height)
        }
    }

    /// Wider than Apple's 84 pt bar plus its margins; narrow enough that a
    /// content column does not qualify.
    static let maxBarWidth = 120

    private static let anchorRoles: Set<String> = ["RadioButton", "Tab"]

    static func detect(_ items: [Item], screen: Outline.Frame) -> [Bar] {
        guard screen.width > maxBarWidth * 2, screen.height > 0 else { return [] }
        let visibleItems = items.compactMap { item -> Item? in
            guard let frame = item.visibleFrame else { return nil }
            return Item(frame: frame, role: item.role, uniqueId: item.uniqueId)
        }
        return [Edge.leading, .trailing].compactMap { bar(at: $0, items: visibleItems, screen: screen) }
    }

    private static func bar(at edge: Edge, items: [Item], screen: Outline.Frame) -> Bar? {
        func inStrip(_ f: Outline.Frame) -> Bool {
            guard f.width <= maxBarWidth else { return false }
            switch edge {
            case .leading: return f.x + f.width <= maxBarWidth
            case .trailing: return f.x >= screen.width - maxBarWidth
            }
        }
        // A tab with a sibling tab beside it outside the strip is the edge
        // of a horizontal tab bar or a segmented control, not bar chrome.
        func inHorizontalTabRow(_ item: Item) -> Bool {
            guard let role = item.role, anchorRoles.contains(role) else { return false }
            return items.contains { other in
                other.role == role && !inStrip(other.frame) && abs(other.frame.y - item.frame.y) <= 2
            }
        }
        let candidates = items.filter { inStrip($0.frame) && !inHorizontalTabRow($0) }
        let backButtons = candidates.filter { $0.uniqueId == "BackButton" }
        let tabs = candidates.filter { $0.role.map(anchorRoles.contains) == true }
        let anchors = backButtons + tabs
        guard let firstAnchor = anchors.first else { return nil }

        // The bar is one column: the candidates that overlap the anchors
        // horizontally.
        let columnMinX = anchors.map(\.frame.x).min() ?? firstAnchor.frame.x
        let columnMaxX = anchors.map { $0.frame.x + $0.frame.width }.max() ?? firstAnchor.frame.x
        let members = candidates.filter { $0.frame.x < columnMaxX && $0.frame.x + $0.frame.width > columnMinX }
        let backButtonStack = !backButtons.isEmpty
            && isStackedVertically(members.map(\.frame))
            && members.contains { $0.frame.y + $0.frame.height / 2 >= OutlineFormatter.yBandInset }
        let tabStack = isStackedVertically(tabs.map(\.frame))
        guard backButtonStack || tabStack else { return nil }

        let boundary: Int
        switch edge {
        case .leading: boundary = members.map { $0.frame.x + $0.frame.width }.max() ?? 0
        case .trailing: boundary = members.map(\.frame.x).min() ?? screen.width
        }

        // Content stays clear of the bar's edge, except an app header
        // above it in the top band.
        let barTop = members.map(\.frame.y).min() ?? 0
        let content = items.filter { !isContainer($0, screen: screen) }.map(\.frame)
        let headerBottom = min(barTop, OutlineFormatter.yBandInset)
        let crossed = content.contains {
            $0.y + $0.height > headerBottom && $0.x < boundary && $0.x + $0.width > boundary
        }
        guard !crossed else { return nil }
        return Bar(edge: edge, boundary: boundary)
    }

    /// At least two frames whose vertical ranges do not overlap — any
    /// pair, so a tall wrapper around the bar does not hide its items.
    private static func isStackedVertically(_ frames: [Outline.Frame]) -> Bool {
        frames.contains { upper in
            frames.contains { $0.y >= upper.y + upper.height }
        }
    }

    /// Roles that only group other elements. A full-width one (the group a
    /// navigation bar leaves behind when its items move into the bar)
    /// says nothing about where the content ends; a full-width button or
    /// cell does.
    private static let groupingRoles: Set<String> = ["Group", "GenericElement", "ScrollView"]

    /// AX groups are not clipping views in general. A wide, full-height
    /// group aligned with a screen edge is evidence of a content pane;
    /// only its horizontal bounds constrain side-bar evidence.
    static func contentPane(for element: AccessibilityElement, screen: Outline.Frame) -> Outline.Frame? {
        guard let role = element.type, groupingRoles.contains(role), let frame = element.frame,
              screen.width > 0, screen.height > 0 else { return nil }
        let pane = Outline.Frame(
            x: Int(frame.x.rounded()), y: Int(frame.y.rounded()),
            width: Int(frame.width.rounded()), height: Int(frame.height.rounded())
        )
        guard pane.width * 2 >= screen.width, pane.width < screen.width,
              pane.x >= 0, pane.x + pane.width <= screen.width,
              pane.x == 0 || pane.x + pane.width == screen.width,
              pane.y <= 0, pane.y + pane.height >= screen.height else { return nil }
        return pane
    }

    /// A view that spans (nearly) the whole screen — the window, a
    /// full-screen group — or a full-width grouping element.
    private static func isContainer(_ item: Item, screen: Outline.Frame) -> Bool {
        let f = item.frame
        guard f.width * 10 >= screen.width * 9 else { return false }
        return f.height * 10 >= screen.height * 9 || item.role.map(groupingRoles.contains) == true
    }
}
