import Foundation

/// Locations of the macOS wallpaper files this app reads and writes.
/// Injectable so tests can point everything at a temporary directory.
public struct Paths: Sendable {
    /// The manifest copy macOS 26 keeps in the user's Library. It can be newer than the
    /// built-in one, so it comes first.
    public var manifest: URL
    /// The manifest built into macOS. On some macOS 27 Macs the user's copy is missing
    /// (its folder is there, but empty) and macOS reads this one. Only ever read.
    public var systemManifest: URL
    public var store: URL
    public var videos: URL
    public var appSupport: URL

    public init(manifest: URL, systemManifest: URL? = nil, store: URL, videos: URL, appSupport: URL) {
        self.manifest = manifest
        self.systemManifest = systemManifest ?? Self.builtInManifest(root: URL(fileURLWithPath: "/"))
        self.store = store
        self.videos = videos
        self.appSupport = appSupport
    }

    /// `system` is the root the built-in manifest is looked up under; tests point it elsewhere.
    public init(home: URL, system: URL = URL(fileURLWithPath: "/")) {
        let wallpaper = home.appendingPathComponent("Library/Application Support/com.apple.wallpaper")
        self.init(
            manifest: wallpaper.appendingPathComponent("aerials/manifest/entries.json"),
            systemManifest: Self.builtInManifest(root: system),
            store: wallpaper.appendingPathComponent("Store/Index.plist"),
            videos: wallpaper.appendingPathComponent("aerials/videos"),
            appSupport: home.appendingPathComponent("Library/Application Support/AerialSwitcher")
        )
    }

    static func builtInManifest(root: URL) -> URL {
        root.appendingPathComponent("System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/Resources/entries.json")
    }

    /// Where to look for the manifest, in order.
    public var manifests: [URL] { [manifest, systemManifest] }

    public static let live = Paths(home: FileManager.default.homeDirectoryForCurrentUser)

    public var config: URL { appSupport.appendingPathComponent("config.json") }
    public var storeBackup: URL { appSupport.appendingPathComponent("Index.original.plist") }
    /// The Aerial this app last put on screen, to tell its own change from the user's.
    public var lastSet: URL { appSupport.appendingPathComponent("LastSet.txt") }
    /// Videos being downloaded, moved into `videos` once complete.
    public var partialDownloads: URL { appSupport.appendingPathComponent("Downloads") }
}

public struct AerialError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
