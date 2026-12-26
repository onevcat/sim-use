// SPDX-License-Identifier: Apache-2.0
@testable import iOSDeviceBackend
import DeviceInputProtocol
import Foundation
import SimUseCore
import Testing

@Suite("Start of the device input helper")
struct IOSDeviceInputTests {
    private static let request = DeviceInputRequest(udid: "u", input: .home)

    /// Runs `send` with a shell script in place of the helper.
    private func send(_ script: String, timeout: Duration = .seconds(20)) async throws -> CommandAdvisory? {
        let helper = FileManager.default.temporaryDirectory.appendingPathComponent("device-input-\(UUID().uuidString)")
        try Data("#!/bin/bash\n\(script)\n".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        defer { try? FileManager.default.removeItem(at: helper) }
        return try await IOSDeviceInput.send(Self.request, helper: helper, timeout: timeout)
    }

    private func failure(_ script: String, timeout: Duration = .seconds(20)) async -> IOSDeviceInputError? {
        do {
            _ = try await send(script, timeout: timeout)
            return nil
        } catch {
            return error as? IOSDeviceInputError
        }
    }

    @Test("the helper gets the shared version and the request")
    func arguments() async throws {
        let received = FileManager.default.temporaryDirectory.appendingPathComponent("device-request-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: received) }
        let advisory = try await send("""
        [[ "$1" == '\(DeviceInputProtocol.version)' && "$2" == send && $# == 3 ]] || exit 9
        printf '%s' "$3" > '\(received.path)'
        echo '{"ok":true,"version":"x","osVersion":"26.7.4"}'
        """)
        #expect(try JSONDecoder().decode(DeviceInputRequest.self, from: Data(contentsOf: received)) == Self.request)
        #expect(advisory == nil)
    }

    @Test("a version of iOS that was not measured gives an advisory", arguments: ["18.6", "28.0"])
    func unverified(version: String) async throws {
        let advisory = try await send(#"echo '{"ok":true,"version":"x","osVersion":"\#(version)"}'"#)
        #expect(advisory?.kind == .unverifiedOSVersion)
        #expect(advisory?.message.contains(version) == true)
    }

    @Test("a refusal keeps its code, text and hint in the JSON error", arguments: [
        "device_locked", "device_not_wired", "stale_orientation", "point_off_screen", "outcome_unknown",
    ])
    func refusal(code: String) async throws {
        let error = try #require(await failure(
            #"echo '{"ok":false,"version":"x","failure":{"code":"\#(code)","message":"M","hint":"H"}}'; exit 1"#))
        let json = String(decoding: try JSONEnvelopeWriter.encodeError(error), as: UTF8.self)
        #expect(json == #"{"code":"\#(code)","error":"M","hint":"H","ok":false}"#)
    }

    @Test("a mixed installation tells how to repair it")
    func mismatch() async throws {
        let error = try #require(await failure(
            #"echo '{"ok":false,"version":"x","failure":{"code":"version_mismatch","message":"A, but B"}}'; exit 78"#))
        #expect(error.errorDescription == "A, but B")
        #expect(error.hint?.contains("reinstall") == true)
    }

    @Test("a missing helper tells how to repair it")
    func missing() async throws {
        await #expect { _ = try await IOSDeviceInput.send(Self.request, helper: URL(fileURLWithPath: "/nonexistent/helper")) } throws: {
            let error = $0 as? IOSDeviceInputError
            return error?.code == "helper_missing" && error?.hint?.contains("reinstall") == true
        }
    }

    @Test("a helper that ends without an answer leaves the result unknown", arguments: [
        ("kill -ABRT $$", "signal 6"), ("exit 3", "exit code 3"), ("echo garbage", "exit code 0"),
    ])
    func noAnswer(script: String, ending: String) async throws {
        let error = try #require(await failure(script))
        #expect(error.code == "outcome_unknown")
        #expect(error.errorDescription?.contains(ending) == true)
    }

    @Test("a helper that hangs is stopped")
    func hang() async throws {
        let error = try #require(await failure("exec sleep 30", timeout: .milliseconds(300)))
        #expect(error.code == "outcome_unknown")
        #expect(error.errorDescription?.contains("signal 15") == true)
    }
}
