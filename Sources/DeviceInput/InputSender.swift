// SPDX-License-Identifier: Apache-2.0
import DeviceInputProtocol
import FBDeviceHID
import Foundation

/// Sends one input, and refuses it when the device cannot take it now.
struct InputSender {
    let request: DeviceInputRequest

    /// CoreDevice drops an input that is still on its way when the process ends.
    private static let deliveryTime = Duration.milliseconds(500)

    /// The first event of a connection arrives this much later than the ones
    /// after it (0.18 s on an iPad Pro 11, 0.14 s on an iPhone 15 Pro Max).
    /// Without a correction, a press of 0.5 s is too short to be a long press,
    /// and a swipe of 0.3 s takes 0.13 s.
    private static let firstEventLag = 0.15

    /// idb takes only a shorter input.
    private static let longestInput = 4.99

    /// Returns the version of iOS on the device.
    func send() async throws(DeviceInputFailure) -> String {
        let udid = request.udid
        let lockState = Task { try await Self.deviceInfo("lockState", udid: udid) }
        let state = StateBox()
        let hid = DeviceHIDCommands(udid: udid) { [request] details, displays in
            let current = try DeviceState(details: details, displays: displays, lockState: try await lockState.value)
            if let refusal = current.refusal(of: request) { throw refusal }
            await state.set(current)
        }
        do {
            try await perform(with: hid)
        } catch let failure as DeviceInputFailure {
            throw failure
        } catch DeviceHIDError.inputMayHaveApplied(let cause) {
            throw .outcomeUnknown(cause.localizedDescription)
        } catch let error as DeviceHIDError {
            if case .liveUncertain = error { throw .outcomeUnknown(error.localizedDescription) }
            throw DeviceInputFailure(.inputFailed, "\(error.localizedDescription). No input was sent.")
        } catch {
            throw DeviceInputFailure(.inputFailed, "\(error.localizedDescription) No input was sent.")
        }
        guard let before = await state.value else { throw .outcomeUnknown("The state of the device was not checked.") }

        // An unplugged device can lose the input, and CoreDevice does not report it.
        async let delivery: Void? = try? Task.sleep(for: Self.deliveryTime)
        let after = try? DeviceState.connection(details: await Self.deviceInfo("details", udid: udid))
        await delivery
        guard after == before.connection else {
            throw .outcomeUnknown("The connection to the device changed while the input was sent.")
        }
        return before.osVersion
    }

    private func perform(with hid: DeviceHIDCommands) async throws {
        switch request.input {
        case .tap(let point, let hold):
            let duration = hold.map { min($0 + Self.firstEventLag, Self.longestInput) } ?? 0.05
            try await hid.touch(DeviceHIDTouchSequence([
                .down(x: point.x, y: point.y), .delay(duration), .up(x: point.x, y: point.y),
            ]))
        case .swipe(let start, let end, let duration, let delta):
            try await hid.touch(Self.swipe(from: start, to: end, duration: duration, delta: delta))
        case .home:
            try await hid.button(.home)
        }
    }

    /// The recipe of `DeviceHIDTouchSequence.swipe`, with a longer first pause.
    private static func swipe(
        from start: DevicePoint, to end: DevicePoint, duration: Double, delta: Double
    ) throws -> DeviceHIDTouchSequence {
        let distance = hypot(end.x - start.x, end.y - start.y)
        // idb accepts 256 events, and each step is two of them.
        let steps = max(1, min(125, Int(distance / (delta > 0 ? delta : 10))))
        let pause = duration / Double(steps + 2)
        let lag = min(firstEventLag, max(0, longestInput - duration))
        var events: [DeviceHIDTouchEvent] = [.down(x: start.x, y: start.y), .delay(pause + lag)]
        // The end comes twice, so that the finger rests before it lifts.
        for step in Array(1...steps) + [steps] {
            let part = Double(step) / Double(steps)
            events += [.move(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part), .delay(pause)]
        }
        return try DeviceHIDTouchSequence(events + [.up(x: end.x, y: end.y)])
    }

    private actor StateBox {
        private(set) var value: DeviceState?
        func set(_ state: DeviceState) { value = state }
    }

    private static func deviceInfo(_ name: String, udid: String) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(with: Result { try runDevicectl(name, udid: udid) })
            }
        }
    }

    private static func runDevicectl(_ name: String, udid: String) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["devicectl", "device", "info", name, "--device", udid, "--timeout", "10", "--quiet", "--json-output", "-"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw DeviceInputFailure(.deviceUnreadable, "`devicectl device info \(name)` failed with exit code \(process.terminationStatus).")
        }
        return data
    }
}
