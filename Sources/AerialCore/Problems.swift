/// What went wrong, kept per source so each one is cleared only by its own next success:
/// a sync that works says nothing about a manifest that couldn't be read or a download
/// that failed.
public struct Problems: Equatable, Sendable {
    /// In the order shown: the first one present is the message the app shows.
    public enum Source: Int, CaseIterable, Comparable, Sendable {
        case manifest, settings, download, wallpaper, launchAtLogin, sync

        public static func < (lhs: Source, rhs: Source) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    private var messages: [Source: String] = [:]

    public init() {}

    /// Records `message` for `source`, or clears it with nil.
    public mutating func set(_ message: String?, for source: Source) {
        messages[source] = message
    }

    public subscript(source: Source) -> String? { messages[source] }

    /// The message to show, if any.
    public var first: String? {
        Source.allCases.lazy.compactMap { messages[$0] }.first
    }
}
