// SPDX-License-Identifier: Apache-2.0
import FBSimulatorControl
@testable import iOSSimBackend
import Testing

struct SecondReadTests {
    @Test("two reads that run at the same time each use their own identity")
    @MainActor
    func identityBelongsToTheRead() async {
        /// Makes requests across suspensions, as a tree read does.
        func identities() async -> Set<[UInt64]> {
            var seen = Set<[UInt64]>()
            for _ in 0..<200 {
                let request = FBAXTranslationRequest(kind: .frontmostApplication)
                let retry = request.cloneWithNewToken()
                seen.insert([request.client, UInt64(request.reader)])
                seen.insert([retry.client, UInt64(retry.reader)])
                await Task.yield()
            }
            return seen
        }
        let second = Task { await TwoTreeMerge.asTestClient { await identities() } }
        let first = await identities()
        #expect(first == [[0, 0]])
        #expect(await second.value == [[TwoTreeMerge.testClient, UInt64(TwoTreeMerge.testReader)]])
        #expect(FBAXTranslationRequest(kind: .frontmostApplication).client == 0)
    }
}
