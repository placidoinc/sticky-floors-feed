// American Cinematheque programs the Aero, Egyptian, Los Feliz Theatre and
// Directors Village. Its site (WordPress) publishes every showing as an
// "event" post through the standard WordPress REST API, with the date, time,
// title, sold-out flag, and film details as structured fields:
//
//   /wp-json/wp/v2/event?event_location=<term id>&orderby=date&order=desc
//
// Term ids: Aero 54, Egyptian 55, Los Feliz 102, Directors Village 181.
//
// fetchScreenings returns nil when the scan FAILED (site down, blocked,
// unexpected shape) and an empty array when the site really lists nothing
// upcoming, so the caller can tell a failed scan from a quiet theatre.

import Foundation

enum AmericanCinemathequeScraper {
    private static let userAgent = "Mozilla/5.0 (compatible; StickyFloorsFeed/1.0)"
    private static let maxPages = 6
    private static let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]

    private static func decodeEntities(_ s: String) -> String {
        var out = s
        for (k, v) in ["&amp;": "&", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&nbsp;": " ", "&lt;": "<", "&gt;": ">"] {
            out = out.replacingOccurrences(of: k, with: v)
        }
        // numeric entities such as &#038; or &#8220;
        var result = ""
        var rest = Substring(out)
        while let amp = rest.range(of: "&#") {
            result += rest[rest.startIndex..<amp.lowerBound]
            let after = rest[amp.upperBound...]
            if let semi = after.firstIndex(of: ";"), after.distance(from: after.startIndex, to: semi) <= 7,
               let code = UInt32(after[after.startIndex..<semi]), let scalar = Unicode.Scalar(code) {
                result.append(Character(scalar))
                rest = after[after.index(after: semi)...]
            } else {
                result += "&#"
                rest = after
            }
        }
        result += rest
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "SAT FEB 6, 2027" + "10:00 AM" in Los Angeles time.
    private static func startDate(dates: String, times: String, calendar: Calendar) -> Date? {
        let parts = dates.uppercased().split(whereSeparator: { " ,".contains($0) }).map(String.init)
        guard parts.count >= 4, let month = months.firstIndex(of: parts[1]).map({ $0 + 1 }),
              let day = Int(parts[2]), let year = Int(parts[3]) else { return nil }
        let t = times.uppercased().split(whereSeparator: { " :".contains($0) }).map(String.init)
        guard t.count >= 3, var hour = Int(t[0]), let minute = Int(t[1]) else { return nil }
        let isPM = t[2].hasPrefix("P")
        if hour == 12 { hour = 0 }
        if isPM { hour += 12 }
        var dc = DateComponents()
        dc.year = year; dc.month = month; dc.day = day; dc.hour = hour; dc.minute = minute
        return calendar.date(from: dc)
    }

    static func fetchScreenings(locationID: Int, venueID: String) async -> [FeedScreening]? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let isoOut = ISO8601DateFormatter()
        isoOut.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)

        var out: [FeedScreening] = []
        for page in 1...maxPages {
            let urlString = "https://www.americancinematheque.com/wp-json/wp/v2/event?event_location=\(locationID)&per_page=100&page=\(page)&orderby=date&order=desc&_fields=id,link,title,acf"
            guard let url = URL(string: urlString) else { return nil }
            // A single dropped connection should not trip the nightly alarm:
            // try up to 3 times, a few seconds apart, and say why if it still fails.
            var fetched: (Data, SimpleResponse)?
            var lastProblem = "no response"
            for attempt in 1...3 {
                do {
                    let result = try await Net.data(from: url, userAgent: userAgent)
                    if 200..<300 ~= result.1.statusCode || result.1.statusCode == 400 { fetched = result; break }
                    lastProblem = "HTTP \(result.1.statusCode)"
                } catch {
                    lastProblem = "network error \(error)"
                }
                if attempt < 3 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 4_000_000_000) }
            }
            guard let (data, response) = fetched else {
                print("American Cinematheque location \(locationID) page \(page): gave up after 3 tries (\(lastProblem))")
                return nil
            }
            // Past the last page WordPress answers 400 (rest_post_invalid_page_number): not a failure.
            if response.statusCode == 400, page > 1 { break }
            guard 200..<300 ~= response.statusCode,
                  let events = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
            if events.isEmpty { break }

            var upcomingOnPage = 0
            for e in events {
                guard let acf = e["acf"] as? [String: Any],
                      let hero = acf["event_hero"] as? [String: Any],
                      let dates = hero["dates"] as? String, let times = hero["times"] as? String,
                      let start = startDate(dates: dates, times: times, calendar: calendar),
                      start >= startOfToday else { continue }
                upcomingOnPage += 1
                guard let rawTitle = (e["title"] as? [String: Any])?["rendered"] as? String else { continue }
                let title = decodeEntities(rawTitle)
                if title.isEmpty { continue }

                let details = acf["event_details"] as? [String: Any] ?? [:]
                let director = (details["director"] as? String).flatMap { $0.isEmpty ? nil : decodeEntities($0) }
                let runtimeString = (details["runtime"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (acf["runtime"] as? String)
                let runtime = runtimeString.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                let year = (details["release_year"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let sold = (hero["sold_out"] as? Bool) == true

                out.append(FeedScreening(
                    rawTitle: title, venueID: venueID, start: isoOut.string(from: start),
                    feedDirectorHint: director, feedRuntimeHint: runtime,
                    ticketURL: e["link"] as? String, rawDescription: nil, videoFormats: [],
                    works: [FeedWork(rawName: title, year: year, runtimeMinutes: runtime, director: director)],
                    soldOut: sold ? true : nil))
            }
            // Newest-published first: once a whole page has nothing upcoming, older pages won't either.
            if upcomingOnPage == 0 { break }
        }
        return out
    }
}
