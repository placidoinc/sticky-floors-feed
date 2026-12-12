// Output shapes for the NYC feed. These deliberately mirror the LA feed's
// shapes in Sources/GenerateFeed (same JSON keys), so the app can read
// docs/feed-nyc.json with the same decoder it uses for docs/feed.json.
// Duplicated rather than shared so nothing here can break the LA job.

import Foundation

struct FeedOrganizer: Encodable {
    let id: String
    let name: String
}

struct FeedVenue: Encodable {
    let id: String
    let name: String
    let city: String
    let neighborhood: String
    let address: String
    let bio: String
    let ticketingURL: String?
    let organizerID: String?
    let feedPlaceID: String   // NYC has no zeitgeists place; "scrape:<id>"
    let latitude: Double
    let longitude: Double
}

struct FeedWork: Encodable {
    let rawName: String
    let year: String?
    let runtimeMinutes: Int?
    let director: String?
}

struct FeedScreening: Encodable {
    let rawTitle: String
    let venueID: String
    let start: String // ISO8601, UTC
    var feedDirectorHint: String?
    var feedRuntimeHint: Int?
    var ticketURL: String?
    var rawDescription: String?
    var videoFormats: [String]
    var works: [FeedWork]
    /// Optional; omitted from JSON unless true.
    var soldOut: Bool?
}

struct Feed: Encodable {
    let generatedAt: String
    let venues: [FeedVenue]
    let organizers: [FeedOrganizer]
    let screenings: [FeedScreening]
}
