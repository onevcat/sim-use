// SPDX-License-Identifier: Apache-2.0
//
//  OrderScenes.swift
//  SimUsePlayground
//
//  Experiment only: two layouts that no parameter of the search was chosen on.

import UIKit

final class OrderSceneController: BaselineSceneController {
    private let cards: Bool
    private let content = UIView()

    init(cards: Bool) {
        self.cards = cards
        super.init(scene: cards ? "exp-cards" : "exp-month")
    }

    override func buildScene() {
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            content.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            content.widthAnchor.constraint(equalToConstant: 340),
        ])
        if cards { buildCards() } else { buildMonth() }
    }

    /// Eight small containers of the same size, and a bar.
    private func buildCards() {
        for card in 0..<8 {
            let box = group("Card \(card)", CGRect(x: card % 2 * 174, y: 8 + card / 2 * 130, width: 166, height: 118))
            button("card-\(card)-title", "Title \(card)", CGRect(x: 10, y: 8, width: 100, height: 30), in: box)
            button("card-\(card)-more", "More \(card)", CGRect(x: 132, y: 10, width: 24, height: 24), in: box)
            for index in 0..<3 {
                button("card-\(card)-\(index)", "Action \(card) \(index)",
                       CGRect(x: 12 + index * 50, y: 76, width: 28, height: 28), in: box)
            }
        }
        bar(y: 540)
    }

    /// A month, a list with small buttons at the end of its rows, and a bar.
    private func buildMonth() {
        let month = group("Month", CGRect(x: 0, y: 8, width: 340, height: 240))
        for day in 0..<42 {
            button("day-\(day)", "Day \(day)", CGRect(x: 2 + day % 7 * 48, y: day / 7 * 40, width: 48, height: 40), in: month)
        }
        let list = group("List", CGRect(x: 0, y: 260, width: 340, height: 264))
        for row in 0..<6 {
            button("row-\(row)", "Row \(row)", CGRect(x: 8, y: 4 + row * 44, width: 250, height: 36), in: list)
            button("edit-\(row)", "Edit \(row)", CGRect(x: 270, y: 12 + row * 44, width: 20, height: 20), in: list)
            button("delete-\(row)", "Delete \(row)", CGRect(x: 306, y: 12 + row * 44, width: 20, height: 20), in: list)
        }
        bar(y: 540)
    }

    private func bar(y: Int) {
        let bar = group("Bar", CGRect(x: 0, y: y, width: 340, height: 52))
        for index in 0..<5 {
            button("bar-\(index)", "Bar \(index)", CGRect(x: 14 + index * 66, y: 4, width: 48, height: 44), in: bar)
        }
    }

    private func group(_ name: String, _ frame: CGRect) -> UIView {
        let box = BaselineCollapsedView(frame: frame)
        box.backgroundColor = .secondarySystemBackground
        box.accessibilityLabel = name
        content.addSubview(box)
        return box
    }

    private func button(_ id: String, _ name: String, _ frame: CGRect, in parent: UIView) {
        let button = UIButton(type: .custom)
        button.frame = frame
        button.backgroundColor = .systemTeal
        button.accessibilityLabel = name
        button.accessibilityIdentifier = id
        parent.addSubview(button)
        register(button, id: id, name: name, role: "button", tags: ["collapsed"])
    }
}
