import Foundation

enum Text {
    /// All matches of `pattern` in `text`; each match is its capture groups.
    static func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (1..<max(m.numberOfRanges, 1)).map { i in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
        }
    }

    static func decodeEntities(_ s: String) -> String {
        var out = s
        for (k, v) in ["&amp;": "&", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&nbsp;": " ", "&lt;": "<", "&gt;": ">"] {
            out = out.replacingOccurrences(of: k, with: v)
        }
        // numeric entities such as &#038; or &#8217;
        for m in matches("&#([0-9]+);", in: out) {
            if let code = UInt32(m[0]), let scalar = Unicode.Scalar(code) {
                out = out.replacingOccurrences(of: "&#\(m[0]);", with: String(Character(scalar)))
            }
        }
        return out
    }

    static func clean(_ s: String) -> String {
        decodeEntities(s).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum NYTime {
    static let zone = TimeZone(identifier: "America/New_York")!

    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }

    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// Month/day from a header like "Sat Dec 12" + "3:30 PM" -> Date, in New York
    /// time. Pages carry no year, so pick the year that lands the date closest
    /// to now (a listing is never more than ~2 months old).
    static func date(monthName: String, day: Int, time: String, now: Date = Date()) -> Date? {
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        guard let mi = months.firstIndex(of: String(monthName.lowercased().prefix(3))) else { return nil }
        let t = Text.matches("([0-9]{1,2}):([0-9]{2})\\s*([AaPp])[Mm]", in: time)
        guard let parts = t.first, var hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        let isPM = parts[2].lowercased() == "p"
        if hour == 12 { hour = 0 }
        if isPM { hour += 12 }
        let cal = calendar
        let year = cal.component(.year, from: now)
        for y in [year, year + 1, year - 1] {
            var dc = DateComponents()
            dc.year = y; dc.month = mi + 1; dc.day = day; dc.hour = hour; dc.minute = minute
            if let d = cal.date(from: dc), d > now.addingTimeInterval(-60 * 86400) { return d }
        }
        return nil
    }
}
