// SPDX-License-Identifier: Apache-2.0
import Foundation
import FBControlCore
import FBSimulatorControl
import FBSimulatorAX
import FBSimulatorBridgeProtocol

@main
struct Study {
    @MainActor
    static func main() async {
        do {
            try await run()
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
    }

    @MainActor
    static func run() async throws {
        let args = CommandLine.arguments
        guard args.count >= 6, ["host", "once", "exclusive", "shared"].contains(args[2]),
              ["unchanged", "on", "off"].contains(args[3]), let count = Int(args[4]), count > 0 else {
            print("read-ax UDID host|exclusive|once|shared unchanged|on|off COUNT PREFIX [delay-ms]")
            exit(2)
        }
        let control = try SimulatorControlBootstrap(configuration: SimulatorControlConfiguration(deviceSetPath: nil, logger: nil))
        guard let simulator = control.set.allSimulators.first(where: { $0.udid == args[1] }) else { exit(2) }
        let host = args[2] == "host"
        let policy: AXBridgePersistence = args[2] == "once" ? .oneShot : args[2] == "shared" ? .shared : .exclusive
        let enabled: Bool? = args[3] == "unchanged" ? nil : args[3] == "on"
        let reader = try simulator.uiAutomation(backend: host ? .accessibility : .axBridge(persistence: policy, frontmostMethod: .windowServer, automationMode: enabled))
        let options = AccessibilityRequestOptions(format: .complete, clientType: host ? .xctest : nil)
        for i in 0..<count {
            let start = DispatchTime.now().uptimeNanoseconds
            let result = try await reader.describe(.frontmost, options: options)
            let data = try result.formattedOutputJSON(format: .complete)
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            try data.write(to: URL(fileURLWithPath: "\(args[5])-\(i).json"))
            print("\(i) \(ms)")
            fflush(stdout)
            if args.count > 6 { try await Task.sleep(nanoseconds: UInt64(args[6])! * 1000000) }
        }
        withExtendedLifetime(control) {}
    }
}
