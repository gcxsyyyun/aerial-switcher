import Foundation
import Testing
@testable import AerialCore

@Suite struct SolarTests {
    static func calendar(_ identifier: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: identifier)!
        return calendar
    }

    static func day(_ year: Int, _ month: Int, _ day: Int, _ coordinate: Coordinate, _ zone: String) -> (SolarDay, Calendar) {
        let calendar = calendar(zone)
        let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 9))!
        return (Solar.day(containing: date, at: coordinate, calendar: calendar), calendar)
    }

    /// Within two minutes of `expected` (HH:mm local), on the same local day.
    static func check(_ date: Date?, _ expected: String, _ calendar: Calendar, sourceLocation: SourceLocation = #_sourceLocation) {
        guard let date else {
            Issue.record("No time, expected \(expected)", sourceLocation: sourceLocation)
            return
        }
        let parts = expected.split(separator: ":").map { Int($0)! }
        let target = calendar.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: date)!
        #expect(abs(date.timeIntervalSince(target)) <= 120, "\(date) vs \(expected)", sourceLocation: sourceLocation)
    }

    static let shanghai = Coordinate(latitude: 31.23, longitude: 121.47)

    // Reference times from the astral library (its own implementation of the NOAA formulas), local time.
    @Test func shanghaiSummerSolstice() {
        let (day, calendar) = Self.day(2026, 6, 21, Self.shanghai, "Asia/Shanghai")
        Self.check(day.civilDawn, "04:22", calendar)
        Self.check(day.sunrise, "04:51", calendar)
        Self.check(day.solarNoon, "11:56", calendar)
        Self.check(day.sunset, "19:01", calendar)
        Self.check(day.civilDusk, "19:30", calendar)
    }

    @Test func shanghaiWinterSolstice() {
        let (day, calendar) = Self.day(2026, 12, 21, Self.shanghai, "Asia/Shanghai")
        Self.check(day.sunrise, "06:49", calendar)
        Self.check(day.sunset, "16:55", calendar)
    }

    @Test func sanFranciscoEquinoxInDaylightSavingTime() {
        let (day, calendar) = Self.day(2026, 3, 20, Coordinate(latitude: 37.7749, longitude: -122.4194), "America/Los_Angeles")
        Self.check(day.civilDawn, "06:46", calendar)
        Self.check(day.sunrise, "07:13", calendar)
        Self.check(day.sunset, "19:21", calendar)
        Self.check(day.civilDusk, "19:48", calendar)
    }

    @Test func sydneySouthernSummer() {
        let (day, calendar) = Self.day(2026, 1, 15, Coordinate(latitude: -33.8688, longitude: 151.2093), "Australia/Sydney")
        Self.check(day.sunrise, "06:00", calendar)
        Self.check(day.sunset, "20:09", calendar)
    }

    @Test func farFromTheTimeZonesMeridian() {
        // UTC+14 at 157° W: local noon is in the previous UTC day.
        let (day, calendar) = Self.day(2026, 9, 1, Coordinate(latitude: 1.87, longitude: -157.4), "Pacific/Kiritimati")
        Self.check(day.sunrise, "06:25", calendar)
        Self.check(day.sunset, "18:34", calendar)
    }

    @Test func polarNightHasNoSunriseOrSchedule() {
        let tromso = Coordinate(latitude: 69.65, longitude: 18.96)
        let (day, calendar) = Self.day(2026, 12, 21, tromso, "Europe/Oslo")
        #expect(day.sunrise == nil)
        #expect(day.sunset == nil)
        #expect(Fixtures.tahoe.solarSchedule(on: day.solarNoon, at: tromso, calendar: calendar) == nil)
    }

    @Test func whiteNightStillKeepsTheDayInOrder() throws {
        let reykjavik = Coordinate(latitude: 64.1466, longitude: -21.9426)
        let (day, calendar) = Self.day(2026, 6, 21, reykjavik, "Atlantic/Reykjavik")
        #expect(day.civilDusk == nil)
        Self.check(day.sunrise, "02:55", calendar)
        let schedule = try #require(Fixtures.tahoe.solarSchedule(on: day.solarNoon, at: reykjavik, calendar: calendar))
        // Sunset is just after midnight, so evening and night start early the next morning.
        #expect(schedule.times[.evening] == TimeOfDay(day.sunset!, calendar: calendar))
        #expect(schedule.times[.night] == TimeOfDay(day.sunset!.addingTimeInterval(1_800), calendar: calendar))
    }
}

@Suite struct SolarScheduleTests {
    let calendar = Fixtures.calendar
    let date = Fixtures.date(12)
    var day: SolarDay { Solar.day(containing: date, at: SolarTests.shanghai, calendar: calendar) }

    func time(_ date: Date?) -> TimeOfDay { TimeOfDay(date!, calendar: calendar) }

    @Test func tahoeFollowsTheSun() throws {
        let schedule = try #require(Fixtures.tahoe.solarSchedule(on: date, at: SolarTests.shanghai, calendar: calendar))
        // No sunrise shot: morning starts at dawn. No sunset shot: day lasts until the sun is down.
        #expect(schedule.times == [
            .morning: time(day.civilDawn),
            .day: time(day.sunrise!.addingTimeInterval(7_200)),
            .evening: time(day.sunset),
            .night: time(day.civilDusk),
        ])
    }

    @Test func aSetStartingWithDayShowsItFromDawn() throws {
        let goldenGate = Fixtures.sets[0]  // day, sunset, night
        let schedule = try #require(goldenGate.solarSchedule(on: date, at: SolarTests.shanghai, calendar: calendar))
        #expect(schedule.times == [
            .day: time(day.civilDawn),
            .sunset: time(day.sunset!.addingTimeInterval(-3_600)),
            .night: time(day.civilDusk),
        ])
    }

    @Test func sequoiaKeepsMorningUntilNight() throws {
        let sequoia = try #require(BuiltInFixtures.sets.first { $0.id == "sequoia" })
        let schedule = try #require(sequoia.solarSchedule(on: date, at: SolarTests.shanghai, calendar: calendar))
        #expect(schedule.times == [.sunrise: time(day.civilDawn), .morning: time(day.sunrise), .night: time(day.civilDusk)])
    }

    @Test func shortWinterDaysStartDayAtNoonAtTheLatest() {
        let day = SolarDay(civilDawn: date, sunrise: date, solarNoon: date.addingTimeInterval(3_600), sunset: date.addingTimeInterval(7_200), civilDusk: nil)
        #expect(DayPhase.day.start(in: day) == day.solarNoon)
        #expect(DayPhase.sunset.start(in: day) == day.solarNoon)
    }

    @Test func switcherFollowsTheSunWhenALocationIsKnown() throws {
        let paths = try Fixtures.paths(store: Fixtures.store(Fixtures.imageChoice))
        try Fixtures.download(["TA-EVENING", "TA-DAY", "TA-NIGHT"], into: paths)
        let switcher = Switcher(paths: paths, reload: {})
        let config = Config(setID: "tahoe")
        let tahoe = Fixtures.tahoe
        // 17:15: the sun set at about 17:05, so it's evening; the manual times still say day.
        #expect(switcher.aerial(for: tahoe, config: config, at: Fixtures.date(17, 15), calendar: calendar, location: SolarTests.shanghai)?.phase == .evening)
        #expect(switcher.aerial(for: tahoe, config: config, at: Fixtures.date(17, 15), calendar: calendar)?.phase == .day)
        var manual = config
        manual.followsSun = false
        #expect(switcher.aerial(for: tahoe, config: manual, at: Fixtures.date(17, 15), calendar: calendar, location: SolarTests.shanghai)?.phase == .day)
        // 19:00: dark after about 17:30.
        #expect(try switcher.sync(set: tahoe, config: config, at: Fixtures.date(19), calendar: calendar, location: SolarTests.shanghai) == .switched(to: tahoe.aerial(for: .night)!))
    }

    @Test func activeScheduleFallsBackToTheManualTimes() {
        let config = Config(setID: "tahoe", schedules: ["tahoe": Schedule([.morning: TimeOfDay(hour: 7)])])
        let noLocation = config.activeSchedule(for: Fixtures.tahoe, at: date, calendar: calendar, location: nil)
        #expect(noLocation.followsSun == false)
        #expect(noLocation.schedule == Schedule([.morning: TimeOfDay(hour: 7)]))
        #expect(config.activeSchedule(for: Fixtures.tahoe, at: date, calendar: calendar, location: SolarTests.shanghai).followsSun)
    }
}

@Suite struct TimeZoneLocationTests {
    static let table = """
    # tz zone descriptions
    #codes\tcoordinates\tTZ\tcomments
    CN\t+3114+12128\tAsia/Shanghai\tBeijing Time
    AU\t-3352+15113\tAustralia/Sydney\tNew South Wales (most areas)
    US\t+404251-0740023\tAmerica/New_York\tEastern (most areas)
    """

    @Test func readsTheZoneTable() throws {
        let shanghai = try #require(TimeZoneLocation.coordinate(for: "Asia/Shanghai", inTable: Self.table))
        #expect(abs(shanghai.latitude - 31.2333) < 0.001 && abs(shanghai.longitude - 121.4667) < 0.001)
        let sydney = try #require(TimeZoneLocation.coordinate(for: "Australia/Sydney", inTable: Self.table))
        #expect(abs(sydney.latitude + 33.8667) < 0.001 && abs(sydney.longitude - 151.2167) < 0.001)
        let newYork = try #require(TimeZoneLocation.coordinate(for: "America/New_York", inTable: Self.table))
        #expect(abs(newYork.latitude - 40.7142) < 0.001 && abs(newYork.longitude + 74.0064) < 0.001)
        #expect(TimeZoneLocation.coordinate(for: "Europe/Nowhere", inTable: Self.table) == nil)
    }

    @Test func skipsMissingTables() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).tab")
        try Data(Self.table.utf8).write(to: url)
        let missing = URL(fileURLWithPath: "/nonexistent.tab")
        #expect(TimeZoneLocation.coordinate(for: TimeZone(identifier: "Asia/Shanghai")!, tables: [missing, url]) != nil)
        #expect(TimeZoneLocation.coordinate(for: TimeZone(identifier: "Asia/Shanghai")!, tables: [missing]) == nil)
    }
}

@Suite struct FollowsSunConfigTests {
    @Test func olderSettingsFollowTheSun() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        try Data(#"{"paused": false, "schedules": {}, "setID": "tahoe", "enabled": true}"#.utf8).write(to: url)
        let config = Config.load(from: url)
        #expect(config.followsSun)
        #expect(config.location == nil)
    }

    @Test func savesTheLocationRounded() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        let config = Config(setID: "tahoe", followsSun: false, location: Coordinate(latitude: 31.23456, longitude: 121.47321).rounded)
        try config.save(to: url)
        #expect(Config.load(from: url) == config)
        #expect(config.location == Coordinate(latitude: 31.23, longitude: 121.47))
    }
}
