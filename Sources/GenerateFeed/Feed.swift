import Foundation

struct Feed: Encodable {
    let generatedAt: String
    let venues: [FeedVenue]
    let organizers: [FeedOrganizer]
    let screenings: [FeedScreening]
}

@main
struct GenerateFeed {
    static func main() async throws {
        print("Fetching zeitgeists.org LA feed…")
        var screenings = try await ZeitgeistsFetch.fetchScreenings()
        print("Kept \(screenings.count) screenings at tracked venues.")

        // A venue can list one showing twice (New Beverly publishes a second
        // event page, "...-2", for the same film and time). Same venue, same
        // start and same title is the same showing: keep the first.
        var seenShowings = Set<String>()
        let beforeDedupe = screenings.count
        screenings = screenings.filter { seenShowings.insert("\($0.venueID)|\($0.start)|\($0.rawTitle)").inserted }
        print("Removed \(beforeDedupe - screenings.count) duplicate showing(s).")

        // The Egyptian is not in the zeitgeists feed, so read its own site. A
        // failed scan is not the same as "no shows": on failure keep the
        // Egyptian's still-upcoming showings from the last published feed and
        // raise a warning (venue-warnings.txt makes the workflow end red).
        var warnings: [String] = []
        if let egyptian = await EgyptianScraper.fetchScreenings() {
            print("Egyptian Theatre: \(egyptian.count) screenings from its own site.")
            screenings += egyptian
        } else {
            let carried = previousUpcomingScreenings(venueID: "egyptian")
            print("Egyptian Theatre: scan FAILED, kept \(carried.count) upcoming screenings from the last feed.")
            warnings.append("egyptian: scan of egyptiantheatre.com failed; kept \(carried.count) screenings from the previous feed")
            screenings += carried
        }

        // American Cinematheque's own site for the venues zeitgeists covers
        // poorly or not at all. Directors Village has no zeitgeists data; for
        // the Aero (a single screen) the two sources are merged by start time,
        // keeping zeitgeists' showings that American Cinematheque lacks.
        for (locationID, venueID) in [(54, "aero"), (181, "directorsvillage")] {
            guard let list = await AmericanCinemathequeScraper.fetchScreenings(locationID: locationID, venueID: venueID) else {
                print("\(venueID): scan of americancinematheque.com FAILED; keeping zeitgeists data.")
                warnings.append("\(venueID): scan of americancinematheque.com failed")
                continue
            }
            let existing = screenings.filter { $0.venueID == venueID }
            let known = Set(list.map { $0.start })
            let extra = existing.filter { !known.contains($0.start) }
            screenings.removeAll { $0.venueID == venueID }
            screenings += list + extra
            print("\(venueID): \(list.count) from americancinematheque.com + \(extra.count) only in zeitgeists.")
        }

        print("Scraping Vista Theatre's own site for gap-fill metadata…")
        let vistaFilms = await VistaScraper.fetchCurrentFilms()
        var vistaByKey: [String: ScrapedFilmMeta] = [:]
        for film in vistaFilms { vistaByKey[looseTitleKey(film.title)] = film }

        var filled = 0
        for i in screenings.indices where screenings[i].venueID == "vista" {
            guard screenings[i].feedDirectorHint == nil,
                  let match = vistaByKey[looseTitleKey(screenings[i].rawTitle)] else { continue }
            if screenings[i].feedDirectorHint == nil { screenings[i].feedDirectorHint = match.director }
            if screenings[i].feedRuntimeHint == nil { screenings[i].feedRuntimeHint = match.runtimeMinutes }
            filled += 1
        }
        print("Filled \(filled) Vista screening(s) with scraped director/runtime hints.")

        DirectorCorrections.apply(to: &screenings)

        // Same movie + theater + ticket number on two dates: keep only the
        // dates the ticket page lists (see TicketDateCheck.swift). Never throws.
        let selfTest = TicketDateCheck.selfTest()
        print("TICKET-CHECK selftest: \(selfTest.passed) passed, \(selfTest.failures.count) failed")
        for failure in selfTest.failures {
            warnings.append("ticket-date check self-test failed: \(failure)")
        }
        for line in await TicketDateCheck.apply(&screenings) { print(line) }

        // A source quietly dropping a venue (the Egyptian sat at zero for
        // eleven days, unnoticed) shows up as that venue's count collapsing.
        // Flag any venue that falls below 40% of its previous count so the
        // run ends red and GitHub emails. A genuinely quiet venue can trip
        // this once; that is the price of not missing a real outage.
        var nowCounts: [String: Int] = [:]
        for s in screenings { nowCounts[s.venueID, default: 0] += 1 }
        for (venue, before) in previousVenueCounts().sorted(by: { $0.key < $1.key }) where before >= 10 {
            let now = nowCounts[venue, default: 0]
            if now * 5 < before * 2 {
                warnings.append("\(venue): \(now) screenings now vs \(before) last run")
            }
        }

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let feed = Feed(
            generatedAt: isoFormatter.string(from: Date()),
            venues: Venues.all,
            organizers: Venues.organizers,
            screenings: screenings
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(feed)

        let outputURL = URL(fileURLWithPath: "docs/feed.json")
        try data.write(to: outputURL)
        print("Wrote \(data.count) bytes to \(outputURL.path)")

        let warningFile = URL(fileURLWithPath: "venue-warnings.txt")
        if warnings.isEmpty {
            try? FileManager.default.removeItem(at: warningFile)
        } else {
            try (warnings.joined(separator: "\n") + "\n").write(to: warningFile, atomically: true, encoding: .utf8)
            print("WARNINGS:\n" + warnings.joined(separator: "\n"))
        }
    }

    /// Per-venue screening counts in the feed currently on disk.
    static func previousVenueCounts() -> [String: Int] {
        struct Previous: Decodable { let screenings: [FeedScreening] }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: "docs/feed.json")),
              let previous = try? JSONDecoder().decode(Previous.self, from: data) else { return [:] }
        var counts: [String: Int] = [:]
        for s in previous.screenings { counts[s.venueID, default: 0] += 1 }
        return counts
    }

    /// Upcoming screenings of one venue in the feed currently on disk.
    static func previousUpcomingScreenings(venueID: String) -> [FeedScreening] {
        struct Previous: Decodable { let screenings: [FeedScreening] }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: "docs/feed.json")),
              let previous = try? JSONDecoder().decode(Previous.self, from: data) else { return [] }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return previous.screenings.filter {
            $0.venueID == venueID && (iso.date(from: $0.start) ?? .distantPast) > Date()
        }
    }
}
