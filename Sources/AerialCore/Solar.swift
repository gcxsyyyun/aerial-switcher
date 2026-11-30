import Foundation

/// A place on Earth, in degrees: latitude north positive, longitude east positive.
public struct Coordinate: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// About a kilometer: plenty for sunrise times (a kilometer moves them by seconds),
    /// and no more precise than needed in the settings file.
    public var rounded: Coordinate {
        Coordinate(latitude: (latitude * 100).rounded() / 100, longitude: (longitude * 100).rounded() / 100)
    }
}

/// When the sun crosses the altitudes that matter for one day at one place.
/// An event is nil when the sun doesn't cross that altitude that day (polar day or night).
public struct SolarDay: Equatable, Sendable {
    /// Sun 6° below the horizon, morning: the sky starts to light up.
    public var civilDawn: Date?
    /// Top of the sun's disk on the horizon, with refraction (−0.833°).
    public var sunrise: Date?
    public var solarNoon: Date
    public var sunset: Date?
    /// Sun 6° below the horizon, evening: it gets dark.
    public var civilDusk: Date?
}

/// Sun positions from the NOAA solar calculator's formulas (Meeus, "Astronomical
/// Algorithms"): accurate to about a minute between latitudes ±72°, with no network or
/// data files.
public enum Solar {
    static let sunriseAltitude = -0.833
    static let civilAltitude = -6.0

    /// The events of the local day containing `date`, in `calendar`'s time zone.
    public static func day(containing date: Date, at coordinate: Coordinate, calendar: Calendar = .current) -> SolarDay {
        let start = calendar.startOfDay(for: date)
        // Local noon: the solar noon nearest to it belongs to this local day.
        let noon = calendar.date(byAdding: .hour, value: 12, to: start) ?? start.addingTimeInterval(43_200)
        let transit = solarNoon(near: noon, longitude: coordinate.longitude)
        return SolarDay(
            civilDawn: crossing(civilAltitude, morning: true, transit: transit, coordinate: coordinate),
            sunrise: crossing(sunriseAltitude, morning: true, transit: transit, coordinate: coordinate),
            solarNoon: transit,
            sunset: crossing(sunriseAltitude, morning: false, transit: transit, coordinate: coordinate),
            civilDusk: crossing(civilAltitude, morning: false, transit: transit, coordinate: coordinate)
        )
    }

    /// The moment the sun is highest, nearest to `date`.
    static func solarNoon(near date: Date, longitude: Double) -> Date {
        var transit = date
        // Each pass refines the equation of time at the transit found so far.
        for _ in 0..<3 {
            let position = SunPosition(at: transit)
            // Minutes after 00:00 UTC of transit's UTC day.
            let utcMidnight = (transit.timeIntervalSince1970 / 86_400).rounded(.down) * 86_400
            let minutes = 720 - 4 * longitude - position.equationOfTime
            var candidate = utcMidnight + minutes * 60
            // Keep the one within half a day of the local noon asked for.
            while candidate - date.timeIntervalSince1970 > 43_200 { candidate -= 86_400 }
            while date.timeIntervalSince1970 - candidate > 43_200 { candidate += 86_400 }
            transit = Date(timeIntervalSince1970: candidate)
        }
        return transit
    }

    /// When the sun's center reaches `altitude` before (`morning`) or after solar noon.
    static func crossing(_ altitude: Double, morning: Bool, transit: Date, coordinate: Coordinate) -> Date? {
        var time = transit
        // The declination changes over the hours from noon; each pass takes it at the time found so far.
        for _ in 0..<3 {
            let declination = SunPosition(at: time).declination
            let latitude = radians(coordinate.latitude)
            let cosHourAngle = (sin(radians(altitude)) - sin(latitude) * sin(declination)) / (cos(latitude) * cos(declination))
            guard (-1...1).contains(cosHourAngle) else { return nil }
            // Hour angle in degrees; the Earth turns 1° in 4 minutes.
            let offset = degrees(acos(cosHourAngle)) * 4 * 60
            time = transit.addingTimeInterval(morning ? -offset : offset)
        }
        return time
    }
}

/// The sun's declination and the equation of time at one moment.
struct SunPosition {
    /// Radians.
    let declination: Double
    /// Minutes: true solar time minus mean solar time.
    let equationOfTime: Double

    init(at date: Date) {
        let julianDay = date.timeIntervalSince1970 / 86_400 + 2_440_587.5
        let t = (julianDay - 2_451_545) / 36_525  // Julian centuries since J2000.0

        let meanLongitude = (280.46646 + t * (36_000.76983 + t * 0.0003032)).truncatingRemainder(dividingBy: 360)
        let meanAnomaly = 357.52911 + t * (35_999.05029 - 0.0001537 * t)
        let eccentricity = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let m = radians(meanAnomaly)
        let center = sin(m) * (1.914602 - t * (0.004817 + 0.000014 * t))
            + sin(2 * m) * (0.019993 - 0.000101 * t)
            + sin(3 * m) * 0.000289
        let omega = radians(125.04 - 1_934.136 * t)
        let apparentLongitude = radians(meanLongitude + center - 0.00569 - 0.00478 * sin(omega))
        let meanObliquity = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let obliquity = radians(meanObliquity + 0.00256 * cos(omega))
        declination = asin(sin(obliquity) * sin(apparentLongitude))

        let y = pow(tan(obliquity / 2), 2)
        let l0 = radians(meanLongitude)
        equationOfTime = 4 * degrees(
            y * sin(2 * l0)
                - 2 * eccentricity * sin(m)
                + 4 * eccentricity * y * sin(m) * cos(2 * l0)
                - 0.5 * y * y * sin(4 * l0)
                - 1.25 * eccentricity * eccentricity * sin(2 * m)
        )
    }
}

private func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
private func degrees(_ radians: Double) -> Double { radians * 180 / .pi }

// MARK: - Schedule from the sun

extension DayPhase {
    /// When this phase starts on a day, from the sun. Phases before noon start at dawn
    /// events, phases after it at dusk events.
    func start(in day: SolarDay) -> Date? {
        guard let sunrise = day.sunrise, let sunset = day.sunset else { return nil }
        switch self {
        // White nights: the sky never gets 6° dark, so dawn and dusk sit half an hour out.
        case .sunrise: return day.civilDawn ?? sunrise.addingTimeInterval(-1_800)
        case .morning: return sunrise
        // Morning light lasts two hours, or until noon on short winter days.
        case .day: return min(sunrise.addingTimeInterval(7_200), day.solarNoon)
        // Golden hour: the last hour before sunset.
        case .sunset: return max(sunset.addingTimeInterval(-3_600), day.solarNoon)
        case .evening: return sunset
        case .night: return day.civilDusk ?? sunset.addingTimeInterval(1_800)
        }
    }
}

extension AerialSet {
    /// Start times that follow the sun on the day containing `date`, or nil where the sun
    /// doesn't rise or set that day.
    ///
    /// A set rarely has all six phases, so the gaps are filled: a missing morning phase
    /// (sunrise, morning) is covered by the next phase the set has, so a set starting with
    /// Day shows it from dawn rather than night until mid-morning; a missing later phase
    /// (day, sunset, evening) is covered by the phase before it, so a set without Sunset
    /// shows Day until the sun is down.
    public func solarSchedule(on date: Date, at coordinate: Coordinate, calendar: Calendar = .current) -> Schedule? {
        let day = Solar.day(containing: date, at: coordinate, calendar: calendar)
        var starts: [DayPhase: Date] = [:]
        for phase in DayPhase.allCases {
            guard let start = phase.start(in: day) else { return nil }
            starts[phase] = start
        }

        let present = Set(aerials.map(\.phase))
        guard !present.isEmpty else { return nil }
        var times: [DayPhase: TimeOfDay] = [:]
        var earliestUncovered: Date?
        for phase in DayPhase.allCases {
            let start = starts[phase]!
            if present.contains(phase) {
                let covered = phase <= .day ? earliestUncovered ?? start : start
                times[phase] = TimeOfDay(covered, calendar: calendar)
                earliestUncovered = nil
            } else if phase < .day || phase == .day && times.isEmpty {
                // Morning phases, and Day when nothing before it is in the set: wait for the next phase.
                earliestUncovered = earliestUncovered ?? start
            }
        }

        // The phases must come in day order around the clock; if the sun's times for this
        // place and date can't keep that order, leave it to the manual times.
        let schedule = Schedule(times)
        let order = schedule.entries.map(\.phase)
        guard let first = order.firstIndex(of: order.min()!) else { return nil }
        let rotated = Array(order[first...] + order[..<first])
        guard rotated == rotated.sorted() else { return nil }
        return schedule
    }
}
