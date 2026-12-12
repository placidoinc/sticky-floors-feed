// Same approach as Sources/GenerateFeed/Net.swift: shell out to curl because
// Foundation's URLSession is unreliable on Linux CI. Adds a descriptive
// User-Agent so venue sites can identify the nightly job.

import Foundation

enum NetError: Error {
    case curlFailed(Int32)
    case badStatus(Int)
}

enum Net {
    static func string(from url: URL) async throws -> String {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["curl", "-sL", "--max-time", "60",
                             "-A", "Mozilla/5.0 (compatible; StickyFloorsFeed/1.0)",
                             "-o", tempURL.path, "-w", "%{http_code}", url.absoluteString]
        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw NetError.curlFailed(process.terminationStatus) }

        let statusData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let status = Int(String(decoding: statusData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        guard 200..<300 ~= status else { throw NetError.badStatus(status) }
        return String(decoding: try Data(contentsOf: tempURL), as: UTF8.self)
    }
}
