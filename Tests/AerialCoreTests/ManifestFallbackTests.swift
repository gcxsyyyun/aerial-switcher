import Foundation
import Testing
@testable import AerialCore

@Suite struct ManifestLocationTests {
    let userManifest = BuiltInFixtures.manifest(BuiltInFixtures.others)
    let systemManifest = BuiltInFixtures.manifest(BuiltInFixtures.goldenGate + BuiltInFixtures.others)

    @Test func usesTheUsersManifest() throws {
        let paths = try BuiltInFixtures.paths(user: userManifest, system: systemManifest)
        let loaded = try Manifest.load(from: paths.manifests)
        #expect(loaded.url == paths.manifest)
        #expect(loaded.sets.map(\.name) == ["Tahoe", "Sequoia"])
    }

    @Test func fallsBackToTheBuiltInManifest() throws {
        let paths = try BuiltInFixtures.paths(system: systemManifest)
        let loaded = try Manifest.load(from: paths.manifests)
        #expect(loaded.url == paths.systemManifest)
        #expect(loaded.sets.map(\.name) == ["Golden Gate", "Tahoe", "Sequoia"])
        // Only read: no copy is put in the user's folder.
        #expect(!FileManager.default.fileExists(atPath: paths.manifest.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: paths.manifest.deletingLastPathComponent().path).isEmpty)
    }

    @Test func fallsBackWhenTheUsersManifestDoesNotParse() throws {
        let paths = try BuiltInFixtures.paths(user: Data("{}".utf8), system: systemManifest)
        #expect(try Manifest.load(from: paths.manifests).url == paths.systemManifest)
    }

    @Test func missingManifestsThrowAClearError() throws {
        let paths = try BuiltInFixtures.paths()
        #expect(throws: AerialError(Manifest.notFound)) { try Manifest.load(from: paths.manifests) }
    }

    @Test func unreadableManifestsSaySo() throws {
        let paths = try BuiltInFixtures.paths(user: Data("{}".utf8))
        #expect(throws: AerialError("The Aerial manifest has an unexpected format.")) { try Manifest.load(from: paths.manifests) }
    }

    @Test func liveSystemManifestPath() {
        #expect(Paths.live.systemManifest.path == "/System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/Resources/entries.json")
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: Paths.live.systemManifest.path)))
    func readsTheRealBuiltInManifest() throws {
        let sets = try Manifest.load(from: Paths.live.systemManifest, preferredLanguages: ["en"])
        // All four Golden Gate Aerials, two of them labeled with raw file names.
        let goldenGate = try #require(sets.first { $0.aerials.contains { $0.id == "6511D2B5-E185-4886-9505-B4004E920D27" } })
        #expect(goldenGate.aerials.map(\.phase) == [.day, .sunset, .evening, .night])
        #expect(!goldenGate.aerials.contains { $0.label.contains("_") })
        // Golden Gate, Tahoe and Sequoia, as in readsTheRealManifest.
        #expect(sets.count >= 3)
    }
}

@Suite struct ShotIDTests {
    @Test func groupsGoldenGateWithRawLabels() throws {
        let goldenGate = try #require(BuiltInFixtures.sets.first { $0.id == "gg" })
        #expect(goldenGate.name == "Golden Gate")
        #expect(goldenGate.aerials.map(\.phase) == [.day, .sunset, .evening, .night])
        #expect(goldenGate.aerials.map(\.label) == ["Golden Gate Day", "Golden Gate Sunset", "Golden Gate Evening", "Golden Gate Night"])
        #expect(goldenGate.aerial(for: .day)?.id == "6511D2B5-E185-4886-9505-B4004E920D27")
    }

    @Test func recognizesRawLabelsWithoutAShotID() throws {
        let assets = BuiltInFixtures.goldenGate.map { asset in asset.filter { $0.key != "shotID" } }
        let goldenGate = try #require(try Manifest.sets(from: BuiltInFixtures.manifest(assets)).first)
        #expect(goldenGate.aerials.map(\.label) == ["Golden Gate Day", "Golden Gate Sunset", "Golden Gate Evening", "Golden Gate Night"])
    }

    @Test func tahoeAndSequoiaAreUnchanged() throws {
        let sets = BuiltInFixtures.sets
        let tahoe = try #require(sets.first { $0.id == "tahoe" })
        #expect(tahoe.name == "Tahoe")
        #expect(tahoe.aerials.map(\.phase) == [.morning, .day, .evening, .night])
        #expect(tahoe.aerials.map(\.label) == ["Tahoe Morning", "Tahoe Day", "Tahoe Evening", "Tahoe Night"])
        let sequoia = try #require(sets.first { $0.id == "sequoia" })
        #expect(sequoia.name == "Sequoia")
        #expect(sequoia.aerials.map(\.phase) == [.sunrise, .morning, .night])
        #expect(sequoia.aerials.map(\.label) == ["Sequoia Sunrise", "Sequoia Morning", "Sequoia Night"])
        #expect(!sets.contains { $0.id == "sonoma" })

        // Without shot IDs only the labels are left, as before: the same sets come out.
        let labelsOnly = BuiltInFixtures.others.map { asset in asset.filter { $0.key != "shotID" } }
        let before = try Manifest.sets(from: BuiltInFixtures.manifest(labelsOnly))
        #expect(before == sets.filter { $0.id != "gg" })
    }

    @Test func shotIDWinsOverAMisleadingLabel() throws {
        let assets = [
            BuiltInFixtures.asset("A", shotID: "TA_L_001", "Tahoe Day", "tahoe"),
            BuiltInFixtures.asset("B", shotID: "TA_D_002", "Tahoe Night", "tahoe"),
        ]
        let tahoe = try #require(try Manifest.sets(from: BuiltInFixtures.manifest(assets)).first)
        #expect(tahoe.aerials.map(\.phase) == [.morning, .night])
        #expect(tahoe.aerials.map(\.label) == ["Tahoe Morning", "Tahoe Night"])
    }
}
