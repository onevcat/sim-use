// SPDX-License-Identifier: Apache-2.0
import DeviceInputProtocol
import Foundation
import SimUseCore

/// Coordinate and button input for physical devices. sim-use starts
/// `sim-use-device-input` once for each input.
/// Work record: docs/ai/067-device-input-helper/002-coordinate-input.md
public enum IOSDeviceInput {
    /// The input module takes only a shorter input.
    public static let maximumDuration = 5.0

    /// The versions of iOS on which the place of an input was measured.
    static let verifiedVersions: Set<String> = ["26", "27"]

    /// Returns an advisory when the version of iOS was not measured.
    public static func send(_ input: DeviceInputRequest.Input, udid: String) async throws -> CommandAdvisory? {
        guard isAppleSilicon else {
            throw IOSDeviceInputError(DeviceInputFailure(
                .unsupportedHost, "Input for a physical device needs a Mac with Apple silicon."))
        }
        let helper = Bundle.main.executableURL?.resolvingSymlinksInPath()
            .deletingLastPathComponent().appendingPathComponent("sim-use-device-input")
        return try await send(DeviceInputRequest(udid: udid, input: input), helper: helper)
    }

    static func send(_ request: DeviceInputRequest, helper: URL?, timeout: Duration = .seconds(60)) async throws -> CommandAdvisory? {
        guard let helper, FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw IOSDeviceInputError(DeviceInputFailure(
                .helperMissing, "sim-use-device-input is not beside sim-use.", hint: reinstallHint))
        }
        let json = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        let result = try await run(helper, arguments: [DeviceInputProtocol.version, "send", json], timeout: timeout)
        guard let reply = try? JSONDecoder().decode(DeviceInputReply.self, from: result.output) else {
            // For example, dyld stops the helper when the frameworks of two Xcodes are mixed.
            throw IOSDeviceInputError(.outcomeUnknown(
                "sim-use-device-input ended without an answer (\(result.ending)). Run `\(helper.path) \(DeviceInputProtocol.version) check` to test this Mac."))
        }
        if let failure = reply.failure { throw IOSDeviceInputError(failure) }
        guard let version = reply.osVersion, !verifiedVersions.contains(version.components(separatedBy: ".")[0]) else { return nil }
        return CommandAdvisory(
            kind: .unverifiedOSVersion,
            message: "Input was not verified on iOS \(version). Check that it arrived at the correct place.")
    }

    fileprivate static let reinstallHint = """
    Install sim-use again, for example with `brew reinstall sim-use`, or extract the complete release archive again.
    """

    /// True also for an Intel build that Rosetta runs.
    private static var isAppleSilicon: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }

    private static func run(
        _ executable: URL, arguments: [String], timeout: Duration
    ) async throws -> (output: Data, ending: String) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = Task {
            try await Task.sleep(for: timeout)
            process.terminate()
        }
        defer { deadline.cancel() }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let kind = process.terminationReason == .uncaughtSignal ? "signal" : "exit code"
                continuation.resume(returning: (data, "\(kind) \(process.terminationStatus)"))
            }
        }
    }
}

public struct IOSDeviceInputError: LocalizedError, HintProviding, CodeProviding {
    let failure: DeviceInputFailure

    init(_ failure: DeviceInputFailure) { self.failure = failure }

    public var errorDescription: String? { failure.message }

    public var hint: String? {
        failure.code == .versionMismatch ? IOSDeviceInput.reinstallHint : failure.hint
    }

    public var code: String { failure.code.rawValue }
}
