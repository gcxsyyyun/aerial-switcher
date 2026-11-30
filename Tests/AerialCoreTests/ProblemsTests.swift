import Foundation
import Testing
@testable import AerialCore

@Suite struct ProblemsTests {
    @Test func aSyncClearsOnlyItsOwnError() {
        var problems = Problems()
        problems.set("No manifest", for: .manifest)
        problems.set("Download failed", for: .download)
        problems.set("Sync failed", for: .sync)
        #expect(problems.first == "No manifest")
        problems.set(nil, for: .sync)
        #expect(problems[.manifest] == "No manifest")
        #expect(problems[.download] == "Download failed")
        problems.set(nil, for: .manifest)
        #expect(problems.first == "Download failed")
        problems.set(nil, for: .download)
        #expect(problems.first == nil)
    }
}
