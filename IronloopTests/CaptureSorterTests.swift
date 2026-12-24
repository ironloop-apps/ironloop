import SwiftData
import XCTest
@testable import Ironloop

final class CaptureSorterTests: XCTestCase {
    /// Several notes in a row each ask for sorting; every call must come back.
    @MainActor
    func testManySortsAtOnceAllFinish() async throws {
        let schema = Schema(AppStore.models)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let done = expectation(description: "every sort came back")
        done.expectedFulfillmentCount = 8
        for _ in 0..<8 {
            Task {
                await CaptureSorter.run(context: container.mainContext)
                done.fulfill()
            }
        }
        await fulfillment(of: [done], timeout: 20)
    }
}
