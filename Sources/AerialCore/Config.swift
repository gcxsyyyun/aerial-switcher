import Foundation

/// What the user picked, saved as JSON in the app's Application Support folder.
public struct Config: Codable, Equatable, Sendable {
    /// ID of the chosen set; nil until the user picks one.
    public var setID: String?
    /// Custom times per set, so switching sets back and forth keeps each set's edits.
    public var schedules: [String: Schedule] = [:]
    /// Off: no switching, and the wallpaper from before the app is put back.
    public var enabled = true
    /// Paused: no switching, the wallpaper showing stays.
    public var paused = false
    /// Follow sunrise and sunset where the Mac is, rather than the times in `schedules`.
    /// On by default, also for settings saved before it existed; the manual times are kept
    /// for when it's turned off.
    public var followsSun = true
    /// Where the Mac was last found, rounded to about a kilometer; nil when unknown or when
    /// location access was turned off.
    public var location: Coordinate?

    public init(
        setID: String? = nil,
        schedules: [String: Schedule] = [:],
        enabled: Bool = true,
        paused: Bool = false,
        followsSun: Bool = true,
        location: Coordinate? = nil
    ) {
        self.setID = setID
        self.schedules = schedules
        self.enabled = enabled
        self.paused = paused
        self.followsSun = followsSun
        self.location = location
    }

    /// Settings saved by an older version may lack newer keys; those get their defaults.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        setID = try container.decodeIfPresent(String.self, forKey: .setID)
        schedules = try container.decodeIfPresent([String: Schedule].self, forKey: .schedules) ?? [:]
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        paused = try container.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        followsSun = try container.decodeIfPresent(Bool.self, forKey: .followsSun) ?? true
        location = try container.decodeIfPresent(Coordinate.self, forKey: .location)
    }

    /// The manual times: the user's own for this set, or the defaults.
    public func schedule(for set: AerialSet) -> Schedule {
        schedules[set.id] ?? set.defaultSchedule
    }

    /// The times in effect on the day containing `date`: the sun's at `location` when
    /// following the sun, else (or where the sun doesn't rise or set that day) the manual ones.
    public func activeSchedule(for set: AerialSet, at date: Date, calendar: Calendar = .current, location: Coordinate?) -> (schedule: Schedule, followsSun: Bool) {
        if followsSun, let location, let solar = set.solarSchedule(on: date, at: location, calendar: calendar) {
            return (solar, true)
        }
        return (schedule(for: set), false)
    }

    public static func load(from url: URL) -> Config {
        guard let data = try? Data(contentsOf: url) else { return Config() }
        return (try? JSONDecoder().decode(Config.self, from: data)) ?? Config()
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
