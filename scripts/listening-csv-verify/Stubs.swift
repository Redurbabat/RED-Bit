import Foundation

// Minimale Nachbildung der App-Typen, die ListeningCSVExport.swift braucht.
// Felder wie PlayEvent in AppleApp/Sources/PlaybackSession/PlayHistoryLog.swift.
struct PlayEvent {
    let trackId: String
    var title: String
    var artist: String
    var album: String?
    var art: String?
    let start: Double
    var end: Double
    var ms: Double
    var duration: Double

    var startDate: Date { Date(timeIntervalSince1970: start / 1000) }
    var completed: Bool { duration > 0 ? ms >= duration * 1000 * 0.85 : ms >= 120_000 }
    var skipped: Bool { !completed && ms < 30_000 }
}

final class PlayHistoryLog: @unchecked Sendable {
    static let shared = PlayHistoryLog()
    func allEvents() -> [PlayEvent] { [] }
}
