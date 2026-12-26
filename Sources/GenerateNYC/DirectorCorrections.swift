// Director names the app can't match on TMDB as the venue writes them.
//
// The app (1.3.1 and earlier) picks between same-titled films by comparing
// feedDirectorHint, as one whole name, with the FIRST director TMDB lists. A
// co-directed film ("Gary Trousdale, Kirk Wise") or a different spelling
// ("Charles Chaplin") never matches, and the film shows no poster or details.
//
// Only feedDirectorHint changes. works[].director keeps the venue's full
// credit, which is what the website shows.
//
// The same file is in GenerateFeed and GenerateNYC (the two jobs share no
// code on purpose); keep the copies identical.

import Foundation

enum DirectorCorrections {
    /// A listing whose title starts with `title` (whole words) and whose
    /// director contains `surname` gets `hint`: TMDB's first-listed director,
    /// spelled TMDB's way.
    private static let all: [(title: String, surname: String, hint: String)] = [
        ("alice in wonderland", "geronimi", "Clyde Geronimi"),        // 1951
        ("beauty and the beast", "trousdale", "Gary Trousdale"),      // 1991
        ("west side story", "robbins", "Jerome Robbins"),             // 1961
        ("the kid", "chaplin", "Charlie Chaplin"),                    // 1921
        ("minotaur", "zvyagintsev", "Andrei Zvyagintsev"),            // 2026
    ]

    static func apply(to screenings: inout [FeedScreening]) {
        var corrected = 0
        for i in screenings.indices {
            guard let director = screenings[i].feedDirectorHint?.lowercased() else { continue }
            let title = screenings[i].rawTitle.lowercased() + " "
            guard let fix = all.first(where: { title.hasPrefix($0.title + " ") && director.contains($0.surname) }),
                  screenings[i].feedDirectorHint != fix.hint else { continue }
            screenings[i].feedDirectorHint = fix.hint
            corrected += 1
        }
        print("Corrected the director hint on \(corrected) screening(s).")
    }
}
