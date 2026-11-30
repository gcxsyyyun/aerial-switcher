import Foundation

/// A time of day an Aerial was shot at, parsed from the last word of its label
/// ("Tahoe Morning" → .morning). Declared in the order the phases occur in a day.
public enum DayPhase: String, CaseIterable, Codable, CodingKeyRepresentable, Comparable, Sendable {
    case sunrise, morning, day, sunset, evening, night

    public static func < (lhs: DayPhase, rhs: DayPhase) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }

    /// Suggested start time when the user hasn't picked one.
    var suggestedStart: TimeOfDay {
        switch self {
        case .sunrise: TimeOfDay(hour: 6)
        case .morning: TimeOfDay(hour: 8)
        case .day: TimeOfDay(hour: 12)
        case .sunset: TimeOfDay(hour: 17)
        case .evening: TimeOfDay(hour: 18)
        case .night: TimeOfDay(hour: 21)
        }
    }

    public var title: String { rawValue.capitalized }
}

public struct Aerial: Identifiable, Hashable, Sendable {
    public let id: String
    public let label: String
    public let phase: DayPhase
    public let videoURL: URL?
}

/// A group of Aerials of one place shot at different times of day, e.g. Tahoe.
public struct AerialSet: Identifiable, Hashable, Sendable {
    /// The manifest subcategory ID.
    public let id: String
    public let name: String
    /// Sorted by phase.
    public let aerials: [Aerial]

    public func aerial(for phase: DayPhase) -> Aerial? {
        aerials.first { $0.phase == phase }
    }

    /// Default schedule: suggested times, with the earliest phase moved to 06:00 so a set
    /// without a sunrise/morning shot doesn't keep showing night until noon.
    public var defaultSchedule: Schedule {
        let times = Dictionary(uniqueKeysWithValues: aerials.enumerated().map { index, aerial in
            (aerial.phase, index == 0 ? TimeOfDay(hour: 6) : aerial.phase.suggestedStart)
        })
        return Schedule(times)
    }
}

public enum Manifest {
    public struct Loaded: Sendable {
        /// The manifest the sets came from.
        public let url: URL
        public let sets: [AerialSet]
    }

    static let notFound = "Couldn't find the Aerial manifest, neither in your Library nor built into macOS. Open System Settings › Wallpaper once, then reopen Aerial Switcher."

    /// Reads the first of `urls` that exists and parses (see `Paths.manifests`). Never
    /// writes: on macOS 27 the built-in manifest is used where it is, not copied.
    public static func load(from urls: [URL], preferredLanguages: [String] = Locale.preferredLanguages) throws -> Loaded {
        var failure: Error?
        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            do {
                return Loaded(url: url, sets: try load(from: url, preferredLanguages: preferredLanguages))
            } catch {
                failure = failure ?? error
            }
        }
        throw failure ?? AerialError(notFound)
    }

    /// Names are in the first of `preferredLanguages` that macOS has them in.
    public static func load(from url: URL, preferredLanguages: [String] = Locale.preferredLanguages) throws -> [AerialSet] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw AerialError("Couldn't read the Aerial manifest. Open System Settings › Wallpaper once so macOS downloads it.")
        }
        return try sets(from: data, strings: Strings(contentsOf: url.deletingLastPathComponent()
            .appendingPathComponent("TVIdleScreenStrings.bundle/Contents/Resources/Localizable.nocache.loctable"), preferredLanguages: preferredLanguages))
    }

    /// Aerials of the day-cycle sets known by shot ID, so they're grouped even when their
    /// label is a raw file name (Golden Gate Day and Evening on macOS 27) and no strings
    /// table is at hand to name them.
    static let knownShots: [String: (place: String, phase: DayPhase)] = [
        "GG_A_DAY": ("Golden Gate", .day),
        "GG_A_SUNSET": ("Golden Gate", .sunset),
        "GG_A_EVENING": ("Golden Gate", .evening),
        "GG_A_NIGHT": ("Golden Gate", .night),
        "TA_L_001": ("Tahoe", .morning),
        "TA_L_002": ("Tahoe", .day),
        "TA_D_001": ("Tahoe", .evening),
        "TA_D_002": ("Tahoe", .night),
        "A007_C0001": ("Sequoia", .sunrise),
        "A010_C0005": ("Sequoia", .morning),
        "A018_C0002": ("Sequoia", .night),
    ]

    /// By the asset's `shotID`, or else a raw label that starts with a known one
    /// ("GG_A_DAY_BLUFFS_C35_V25_HFR_HEVC").
    static func knownShot(shotID: String?, label: String?) -> (place: String, phase: DayPhase)? {
        if let shotID, let shot = knownShots[shotID] { return shot }
        guard let label else { return nil }
        return knownShots.first { label == $0.key || label.hasPrefix($0.key + "_") }?.value
    }

    /// "Tahoe Morning" → ("Tahoe", .morning); nil unless the last word is a time of day.
    static func placeAndPhase(_ name: String) -> (place: String, phase: DayPhase)? {
        var words = name.split(separator: " ")
        guard words.count > 1, let phase = DayPhase(rawValue: words.removeLast().lowercased()) else { return nil }
        return (words.joined(separator: " "), phase)
    }

    /// Finds the day-cycle sets: subcategories with at least two Aerials of one place, each
    /// at a different time of day. The time of day comes from the shot ID where it's known,
    /// else from the last word of the English name ("Tahoe Morning"). Sets like Sonoma
    /// (Clouds, River…) are ignored.
    public static func sets(from data: Data, strings: Strings = Strings()) throws -> [AerialSet] {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let assets = json["assets"] as? [[String: Any]]
        else {
            throw AerialError("The Aerial manifest has an unexpected format.")
        }

        // Subcategory ID → name key, e.g. "AerialSubcategoryTahoe".
        var subcategoryKeys: [String: String] = [:]
        for category in json["categories"] as? [[String: Any]] ?? [] {
            for subcategory in category["subcategories"] as? [[String: Any]] ?? [] {
                if let id = subcategory["id"] as? String, let key = subcategory["localizedNameKey"] as? String {
                    subcategoryKeys[id] = key
                }
            }
        }

        /// `place` is the one in the Aerial's name, nil where the name doesn't have one
        /// and the shot ID table gave `knownPlace`.
        struct Member {
            let place: String?
            let knownPlace: String?
            let aerial: Aerial
        }
        var groups: [String: [Member]] = [:]
        var order: [String] = []
        var rejected: Set<String> = []

        for asset in assets {
            guard let id = asset["id"] as? String, let subcategory = (asset["subcategories"] as? [String])?.first else { continue }
            // accessibilityLabel is sometimes a raw shot name ("GG_A_DAY_BLUFFS_…"); the
            // strings table, when there is one, has the name System Settings shows.
            let key = asset["localizedNameKey"] as? String
            let label = asset["accessibilityLabel"] as? String
            let english = key.flatMap(strings.english) ?? label
            let named = english.flatMap(placeAndPhase)
            let known = knownShot(shotID: asset["shotID"] as? String, label: label)
            guard english != nil || known != nil else { continue }
            guard let phase = known?.phase ?? named?.phase else {
                rejected.insert(subcategory)
                continue
            }

            // A name that says another time of day than the shot is wrong; use it as a place only.
            let place = named?.place
            let fallbackName = "\(place ?? known!.place) \(phase.title)"
            let display = key.flatMap(strings.localized) ?? (named?.phase == phase ? english! : fallbackName)
            let url = (asset["url-4K-SDR-240FPS"] as? String).flatMap(URL.init(string:))
            if groups[subcategory] == nil { order.append(subcategory) }
            groups[subcategory, default: []].append(Member(
                place: place,
                knownPlace: known?.place,
                aerial: Aerial(id: id, label: display, phase: phase, videoURL: url)
            ))
        }

        return order.compactMap { subcategory in
            guard !rejected.contains(subcategory), let members = groups[subcategory], members.count > 1 else { return nil }
            let places = Set(members.compactMap(\.place))
            let phases = members.map(\.aerial.phase)
            guard places.count <= 1, Set(phases).count == phases.count else { return nil }
            let sorted = members.map(\.aerial).sorted { $0.phase < $1.phase }
            guard let place = members.lazy.compactMap({ $0.place ?? $0.knownPlace }).first else { return nil }
            let name = subcategoryKeys[subcategory].flatMap(strings.localized) ?? place
            return AerialSet(id: subcategory, name: name, aerials: sorted)
        }
    }
}

/// The Aerial names macOS shows, from the strings table that ships next to the manifest:
/// a plist of `[localization: [key: name]]`.
public struct Strings: Sendable {
    let tables: [String: [String: String]]
    let preferred: String?

    public init(_ tables: [String: [String: String]] = [:], preferredLanguages: [String] = Locale.preferredLanguages) {
        self.tables = tables
        preferred = Bundle.preferredLocalizations(from: Array(tables.keys), forPreferences: preferredLanguages).first
    }

    init(contentsOf url: URL, preferredLanguages: [String]) {
        let plist = (try? Data(contentsOf: url)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) }
        // Tables can hold non-string entries (plural rules, metadata); keep only the names.
        let tables = (plist as? [String: Any] ?? [:]).compactMapValues { table in
            (table as? [String: Any])?.compactMapValues { $0 as? String }
        }
        self.init(tables, preferredLanguages: preferredLanguages)
    }

    func english(_ key: String) -> String? { tables["en"]?[key] }
    func localized(_ key: String) -> String? { preferred.flatMap { tables[$0]?[key] } ?? english(key) }
}
