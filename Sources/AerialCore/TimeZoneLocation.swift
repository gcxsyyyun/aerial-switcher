import Foundation

/// Where a time zone is, from the tz database's zone tables, which macOS ships in
/// /usr/share/zoneinfo. A stand-in for the Mac's location when location access is off:
/// the zone's main city, so sunrise times are off by the distance to it (Beijing's are
/// about 25 minutes off from Shanghai's, Asia/Shanghai's city).
public enum TimeZoneLocation {
    public static let tables = [
        URL(fileURLWithPath: "/usr/share/zoneinfo/zone1970.tab"),
        URL(fileURLWithPath: "/usr/share/zoneinfo/zone.tab"),
    ]

    public static func coordinate(for timeZone: TimeZone = .current, tables: [URL] = TimeZoneLocation.tables) -> Coordinate? {
        for table in tables {
            guard let text = try? String(contentsOf: table, encoding: .utf8) else { continue }
            if let coordinate = coordinate(for: timeZone.identifier, inTable: text) { return coordinate }
        }
        return nil
    }

    /// Lines are `codes<TAB>±DDMM±DDDMM[SS]<TAB>zone…`; `#` starts a comment.
    static func coordinate(for identifier: String, inTable text: String) -> Coordinate? {
        for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count >= 3, fields[2] == identifier else { continue }
            return parse(iso6709: String(fields[1]))
        }
        return nil
    }

    /// "+3114+12128" → 31.23, 121.47; "-335231+1511234" with seconds.
    static func parse(iso6709 text: String) -> Coordinate? {
        guard let split = text.dropFirst().firstIndex(where: { $0 == "+" || $0 == "-" }) else { return nil }
        guard
            let latitude = angle(text[..<split], degreeDigits: 2),
            let longitude = angle(text[split...], degreeDigits: 3)
        else { return nil }
        return Coordinate(latitude: latitude, longitude: longitude)
    }

    private static func angle(_ text: Substring, degreeDigits: Int) -> Double? {
        guard let sign = text.first, sign == "+" || sign == "-" else { return nil }
        let digits = Array(text.dropFirst())
        guard digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber),
              digits.count == degreeDigits + 2 || digits.count == degreeDigits + 4 else { return nil }
        func number(_ range: Range<Int>) -> Double { Double(String(digits[range]))! }
        var value = number(0..<degreeDigits) + number(degreeDigits..<degreeDigits + 2) / 60
        if digits.count == degreeDigits + 4 { value += number(degreeDigits + 2..<degreeDigits + 4) / 3600 }
        return sign == "-" ? -value : value
    }
}
