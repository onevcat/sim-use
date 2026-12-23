// SPDX-License-Identifier: Apache-2.0
//
//  SystemScene.swift
//  SimUsePlayground
//
//  One system interface at a time above the buttons of the app. Another
//  process draws most of them, so the app does not know their layout: the
//  answers have only the buttons behind, and `events.jsonl` has what the
//  system told the app after a tap.

import CoreLocation
import PhotosUI
import UIKit
import UserNotifications

enum BaselineSystemInterface: String, CaseIterable {
    case location
    case notifications
    case photos
    case share
    case documents
    case date
}

final class SystemSceneController: BaselineSceneController {
    private let interface: BaselineSystemInterface
    private let location = CLLocationManager()
    private var initialStatus = CLAuthorizationStatus.notDetermined
    private var settled = false

    override var isSettled: Bool { settled }

    init(_ interface: BaselineSystemInterface) {
        self.interface = interface
        super.init(scene: "system-\(interface.rawValue)")
    }

    override func buildScene() {
        for index in 0..<6 {
            let button = UIButton(type: .system)
            button.setTitle("Behind \(index)", for: .normal)
            button.accessibilityIdentifier = "behind-\(index)"
            button.tag = index
            view.addSubview(button)
            register(
                button, id: "behind-\(index)", name: "Behind \(index)", role: "button",
                expect: interface == .date ? .listed : .absent, tags: ["behind"])
        }
    }

    override func viewDidLayoutSubviews() {
        for button in view.subviews.compactMap({ $0 as? UIButton }) {
            button.frame = CGRect(x: 20, y: view.safeAreaInsets.top + 8 + CGFloat(button.tag) * 48, width: 120, height: 40)
        }
        super.viewDidLayoutSubviews()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !settled else { return }
        open()
        // Nothing tells the app when the interface of another process is ready.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.settled = true
            self?.publish()
        }
    }

    private func open() {
        switch interface {
        case .location:
            initialStatus = location.authorizationStatus
            location.delegate = self
            location.requestWhenInUseAuthorization()
        case .notifications:
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                DispatchQueue.main.async { [weak self] in self?.recordTouch(granted ? "allow" : "deny") }
            }
        case .photos:
            let picker = PHPickerViewController(configuration: PHPickerConfiguration())
            picker.delegate = self
            picker.isModalInPresentation = true
            present(picker, animated: false)
        case .share:
            let sheet = UIActivityViewController(activityItems: ["Baseline text"], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = view
            sheet.popoverPresentationController?.sourceRect = CGRect(x: 160, y: 200, width: 1, height: 1)
            sheet.completionWithItemsHandler = { [weak self] activity, completed, _, _ in
                self?.recordTouch(activity.map { "\($0.rawValue):\(completed)" } ?? "closed")
            }
            present(sheet, animated: false)
        case .documents:
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item])
            picker.delegate = self
            picker.isModalInPresentation = true
            present(picker, animated: false)
        case .date:
            let picker = UIDatePicker(frame: CGRect(x: 20, y: view.safeAreaInsets.top + 310, width: 340, height: 330))
            picker.datePickerMode = .date
            picker.preferredDatePickerStyle = .inline
            picker.date = Date(timeIntervalSince1970: 1_781_524_800)
            picker.addAction(UIAction { [weak self, weak picker] _ in
                let day = picker.map { Calendar.current.component(.day, from: $0.date) } ?? 0
                self?.recordTouch("day-\(day)")
            }, for: .valueChanged)
            view.addSubview(picker)
        }
    }
}

extension SystemSceneController: @preconcurrency CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager.authorizationStatus != initialStatus else { return }
        recordTouch("status-\(manager.authorizationStatus.rawValue)")
    }
}

extension SystemSceneController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        recordTouch(results.isEmpty ? "cancel" : "photo")
    }
}

extension SystemSceneController: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        recordTouch("document")
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { recordTouch("cancel") }
}
