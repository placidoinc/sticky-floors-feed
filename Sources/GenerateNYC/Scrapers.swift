// One scraper per venue. Each parses that venue's own public schedule page.
// A scraper that finds nothing (site redesign, outage) returns [] and logs;
// main decides whether the whole run is trustworthy.

import Foundation

protocol VenueScraper {
    var venueID: String { get }
    func fetch() async throws -> [FeedScreening]
}

/// Venues whose per-screening link is an information page, not checkout. The
/// feed leaves ticketURL empty for them so the app shows the venue-only
/// (outlined) stub, which opens the venue's own site.
private let infoLinkVenues: Set<String> = ["anthology", "maysles", "spectacle"]

private func screening(venue: String, title: String, start: Date, ticketURL: String?) -> FeedScreening {
    FeedScreening(rawTitle: title, venueID: venue, start: NYTime.iso.string(from: start),
                  feedDirectorHint: nil, feedRuntimeHint: nil,
                  ticketURL: infoLinkVenues.contains(venue) ? nil : ticketURL,
                  rawDescription: nil, videoFormats: [], works: [])
}

/// Per-film-page metadata, shared by venues whose schedule lists titles only.
struct FilmMeta { var year: String?; var runtime: Int?; var director: String?
    var any: Bool { year != nil || runtime != nil || director != nil } }

private func apply(_ m: FilmMeta, title: String, to s: inout FeedScreening) {
    s.feedDirectorHint = m.director
    s.feedRuntimeHint = m.runtime
    if m.any { s.works = [FeedWork(rawName: title, year: m.year, runtimeMinutes: m.runtime, director: m.director)] }
}

/// roxycinemanewyork.com — home page "Now Showing" cards carry an exact
/// timestamp (data-datetime, with UTC offset), a title and a film page link.
struct RoxyScraper: VenueScraper {
    let venueID = "roxy"

    private struct Details { var year: String?; var runtime: Int?; var director: String? }

    /// Film pages carry "Genres | 1984 | 160MIN" and a Director block.
    /// A failed fetch just means that film has no details.
    private func details(for url: String) async -> Details {
        guard let u = URL(string: url), let html = try? await Net.string(from: u) else { return Details() }
        var d = Details()
        if let m = Text.matches("class='event-hero__info'>\\s*([^<]*)<", in: html).first {
            let parts = m[0].components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            for p in parts {
                if d.year == nil, let y = Text.matches("^([0-9]{4})$", in: p).first { d.year = y[0] }
                if d.runtime == nil, let r = Text.matches("^([0-9]+)\\s*MIN$", in: p).first { d.runtime = Int(r[0]) }
            }
        }
        if let m = Text.matches("class='event-info__header'>\\s*Director\\s*</p>\\s*<p class='event-info__info'>\\s*([^<]+)<", in: html).first {
            d.director = Text.clean(m[0])
        }
        return d
    }

    func fetch() async throws -> [FeedScreening] {
        let html = try await Net.string(from: URL(string: "https://www.roxycinemanewyork.com/")!)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        var out: [FeedScreening] = []
        var cache: [String: Details] = [:]
        for m in Text.matches("data-datetime='([^']+)'.*?class=\"screening__cta\" href=\"([^\"]+)\">([^<]*)</a>", in: html) {
            guard let start = f.date(from: m[0]) else { continue }
            let title = Text.clean(m[2])
            if title.isEmpty { continue }
            let url = Text.clean(m[1])
            if cache[url] == nil { cache[url] = await details(for: url) }
            let d = cache[url] ?? Details()
            var s = screening(venue: venueID, title: title, start: start, ticketURL: url)
            s.feedDirectorHint = d.director
            s.feedRuntimeHint = d.runtime
            if d.year != nil || d.runtime != nil || d.director != nil {
                s.works = [FeedWork(rawName: title, year: d.year, runtimeMinutes: d.runtime, director: d.director)]
            }
            out.append(s)
        }
        return out
    }
}

/// ifccenter.com — the home page's showtimes widget lists each day
/// ("Sat Dec 12"), then each film with one ticket link per time.
struct IFCScraper: VenueScraper {
    let venueID = "ifc"

    private struct Details { var year: String?; var runtime: Int?; var director: String? }

    /// Each film has its own page with a "Film Details" list (Year, Running
    /// Time, Director). The house poster needs these, so fetch once per film.
    /// A failed fetch just means that film has no details.
    private func details(for url: String) async -> Details {
        guard let u = URL(string: url), let html = try? await Net.string(from: u) else { return Details() }
        func field(_ name: String) -> String? {
            Text.matches("<strong>\(name)</strong>\\s*([^<]+)</li>", in: html).first.map { Text.clean($0[0]) }
        }
        let runtime = field("Running Time").flatMap { Text.matches("([0-9]+)", in: $0).first.flatMap { Int($0[0]) } }
        let year = field("Year").flatMap { Text.matches("([0-9]{4})", in: $0).first?[0] }
        return Details(year: year, runtime: runtime, director: field("Director"))
    }

    func fetch() async throws -> [FeedScreening] {
        let html = try await Net.string(from: URL(string: "https://www.ifccenter.com/")!)
        var out: [FeedScreening] = []
        var cache: [String: Details] = [:]
        let days = Text.matches("<div class=\"daily-schedule[^\"]*\">\\s*<h3>([^<]+)</h3>(.*?)(?=<div class=\"daily-schedule|</aside>)", in: html)
        for day in days {
            let header = Text.matches("([A-Za-z]{3})\\s+([0-9]{1,2})\\s*$", in: Text.clean(day[0]))
            guard let h = header.first, let dayNum = Int(h[1]) else { continue }
            for film in Text.matches("<h3><a href=\"([^\"]*)\">([^<]+)</a></h3>\\s*<ul class=\"times\">(.*?)</ul>", in: day[1]) {
                let filmURL = Text.clean(film[0])
                let title = Text.clean(film[1])
                if cache[filmURL] == nil { cache[filmURL] = await details(for: filmURL) }
                let d = cache[filmURL] ?? Details()
                for t in Text.matches("<a href=\"([^\"]+)\">\\s*([0-9]{1,2}:[0-9]{2}\\s*[AaPp][Mm])\\s*</a>", in: film[2]) {
                    guard let start = NYTime.date(monthName: h[0], day: dayNum, time: t[1]) else { continue }
                    var s = screening(venue: venueID, title: title, start: start, ticketURL: Text.clean(t[0]))
                    s.feedDirectorHint = d.director
                    s.feedRuntimeHint = d.runtime
                    if d.year != nil || d.runtime != nil || d.director != nil {
                        s.works = [FeedWork(rawName: title, year: d.year, runtimeMinutes: d.runtime, director: d.director)]
                    }
                    out.append(s)
                }
            }
        }
        return out
    }
}

/// quadcinema.com — home page lists the next 7 days; each day block holds
/// films with one time link per showing. Days carry only a day number.
struct QuadScraper: VenueScraper {
    let venueID = "quad"

    /// Film pages carry JSON-LD with the director only.
    private func details(for url: String) async -> FilmMeta {
        guard let u = URL(string: url), let html = try? await Net.string(from: u) else { return FilmMeta() }
        let d = Text.matches("\"director\"\\s*:\\s*\\{[^}]*\"name\"\\s*:\\s*\"([^\"]+)\"", in: html).first.map { Text.clean($0[0]) }
        return FilmMeta(year: nil, runtime: nil, director: d)
    }

    func fetch() async throws -> [FeedScreening] {
        let html = try await Net.string(from: URL(string: "https://quadcinema.com/")!)
        var out: [FeedScreening] = []
        var cache: [String: FilmMeta] = [:]
        let days = Text.matches("<div class=\"day-wrap date-([0-9]+)[^\"]*\">(.*?)(?=<div class=\"day-wrap date-|</main>|<footer)", in: html)
        for day in days {
            guard let dayNum = Int(day[0]) else { continue }
            for film in Text.matches("<h4><a href=\"([^\"]*)\">([^<]+)</a></h4><ul class=\"showtimes-list[^\"]*\">(.*?)</ul>", in: day[1]) {
                let title = Text.clean(film[1])
                let filmURL = Text.clean(film[0])
                if cache[filmURL] == nil { cache[filmURL] = await details(for: filmURL) }
                let meta = cache[filmURL] ?? FilmMeta()
                for t in Text.matches("<li class=\"time-[0-9a-z]+\"><a href=\"([^\"]+)\">([0-9]{1,2}\\.[0-9]{2}[ap]m)</a>", in: film[2]) {
                    guard let start = NYTime.date(dayOfMonth: dayNum, time: t[1]) else { continue }
                    var sc = screening(venue: venueID, title: title, start: start, ticketURL: Text.clean(t[0]))
                    apply(meta, title: title, to: &sc)
                    out.append(sc)
                }
            }
        }
        return out
    }
}

/// metrograph.com/nyc — one page lists about 26 days. Each day block has an
/// explicit date in its id, then films with "Director / year / NNmin / format"
/// metadata and one link per time (sold-out times have no link).
struct MetrographScraper: VenueScraper {
    let venueID = "metrograph"

    func fetch() async throws -> [FeedScreening] {
        let html = try await Net.string(from: URL(string: "https://metrograph.com/nyc/")!)
        var out: [FeedScreening] = []
        let days = Text.matches("<div class=\"calendar-list-day movies-grid\" id=\"calendar-list-day-([0-9]{4})-([0-9]{2})-([0-9]{2})\">(.*?)(?=<div class=\"calendar-list-day movies-grid\"|<footer)", in: html)
        for day in days {
            guard let y = Int(day[0]), let mo = Int(day[1]), let d = Int(day[2]) else { continue }
            for film in Text.matches("class=\"title\">([^<]+)</a></h4>(.*?)<div class=\"showtimes\">(.*?)</div></div>", in: day[3]) {
                let title = Text.clean(film[0])
                var year: String?; var runtime: Int?; var director: String?; var format: String?
                if let meta = Text.matches("<div class=\"film-metadata\">([^<]*)</div>", in: film[1]).first {
                    let parts = Text.clean(meta[0]).components(separatedBy: " / ")
                    for (i, p) in parts.enumerated() {
                        if Text.matches("^[0-9]{4}$", in: p).first != nil { year = p }
                        else if let r = Text.matches("^([0-9]+)min$", in: p).first { runtime = Int(r[0]) }
                        else if i == parts.count - 1 && parts.count >= 3 { format = p }
                        else if i == 0 { director = p }
                    }
                }
                let work = FeedWork(rawName: title, year: year, runtimeMinutes: runtime, director: director)
                for t in Text.matches("<a ([^>]*)>([0-9]{1,2}:[0-9]{2}[ap]m)</a>", in: film[2]) {
                    guard let start = NYTime.date(year: y, month: mo, day: d, time: t[1]) else { continue }
                    let href = Text.matches("href=\"([^\"]+)\"", in: t[0]).first?[0]
                    var s = screening(venue: venueID, title: title, start: start, ticketURL: href.map { Text.clean($0) })
                    s.feedDirectorHint = director
                    s.feedRuntimeHint = runtime
                    s.videoFormats = format.map { [$0] } ?? []
                    s.works = [work]
                    if href == nil { s.soldOut = true }
                    out.append(s)
                }
            }
        }
        return out
    }
}

/// filmforum.org/now_playing — a 7-day table. Each day block is labelled only
/// by its day number, and times carry no AM/PM ("12:20 3:00 5:40"), so the
/// meridiem is inferred: a film's times are listed in order, so each time is
/// the earliest one after the previous. The first time of a film is AM only
/// for 10 and 11 (kids' matinees), PM otherwise. A lone 10 PM first showing
/// would be misread as morning; Film Forum does not do those.
struct FilmForumScraper: VenueScraper {
    let venueID = "filmforum"

    /// Film pages say "Italy/France, 1976 / Directed by X / Approx. 129 min."
    private func details(for url: String) async -> FilmMeta {
        guard let u = URL(string: url), let html = try? await Net.string(from: u) else { return FilmMeta() }
        let head = Text.matches("<p><strong>((?:(?!</strong>)[^<]|<br />)*?Directed by(?:(?!</strong>)[^<]|<br />)*)</strong>", in: html).first?[0] ?? ""
        let text = Text.clean(head.replacingOccurrences(of: "<br />", with: " | "))
        let year = Text.matches("(?:^|[ ,])((?:19|20)[0-9]{2})(?:[ ,|]|$)", in: text).first?[0]
        let runtime = Text.matches("([0-9]{2,3}) min", in: text).first.flatMap { Int($0[0]) }
        let director = Text.matches("Directed by ([^|]+)", in: text).first.map { Text.clean($0[0]) }
        return FilmMeta(year: year, runtime: runtime, director: director)
    }

    func fetch() async throws -> [FeedScreening] {
        let html = try await Net.string(from: URL(string: "https://filmforum.org/now_playing")!)
        var out: [FeedScreening] = []
        var cache: [String: FilmMeta] = [:]
        let days = Text.matches("<div id=\"tabs-[0-9]\">\\s*<!-- ([0-9]+) -->(.*?)(?=<div id=\"tabs-[0-9]\">|<div class=\"module )", in: html)
        for day in days {
            guard let dayNum = Int(day[0]) else { continue }
            for film in Text.matches("<strong><a href=\"([^\"]+)\">([^<]+)</a></strong><br />\\s*(.*?)</p>", in: day[1]) {
                let url = Text.clean(film[0]), title = Text.clean(film[1])
                if cache[url] == nil { cache[url] = await details(for: url) }
                let meta = cache[url] ?? FilmMeta()
                var previous = -1
                for t in Text.matches("<span>([0-9]{1,2}):([0-9]{2})", in: film[2]) {
                    guard let h = Int(t[0]), let m = Int(t[1]) else { continue }
                    let am = (h % 12) * 60 + m
                    let candidates = [am, am + 720]
                    let minutes: Int
                    if previous < 0 { minutes = (h == 10 || h == 11) ? candidates[0] : candidates[1] }
                    else { minutes = candidates.first { $0 > previous } ?? candidates[1] }
                    previous = minutes
                    guard let start = NYTime.date(dayOfMonth: dayNum, minutes: minutes) else { continue }
                    var sc = screening(venue: venueID, title: title, start: start, ticketURL: url)
                    apply(meta, title: title, to: &sc)
                    out.append(sc)
                }
            }
        }
        return out
    }
}

/// nitehawkcinema.com/williamsburg — one page per day at /williamsburg/YYYY-MM-DD/N/
/// (N = days from today). The site books about two weeks out; stop after two
/// empty days in a row. Sold-out times have no usable ticket link.
struct NitehawkScraper: VenueScraper {
    let venueID = "nitehawk"

    /// Movie pages have "Director: X  Run Time: 115 min.  Release Year: 2026".
    private func details(for url: String) async -> FilmMeta {
        guard let u = URL(string: url), let html = try? await Net.string(from: u) else { return FilmMeta() }
        func field(_ label: String) -> String? {
            Text.matches("show-spec-label\">\(label):</span>\\s*([^<]+)<", in: html).first.map { Text.clean($0[0]) }
        }
        let runtime = field("Run Time").flatMap { Text.matches("([0-9]+)", in: $0).first.flatMap { Int($0[0]) } }
        let year = field("Release Year").flatMap { Text.matches("((?:19|20)[0-9]{2})", in: $0).first?[0] }
        return FilmMeta(year: year, runtime: runtime, director: field("Director"))
    }

    func fetch() async throws -> [FeedScreening] {
        var out: [FeedScreening] = []
        var cache: [String: FilmMeta] = [:]
        let cal = NYTime.calendar
        let today = cal.startOfDay(for: Date())
        var emptyInARow = 0
        for offset in 0..<24 {
            guard let day = cal.date(byAdding: .day, value: offset, to: today) else { continue }
            let c = cal.dateComponents([.year, .month, .day], from: day)
            guard let y = c.year, let m = c.month, let d = c.day else { continue }
            let path = String(format: "%04d-%02d-%02d/%d", y, m, d, offset)
            let html: String
            do { html = try await Net.string(from: URL(string: "https://nitehawkcinema.com/williamsburg/\(path)/")!) }
            catch { emptyInARow += 1; if emptyInARow >= 2 { break } else { continue } }

            var found = 0
            for block in Text.matches("<li class=\"show-container thumbnail\"(.*?)(?=<li class=\"show-container thumbnail\"|$)", in: html) {
                guard let title = Text.matches("class=\"show-title\">([^<]+)<", in: block[0]).first.map({ Text.clean($0[0]) }),
                      !title.isEmpty else { continue }
                var meta = FilmMeta()
                if let link = Text.matches("class=\"overlay-link\" href=\"([^\"?]+)", in: block[0]).first?[0] {
                    if cache[link] == nil { cache[link] = await details(for: link) }
                    meta = cache[link] ?? FilmMeta()
                }
                for t in Text.matches("<(?:a|span) href=\"([^\"]*)\"[^>]*class=\"(showtime[^\"]*)\"[^>]*>\\s*([0-9]{1,2}:[0-9]{2}\\s*[ap]m)", in: block[0]) {
                    guard let start = NYTime.date(year: y, month: m, day: d, time: t[2]) else { continue }
                    let soldOut = t[1].contains("sold-out")
                    var sc = screening(venue: venueID, title: title, start: start,
                                       ticketURL: (soldOut || t[0].isEmpty) ? nil : Text.clean(t[0]))
                    if soldOut { sc.soldOut = true }
                    apply(meta, title: title, to: &sc)
                    out.append(sc)
                    found += 1
                }
            }
            emptyInARow = found == 0 ? emptyInARow + 1 : 0
            if emptyInARow >= 2 { break }
        }
        return out
    }
}

/// anthologyfilmarchives.org — monthly list view. Each day has a header
/// ("Saturday, December 12"), then showings: time, title, "by <directors>",
/// and "1963, 79 min, 35mm". We read this month and next, and drop days
/// before today. The link is the screening's own page on their site.
struct AnthologyScraper: VenueScraper {
    let venueID = "anthology"

    func fetch() async throws -> [FeedScreening] {
        let cal = NYTime.calendar
        let now = Date()
        let startOfToday = cal.startOfDay(for: now)
        var out: [FeedScreening] = []
        let monthNames = ["january", "february", "march", "april", "may", "june", "july",
                          "august", "september", "october", "november", "december"]
        for offset in 0...1 {
            guard let base = cal.date(byAdding: .month, value: offset, to: now) else { continue }
            let year = cal.component(.year, from: base), month = cal.component(.month, from: base)
            let pageURL = "https://www.anthologyfilmarchives.org/film_screenings/calendar?view=list&month=\(month)&year=\(year)"
            let html: String
            do { html = try await Net.string(from: URL(string: pageURL)!) } catch { continue }
            let days = Text.matches("<h3 class=\"current-day\">[A-Za-z]+,\\s*([A-Za-z]+)\\s+([0-9]+)\\s*</h3>(.*?)(?=<a name=\"day-|<footer|$)", in: html)
            for day in days {
                guard let dayNum = Int(day[1]), monthNames.contains(day[0].lowercased()) else { continue }
                for sh in Text.matches("<a name=\"showing-([0-9]+)\">\\s*([0-9]{1,2}:[0-9]{2}\\s*[AP]M)</a>.*?<span class=\"film-title\">([^<]+)</span><br />\\s*(.*?)<span class=\"share-toggle\"", in: day[2]) {
                    guard let start = NYTime.date(year: year, month: month, day: dayNum, time: sh[1]),
                          start >= startOfToday else { continue }
                    let title = Text.clean(sh[2])
                    var director: String?; var year4: String?; var runtime: Int?; var format: String?
                    for line in sh[3].components(separatedBy: "<br") {
                        let text = Text.clean(line.replacingOccurrences(of: "/>", with: "").replacingOccurrences(of: ">", with: ""))
                        if text.hasPrefix("by ") { director = String(text.dropFirst(3)) }
                        else if let m = Text.matches("^([0-9]{4}),\\s*([0-9]+)\\s*min(?:,\\s*(.+))?$", in: text).first {
                            year4 = m[0]; runtime = Int(m[1]); if m.count > 2, !m[2].isEmpty { format = m[2].components(separatedBy: ". ").first.flatMap { $0.contains("(") || $0.contains(" + ") ? nil : $0 } }
                        }
                    }
                    let link = "https://www.anthologyfilmarchives.org/film_screenings/calendar?view=list&month=\(month)&year=\(year)#showing-\(sh[0])"
                    var s = screening(venue: venueID, title: title, start: start, ticketURL: link)
                    s.feedDirectorHint = director
                    s.feedRuntimeHint = runtime
                    s.videoFormats = format.map { [$0] } ?? []
                    s.works = [FeedWork(rawName: title, year: year4, runtimeMinutes: runtime, director: director)]
                    out.append(s)
                }
            }
        }
        return out
    }
}

/// maysles.org/calendar — a Squarespace site; appending ?format=json returns
/// the calendar as data, with each event's start as epoch milliseconds (true
/// UTC, so no time-zone guessing). Past events are included; drop them.
struct MayslesScraper: VenueScraper {
    let venueID = "maysles"

    func fetch() async throws -> [FeedScreening] {
        let text = try await Net.string(from: URL(string: "https://www.maysles.org/calendar?format=json")!)
        guard let root = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else { return [] }
        let startOfToday = NYTime.calendar.startOfDay(for: Date())
        var out: [FeedScreening] = []
        for item in items {
            guard let rawTitle = item["title"] as? String,
                  let ms = (item["startDate"] as? NSNumber)?.doubleValue else { continue }
            let start = Date(timeIntervalSince1970: ms / 1000)
            guard start >= startOfToday else { continue }
            let title = Text.clean(rawTitle).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            if title.isEmpty { continue }
            let path = item["fullUrl"] as? String
            out.append(screening(venue: venueID, title: title, start: start,
                                 ticketURL: path.map { "https://www.maysles.org" + $0 }))
        }
        return out
    }
}

/// spectacletheater.com — the home page embeds /spex-rolling.html, a 7-day
/// table. The header row carries each date in an HTML comment (<!-- 2026-12-12 -->);
/// each cell is one screening (link, time, poster whose alt text is the title).
/// Cells can span several rows (rowspan), so columns are tracked explicitly.
/// Spectacle is cash-only at the door and also sells advance tickets via its
/// film pages, so the cell's link is used as the ticket link.
struct SpectacleScraper: VenueScraper {
    let venueID = "spectacle"

    func fetch() async throws -> [FeedScreening] {
        let html = try await Net.string(from: URL(string: "https://www.spectacletheater.com/spex-rolling.html")!)
        let dates = Text.matches("<th>[^<]*<!-- ([0-9]{4})-([0-9]{2})-([0-9]{2}) -->", in: html)
            .compactMap { m -> (Int, Int, Int)? in
                guard let y = Int(m[0]), let mo = Int(m[1]), let d = Int(m[2]) else { return nil }
                return (y, mo, d)
            }
        guard !dates.isEmpty else { return [] }
        var out: [FeedScreening] = []
        var blocked: [Int: Int] = [:] // column -> rows still occupied by a rowspan
        for row in Text.matches("<tr>(.*?)</tr>", in: html) {
            if row[0].contains("<th") { continue }
            var col = 0
            for cell in Text.matches("<td([^>]*)>(.*?)</td>", in: row[0]) {
                while blocked[col, default: 0] > 0 { col += 1 }
                let span = Text.matches("rowspan=\"([0-9]+)\"", in: cell[0]).first.flatMap { Int($0[0]) } ?? 1
                defer { if span > 1 { blocked[col] = span }; col += 1 }
                guard col < dates.count,
                      let t = Text.matches("([0-9]{1,2}:[0-9]{2})(?:&#8239;|&nbsp;|\\s)*([AaPp][Mm])", in: cell[1]).first,
                      let title = Text.matches("alt=\"([^\"]+)\"", in: cell[1]).first.map({ Text.clean($0[0]) }),
                      !title.isEmpty,
                      let start = NYTime.date(year: dates[col].0, month: dates[col].1, day: dates[col].2, time: t[0] + t[1])
                else { continue }
                var link: String? = Text.matches("<a href=\"([^\"]+)\"", in: cell[1]).first.map { Text.clean($0[0]) }
                if let l = link, l.hasPrefix("/") { link = "https://www.spectacletheater.com" + l }
                out.append(screening(venue: venueID, title: title, start: start, ticketURL: link))
            }
            for k in Array(blocked.keys) where blocked[k]! > 0 { blocked[k]! -= 1 }
        }
        return out
    }
}

/// bam.org/film — the listing links to one page per film; each page that is
/// showing has an "UPCOMING Screenings" list ("Sun, Dec 13 at 3:30PM") whose
/// links go straight to checkout, plus "Directed by X", "(2026)" and "197min".
/// Pages for past films have no list and yield nothing.
struct BAMScraper: VenueScraper {
    let venueID = "bam"

    func fetch() async throws -> [FeedScreening] {
        let listing = try await Net.string(from: URL(string: "https://www.bam.org/film")!)
        var seen = Set<String>()
        var paths: [String] = []
        for m in Text.matches("href=\"(/film/20[0-9]{2}/[^\"#?]+)\"", in: listing) where seen.insert(m[0]).inserted { paths.append(m[0]) }
        var out: [FeedScreening] = []
        for path in paths {
            guard let u = URL(string: "https://www.bam.org" + path), let html = try? await Net.string(from: u) else { continue }
            let times = Text.matches("<li><a href='([^']+)'><span class='perfData'>[A-Za-z]{3}, ([A-Za-z]{3}) ([0-9]{1,2}) at ([0-9]{1,2})(?::([0-9]{2}))?\\s*([AaPp][Mm])</span>", in: html)
            if times.isEmpty { continue }
            guard let title = Text.matches("<h1>([^<]+)</h1>", in: html).first.map({ Text.clean($0[0]) }), !title.isEmpty else { continue }
            let director = Text.matches("<span>Directed by ([^<]+)</span>", in: html).first.map { Text.clean($0[0]) }
            let year = Text.matches("<span>\\(((?:19|20)[0-9]{2})\\)</span>", in: html).first?[0]
            let runtime = Text.matches("([0-9]{2,3})\\s*min", in: html).first.flatMap { Int($0[0]) }
            let meta = FilmMeta(year: year, runtime: runtime, director: director)
            for t in times {
                guard let day = Int(t[2]) else { continue }
                let minutes = t[4].isEmpty ? "00" : t[4]
                guard let start = NYTime.date(monthName: t[1], day: day, time: "\(t[3]):\(minutes) \(t[5])") else { continue }
                var sc = screening(venue: venueID, title: title, start: start, ticketURL: Text.clean(t[0]))
                apply(meta, title: title, to: &sc)
                out.append(sc)
            }
        }
        return out
    }
}

enum Scrapers {
    static let all: [VenueScraper] = [RoxyScraper(), IFCScraper(), QuadScraper(), MetrographScraper(), FilmForumScraper(), NitehawkScraper(), AnthologyScraper(), MayslesScraper(), SpectacleScraper(), BAMScraper()]
}
