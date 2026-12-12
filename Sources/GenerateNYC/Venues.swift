// The tracked NYC venue list. Source of truth for which venues appear in the
// NYC feed. Each venue has its own scraper (see Scrapers.swift); there is no
// generic "scrape any theater" layer, same convention as the LA side.

enum Venues {
    static let organizers: [FeedOrganizer] = []

    static let all: [FeedVenue] = [
        FeedVenue(id: "roxy", name: "Roxy Cinema", city: "New York", neighborhood: "Tribeca",
                  address: "2 Avenue of the Americas, New York",
                  bio: "A single-screen, 118-seat cinema in the cellar of The Roxy Hotel in Tribeca, programming independent films, rare classics, foreign films and cult favorites.",
                  ticketingURL: "https://www.roxycinemanewyork.com", organizerID: nil,
                  feedPlaceID: "scrape:roxy", latitude: 40.7208, longitude: -74.0050),
        FeedVenue(id: "ifc", name: "IFC Center", city: "New York", neighborhood: "Greenwich Village",
                  address: "323 Sixth Ave, New York",
                  bio: "A Greenwich Village arthouse on Sixth Avenue showing new independent and foreign releases alongside classics and midnight movies.",
                  ticketingURL: "https://www.ifccenter.com", organizerID: nil,
                  feedPlaceID: "scrape:ifc", latitude: 40.7331, longitude: -74.0004),
        FeedVenue(id: "quad", name: "Quad Cinema", city: "New York", neighborhood: "Greenwich Village",
                  address: "34 W 13th St, New York",
                  bio: "A four-screen cinema on West 13th Street in Greenwich Village, showing new films, retrospectives and repertory.",
                  ticketingURL: "https://quadcinema.com", organizerID: nil,
                  feedPlaceID: "scrape:quad", latitude: 40.7352, longitude: -73.9955),
        FeedVenue(id: "metrograph", name: "Metrograph", city: "New York", neighborhood: "Lower East Side",
                  address: "7 Ludlow St, New York",
                  bio: "A two-screen cinema on Ludlow Street on the Lower East Side, showing new releases and repertory, much of it on 35mm.",
                  ticketingURL: "https://metrograph.com", organizerID: nil,
                  feedPlaceID: "scrape:metrograph", latitude: 40.7142, longitude: -73.9900),
        FeedVenue(id: "filmforum", name: "Film Forum", city: "New York", neighborhood: "West Village",
                  address: "209 W Houston St, New York",
                  bio: "A nonprofit cinema on West Houston Street, showing new independent films and repertory programs since 1970.",
                  ticketingURL: "https://filmforum.org", organizerID: nil,
                  feedPlaceID: "scrape:filmforum", latitude: 40.7287, longitude: -74.0047),
        FeedVenue(id: "nitehawk", name: "Nitehawk Cinema Williamsburg", city: "New York", neighborhood: "Williamsburg",
                  address: "136 Metropolitan Ave, Brooklyn",
                  bio: "A Williamsburg dinner-and-a-movie theater with in-seat food and drink service, showing new releases, repertory and special series.",
                  ticketingURL: "https://nitehawkcinema.com/williamsburg/", organizerID: nil,
                  feedPlaceID: "scrape:nitehawk", latitude: 40.7164, longitude: -73.9609),
        FeedVenue(id: "anthology", name: "Anthology Film Archives", city: "New York", neighborhood: "East Village",
                  address: "32 Second Ave, New York",
                  bio: "An East Village film archive and cinema on Second Avenue, dedicated to preserving and showing avant-garde, experimental and independent film.",
                  ticketingURL: "https://www.anthologyfilmarchives.org/film_screenings", organizerID: nil,
                  feedPlaceID: "scrape:anthology", latitude: 40.7243, longitude: -73.9916),
        FeedVenue(id: "maysles", name: "Maysles Documentary Center", city: "New York", neighborhood: "Harlem",
                  address: "343 Malcolm X Blvd, New York",
                  bio: "A documentary cinema and center in Harlem on Malcolm X Boulevard, showing documentary films, retrospectives and community programs.",
                  ticketingURL: "https://www.maysles.org/calendar", organizerID: nil,
                  feedPlaceID: "scrape:maysles", latitude: 40.8094, longitude: -73.9448),
    ]
}
