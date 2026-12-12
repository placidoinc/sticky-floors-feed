// One scraper per venue. Each parses that venue's own public schedule page.
// A scraper that finds nothing (site redesign, outage) returns [] and logs;
// main decides whether the whole run is trustworthy.

import Foundation

protocol VenueScraper {
    var venueID: String { get }
    func fetch() async throws -> [FeedScreening]
}

private func screening(venue: String, title: String, start: Date, ticketURL: String?) -> FeedScreening {
    FeedScreening(rawTitle: title, venueID: venue, start: NYTime.iso.string(from: start),
                  feedDirectorHint: nil, feedRuntimeHint: nil, ticketURL: ticketURL,
                  rawDescription: nil, videoFormats: [], works: [])
}

/// roxycinemanewyork.com — home page "Now Showing" cards carry an exact
/// timestamp (data-datetime, with UTC offset), a title and a film page link.
struct RoxyScraper: VenueScraper {
    let venueID = "roxy"

    func fetch() async throws -> [FeedScreening] {
        let html = try await Net.string(from: URL(string: "https://www.roxycinemanewyork.com/")!)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        var out: [FeedScreening] = []
        for m in Text.matches("data-datetime='([^']+)'.*?class=\"screening__cta\" href=\"([^\"]+)\">([^<]*)</a>", in: html) {
            guard let start = f.date(from: m[0]) else { continue }
            let title = Text.clean(m[2])
            if title.isEmpty { continue }
            out.append(screening(venue: venueID, title: title, start: start, ticketURL: Text.clean(m[1])))
        }
        return out
    }
}

/// ifccenter.com — the home page's showtimes widget lists each day
/// ("Sat Dec 12"), then each film with one ticket link per time.
struct IFCScraper: VenueScraper {
    let venueID = "ifc"

    func fetch() async throws -> [FeedScreening] {
        let html = try await Net.string(from: URL(string: "https://www.ifccenter.com/")!)
        var out: [FeedScreening] = []
        let days = Text.matches("<div class=\"daily-schedule[^\"]*\">\\s*<h3>([^<]+)</h3>(.*?)(?=<div class=\"daily-schedule|</aside>)", in: html)
        for day in days {
            let header = Text.matches("([A-Za-z]{3})\\s+([0-9]{1,2})\\s*$", in: Text.clean(day[0]))
            guard let h = header.first, let dayNum = Int(h[1]) else { continue }
            for film in Text.matches("<h3><a href=\"[^\"]*\">([^<]+)</a></h3>\\s*<ul class=\"times\">(.*?)</ul>", in: day[1]) {
                let title = Text.clean(film[0])
                for t in Text.matches("<a href=\"([^\"]+)\">\\s*([0-9]{1,2}:[0-9]{2}\\s*[AaPp][Mm])\\s*</a>", in: film[1]) {
                    guard let start = NYTime.date(monthName: h[0], day: dayNum, time: t[1]) else { continue }
                    out.append(screening(venue: venueID, title: title, start: start, ticketURL: Text.clean(t[0])))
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

    func fetch() async throws -> [FeedScreening] {
        let html = try await Net.string(from: URL(string: "https://quadcinema.com/")!)
        var out: [FeedScreening] = []
        let days = Text.matches("<div class=\"day-wrap date-([0-9]+)[^\"]*\">(.*?)(?=<div class=\"day-wrap date-|</main>|<footer)", in: html)
        for day in days {
            guard let dayNum = Int(day[0]) else { continue }
            for film in Text.matches("<h4><a href=\"[^\"]*\">([^<]+)</a></h4><ul class=\"showtimes-list[^\"]*\">(.*?)</ul>", in: day[1]) {
                let title = Text.clean(film[0])
                for t in Text.matches("<li class=\"time-[0-9a-z]+\"><a href=\"([^\"]+)\">([0-9]{1,2}\\.[0-9]{2}[ap]m)</a>", in: film[1]) {
                    guard let start = NYTime.date(dayOfMonth: dayNum, time: t[1]) else { continue }
                    out.append(screening(venue: venueID, title: title, start: start, ticketURL: Text.clean(t[0])))
                }
            }
        }
        return out
    }
}

enum Scrapers {
    static let all: [VenueScraper] = [RoxyScraper(), IFCScraper(), QuadScraper()]
}
