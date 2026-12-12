import Foundation

@main
struct GenerateNYC {
    static func main() async throws {
        var screenings: [FeedScreening] = []
        for scraper in Scrapers.all {
            do {
                let found = try await scraper.fetch()
                print("\(scraper.venueID): \(found.count) screenings")
                screenings += found
            } catch {
                // One venue being down must not wipe the others.
                print("\(scraper.venueID): FAILED — \(error)")
            }
        }

        // De-duplicate (a page can list the same showing in two places).
        var seen = Set<String>()
        screenings = screenings.filter { seen.insert("\($0.venueID)|\($0.start)|\($0.rawTitle)").inserted }
        screenings.sort { ($0.start, $0.venueID) < ($1.start, $1.venueID) }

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
    }
}
