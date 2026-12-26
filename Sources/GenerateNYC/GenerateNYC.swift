import Foundation

@main
struct GenerateNYC {
    static func main() async throws {
        var screenings: [FeedScreening] = []
        var counts: [String: Int] = [:]
        var warnings: [String] = []
        let previous = previousCounts()
        for scraper in Scrapers.all {
            do {
                let found = try await scraper.fetch()
                print("\(scraper.venueID): \(found.count) screenings")
                counts[scraper.venueID] = found.count
                screenings += found
            } catch {
                // One venue being down must not wipe the others.
                print("\(scraper.venueID): FAILED — \(error)")
                counts[scraper.venueID] = 0
                warnings.append("\(scraper.venueID): scraper failed (\(error))")
            }
        }

        // A site redesign usually shows up as a venue quietly dropping to
        // (almost) nothing. Flag it so the job ends red and GitHub emails.
        for (venue, before) in previous.sorted(by: { $0.key < $1.key }) where before >= 10 {
            let now = counts[venue] ?? 0
            if now * 5 < before * 2 {
                warnings.append("\(venue): \(now) screenings now vs \(before) last run")
            }
        }

        // De-duplicate (a page can list the same showing in two places).
        var seen = Set<String>()
        screenings = screenings.filter { seen.insert("\($0.venueID)|\($0.start)|\($0.rawTitle)").inserted }
        screenings.sort { ($0.start, $0.venueID) < ($1.start, $1.venueID) }

        DirectorCorrections.apply(to: &screenings)

        // Never publish an empty feed over a good one.
        guard !screenings.isEmpty else {
            print("No screenings from any venue — refusing to write feed-nyc.json")
            exit(1)
        }

        let feed = Feed(generatedAt: NYTime.iso.string(from: Date()),
                        venues: Venues.all, organizers: Venues.organizers, screenings: screenings)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(feed)
        let out = URL(fileURLWithPath: "docs/feed-nyc.json")
        try data.write(to: out)
        print("Wrote \(screenings.count) screenings, \(data.count) bytes to \(out.path)")

        // The feed is already written (healthy venues still publish); this
        // file makes a later workflow step fail so someone looks.
        let warningFile = URL(fileURLWithPath: "venue-warnings.txt")
        if warnings.isEmpty {
            try? FileManager.default.removeItem(at: warningFile)
        } else {
            try warnings.joined(separator: "\n").appending("\n").write(to: warningFile, atomically: true, encoding: .utf8)
            print("WARNINGS:\n" + warnings.joined(separator: "\n"))
        }
    }

    /// Per-venue screening counts from the feed currently on disk.
    static func previousCounts() -> [String: Int] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: "docs/feed-nyc.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["screenings"] as? [[String: Any]] else { return [:] }
        var out: [String: Int] = [:]
        for s in list { if let v = s["venueID"] as? String { out[v, default: 0] += 1 } }
        return out
    }
}
