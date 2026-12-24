// The Egyptian Theatre (Hollywood). zeitgeists.org does not carry it, so we
// read the theatre's own site. egyptiantheatre.com loads its schedule by
// script from two public JSON endpoints that its ticketing system serves, and
// those cover EVERY showing at the Egyptian: American Cinematheque programs
// and the theatre's other bookings alike. Each showing comes with a direct
// ticket link and a sold-out flag.
//
//   /api/showtime-dates            -> every date that has showtimes
//   /api/showtimes/by-date?date=D  -> that day's showtimes plus film details
//
// fetchScreenings() returns nil when the scan FAILED (site down, blocked,
// unexpected shape) and an empty array when the site really lists nothing,
// so the caller can tell a failed scan from a genuinely empty calendar.

import Foundation

enum EgyptianScraper {
    private static let base = "https://www.egyptiantheatre.com"
    private static let userAgent = "Mozilla/5.0 (compatible; StickyFloorsFeed/1.0)"
    private static let venueID = "egyptian"
    private static let maxDates = 90

    private static func json(_ path: String) async -> [String: Any]? {
        guard let url = URL(string: base + path),
              let (data, response) = try? await Net.data(from: url, userAgent: userAgent),
              200..<300 ~= response.statusCode,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj
    }

    private static func text(_ v: Any?) -> String? {
        if let s = v as? String { return s }
        return (v as? [String: Any])?["text"] as? String
    }

    static func fetchScreenings() async -> [FeedScreening]? {
        guard let datesJSON = await json("/api/showtime-dates"),
              let byFilm = datesJSON["datesByFilm"] as? [String: [String]] else { return nil }

        let la = DateFormatter()
        la.locale = Locale(identifier: "en_US_POSIX")
        la.timeZone = TimeZone(identifier: "America/Los_Angeles")
        la.dateFormat = "yyyy-MM-dd"
        let today = la.string(from: Date())
        let dates = Set(byFilm.values.flatMap { $0 }).filter { $0 >= today }.sorted().prefix(maxDates)

        let isoOffset = ISO8601DateFormatter()
        isoOffset.formatOptions = [.withInternetDateTime]
        let isoOut = ISO8601DateFormatter()
        isoOut.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        var out: [FeedScreening] = []
        for date in dates {
            guard let day = await json("/api/showtimes/by-date?date=\(date)"),
                  let showtimes = day["showtimes"] as? [[String: Any]] else { return nil }
            let related = day["relatedData"] as? [String: Any] ?? [:]
            var films: [String: [String: Any]] = [:]
            for f in (related["films"] as? [[String: Any]]) ?? [] { if let id = f["id"] as? String { films[id] = f } }
            var people: [String: String] = [:]
            for p in (related["castAndCrew"] as? [[String: Any]]) ?? [] {
                guard let id = p["id"] as? String, let n = p["name"] as? [String: Any] else { continue }
                let name = [n["givenName"], n["middleName"], n["familyName"]]
                    .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }.joined(separator: " ")
                if !name.isEmpty { people[id] = name }
            }
            var attributeNames: [String: String] = [:]
            for a in (related["attributes"] as? [[String: Any]]) ?? [] {
                if let id = a["id"] as? String, let n = text(a["name"]) { attributeNames[id] = n }
            }

            for st in showtimes {
                guard let id = st["id"] as? String,
                      let schedule = st["schedule"] as? [String: Any],
                      let startsAt = schedule["startsAt"] as? String,
                      let start = isoOffset.date(from: startsAt),
                      let filmID = st["filmId"] as? String,
                      let film = films[filmID],
                      let title = text(film["title"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !title.isEmpty else { continue }

                let runtime = (film["runtimeInMinutes"] as? Int) ?? (film["runtimeInMinutes"] as? NSNumber)?.intValue
                let directorIDs = ((film["directors"] as? [[String: Any]]) ?? []).compactMap { $0["castAndCrewMemberId"] as? String }
                let directors = directorIDs.compactMap { people[$0] }
                let director = directors.isEmpty ? nil : directors.joined(separator: ", ")

                var formats: [String] = []
                for aid in (st["attributeIds"] as? [String]) ?? [] {
                    let n = (attributeNames[aid] ?? "").lowercased()
                    if n.contains("35mm") { formats.append("35mm") }
                    else if n.contains("70mm") { formats.append("70mm") }
                    else if n.contains("16mm") { formats.append("16mm") }
                }

                let sold = (st["isSoldOut"] as? Bool) == true
                let work = FeedWork(rawName: title, year: nil, runtimeMinutes: runtime, director: director)
                out.append(FeedScreening(
                    rawTitle: title, venueID: venueID, start: isoOut.string(from: start),
                    feedDirectorHint: director, feedRuntimeHint: runtime,
                    ticketURL: "https://tickets.egyptiantheatre.com/order/showtimes/\(id)/seats",
                    rawDescription: nil, videoFormats: formats, works: [work],
                    soldOut: sold ? true : nil))
            }
        }
        return out
    }
}
