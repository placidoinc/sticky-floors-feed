// Same movie, same theater, same ticket number, two different dates.
//
// Some theaters' ticket pages (Vidiots, Brain Dead: ".../purchase/<number>")
// are ONE showing each. When a theater moves a showing, the directory feed
// (zeitgeists.org) can end up with the old date AND the new date, both
// pointing at the same ticket page. Jackie Brown at Vidiots (Dec 2026) is the
// case that showed it: Jan 2 and Jan 18 both pointed at a page that says
// "Mon, Jan 18 @ 7:30 pm".
//
// The check: for each such group, open the ticket page and keep only the
// dates that page lists. Removing anything needs ALL of:
//   - the page was fetched and parsed (it has a "Date & Time" label with dates),
//   - at least one entry of the group matches a date on the page.
// A page that is unreadable, has no clear date, or matches no entry removes
// nothing (and logs why). Nothing in here can throw or stop the nightly run.

import Foundation

enum TicketDateCheck {
    struct PageDate: Hashable, CustomStringConvertible {
        let month: Int, day: Int, hour: Int, minute: Int
        var description: String { String(format: "%d/%d %d:%02d", month, day, hour, minute) }
    }

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let userAgent = "Mozilla/5.0 (compatible; StickyFloorsFeed/1.0)"
    private static let maxPagesPerRun = 20
    /// Venues whose ".../purchase/<number>" pages are probed every night, so a
    /// change in a page's layout shows up in the log before it matters.
    private static let probeVenues = ["vidiots", "braindead", "vista"]

    static func ticketID(_ url: String?) -> String? {
        guard let url, let r = url.range(of: #"/purchase/\d+"#, options: .regularExpression) else { return nil }
        return String(url[r].dropFirst("/purchase/".count))
    }

    /// Dates listed after the page's "Date & Time" label ("Mon, Jan 18 @ 7:30 pm"),
    /// or nil when the page has no such label or no readable date.
    static func parsePageDates(_ html: String) -> [PageDate]? {
        var text = html
        for pattern in ["(?s)<script[^>]*>.*?</script>", "(?s)<style[^>]*>.*?</style>", "<[^>]+>"] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        text = text.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&nbsp;", with: " ")
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        guard let label = text.range(of: "Date & Time") else { return nil }
        let window = String(text[label.upperBound...].prefix(160))
        guard let regex = try? NSRegularExpression(pattern: #"([A-Za-z]{3}), ([A-Za-z]{3}) (\d{1,2}) @ (\d{1,2}):(\d{2}) ?([ap]m)"#, options: [.caseInsensitive]) else { return nil }
        var out: [PageDate] = []
        let ns = window as NSString
        for m in regex.matches(in: window, range: NSRange(location: 0, length: ns.length)) {
            func g(_ i: Int) -> String { ns.substring(with: m.range(at: i)) }
            guard let month = months.firstIndex(of: g(2).lowercased()).map({ $0 + 1 }),
                  let day = Int(g(3)), let hour12 = Int(g(4)), let minute = Int(g(5)) else { continue }
            let pm = g(6).lowercased() == "pm"
            out.append(PageDate(month: month, day: day, hour: (hour12 % 12) + (pm ? 12 : 0), minute: minute))
        }
        return out.isEmpty ? nil : out
    }

    /// Indices (into `starts`) to drop. Only drops when the page's dates are
    /// known and at least one entry matches them.
    static func entriesToDrop(starts: [PageDate], pageDates: [PageDate]?) -> Set<Int> {
        guard let pageDates, !pageDates.isEmpty else { return [] }
        let page = Set(pageDates)
        let matching = starts.indices.filter { page.contains(starts[$0]) }
        if matching.isEmpty { return [] }
        return Set(starts.indices).subtracting(matching)
    }

    private static func fetchHTML(_ urlString: String?) async -> String? {
        await fetchHTMLWithReason(urlString).html
    }

    /// The page text, or nil plus a short reason (HTTP status / network error).
    private static func fetchHTMLWithReason(_ urlString: String?) async -> (html: String?, reason: String) {
        guard let urlString, let url = URL(string: urlString) else { return (nil, "no URL") }
        do {
            let (data, response) = try await Net.data(from: url, userAgent: userAgent)
            guard 200..<300 ~= response.statusCode else { return (nil, "HTTP \(response.statusCode)") }
            return (String(decoding: data, as: UTF8.self), "ok")
        } catch {
            return (nil, "network error \(error)")
        }
    }

    /// First ~110 characters of readable text around the first mention of "date", for the probe log.
    private static func snippet(_ html: String) -> String {
        var text = html
        for pattern in ["(?s)<script[^>]*>.*?</script>", "(?s)<style[^>]*>.*?</style>", "<[^>]+>"] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        if let r = text.range(of: "date", options: .caseInsensitive) {
            let start = text.index(r.lowerBound, offsetBy: -20, limitedBy: text.startIndex) ?? text.startIndex
            return String(text[start...].prefix(110))
        }
        return "no 'date' text; starts: " + String(text.prefix(90))
    }

    /// Removes stale entries in place; returns log lines. Never throws.
    static func apply(_ screenings: inout [FeedScreening]) async -> [String] {
        var log: [String] = []
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func localDate(_ s: FeedScreening) -> PageDate? {
            guard let d = iso.date(from: s.start) else { return nil }
            let c = calendar.dateComponents([.month, .day, .hour, .minute], from: d)
            guard let mo = c.month, let da = c.day, let h = c.hour, let mi = c.minute else { return nil }
            return PageDate(month: mo, day: da, hour: h, minute: mi)
        }

        var groups: [String: [Int]] = [:]
        for (i, s) in screenings.enumerated() {
            guard let id = ticketID(s.ticketURL) else { continue }
            groups["\(s.venueID)|\(id)|\(s.rawTitle.lowercased())", default: []].append(i)
        }

        var drop = Set<Int>()
        var fetched = 0
        for (key, idxs) in groups.sorted(by: { $0.key < $1.key }) {
            let dated = idxs.compactMap { i in localDate(screenings[i]).map { (i, $0) } }
            guard Set(dated.map { $0.1 }).count > 1 else { continue }   // one date: nothing to check
            let label = key.replacingOccurrences(of: "|", with: " ")
            guard fetched < maxPagesPerRun else {
                log.append("TICKET-CHECK \(label): skipped (page limit \(maxPagesPerRun) reached), kept all")
                continue
            }
            fetched += 1
            guard let html = await fetchHTML(screenings[idxs[0]].ticketURL) else {
                log.append("TICKET-CHECK \(label): ticket page could not be fetched, kept all \(dated.count) dates")
                continue
            }
            guard let pageDates = parsePageDates(html) else {
                log.append("TICKET-CHECK \(label): ticket page has no readable date, kept all \(dated.count) dates")
                continue
            }
            let dropPositions = entriesToDrop(starts: dated.map { $0.1 }, pageDates: pageDates)
            if dropPositions.isEmpty {
                let why = dated.contains { pageDates.contains($0.1) } ? "page lists all of them" : "page matches none of them"
                log.append("TICKET-CHECK \(label): page dates \(pageDates.map { $0.description }), \(why), kept all \(dated.count) dates")
                continue
            }
            let droppedStarts = dropPositions.sorted().map { screenings[dated[$0].0].start }
            let keptStarts = dated.indices.filter { !dropPositions.contains($0) }.map { screenings[dated[$0].0].start }
            for pos in dropPositions { drop.insert(dated[pos].0) }
            log.append("TICKET-CHECK \(label): page dates \(pageDates.map { $0.description }); dropped \(droppedStarts), kept \(keptStarts)")
        }

        // Probe: up to 3 ticket pages per venue, every night, log only.
        for venue in probeVenues {
            // Upcoming showings only: a ticket page for a showing that has already
            // happened looks different and would make the probe look broken.
            let samples = screenings.filter {
                $0.venueID == venue && ticketID($0.ticketURL) != nil && (iso.date(from: $0.start) ?? .distantPast) > Date().addingTimeInterval(3600)
            }.prefix(3)
            if samples.isEmpty { log.append("TICKET-CHECK probe \(venue): no ticket link to probe"); continue }
            for s in samples {
                let result = await fetchHTMLWithReason(s.ticketURL)
                guard let html = result.html else {
                    log.append("TICKET-CHECK probe \(venue) \(ticketID(s.ticketURL) ?? "?"): page could not be fetched (\(result.reason))")
                    continue
                }
                if let dates = parsePageDates(html) {
                    log.append("TICKET-CHECK probe \(venue) \(ticketID(s.ticketURL) ?? "?"): readable, dates \(dates.map { $0.description })")
                } else {
                    log.append("TICKET-CHECK probe \(venue) \(ticketID(s.ticketURL) ?? "?"): no readable \"Date & Time\"; text: \(snippet(html))")
                }
            }
        }

        if !drop.isEmpty {
            screenings = screenings.enumerated().filter { !drop.contains($0.offset) }.map { $0.element }
        }
        return log
    }

    /// Built-in checks on fixtures. Returns failure descriptions (empty = all passed).
    static func selfTest() -> (passed: Int, failures: [String]) {
        var passed = 0
        var failures: [String] = []
        func check(_ name: String, _ ok: Bool) { if ok { passed += 1 } else { failures.append(name) } }
        func page(_ dates: String) -> String {
            "<html><body><p>Checkout</p><h2>Jackie Brown on 35mm</h2><div>Date &amp; Time</div><div>\(dates)</div><div>Auditorium 1 - main</div></body></html>"
        }
        let jan2 = PageDate(month: 1, day: 2, hour: 18, minute: 0)
        let jan18 = PageDate(month: 1, day: 18, hour: 19, minute: 30)

        check("parse one date", parsePageDates(page("Mon, Jan 18 @ 7:30 pm")) == [jan18])
        check("parse two dates", parsePageDates(page("Sat, Jan 2 @ 6:00 pm Mon, Jan 18 @ 7:30 pm")) == [jan2, jan18])
        check("12:15 am is hour 0", parsePageDates(page("Fri, Feb 5 @ 12:15 am")) == [PageDate(month: 2, day: 5, hour: 0, minute: 15)])
        check("12:00 pm is hour 12", parsePageDates(page("Fri, Feb 5 @ 12:00 pm")) == [PageDate(month: 2, day: 5, hour: 12, minute: 0)])
        check("no label is unreadable", parsePageDates("<html><body>Mon, Jan 18 @ 7:30 pm</body></html>") == nil)
        check("label without a date is unreadable", parsePageDates(page("coming soon")) == nil)

        // Jackie Brown: page says Jan 18 only; Jan 2 is dropped, Jan 18 kept.
        check("stale date dropped", entriesToDrop(starts: [jan2, jan18], pageDates: [jan18]) == [0])
        // A real two-date page keeps both.
        check("real two-date case kept", entriesToDrop(starts: [jan2, jan18], pageDates: [jan2, jan18]).isEmpty)
        // Unreadable page removes nothing.
        check("unreadable page keeps all", entriesToDrop(starts: [jan2, jan18], pageDates: nil).isEmpty)
        // A page that matches neither entry removes nothing.
        check("no match keeps all", entriesToDrop(starts: [jan2, jan18], pageDates: [PageDate(month: 3, day: 1, hour: 20, minute: 0)]).isEmpty)
        check("ticket id with trailing slash", ticketID("https://vidiotsfoundation.org/purchase/5063536/") == "5063536")
        check("ticket id without slash", ticketID("https://vidiotsfoundation.org/purchase/5063536") == "5063536")
        check("non-purchase url has no id", ticketID("https://tickets.egyptiantheatre.com/order/showtimes/1001-2818/seats") == nil)
        return (passed, failures)
    }
}
