import Foundation

/// Eine A-B-Schleife im laufenden Song.
struct ABLoop: Equatable {
    let trackID: String
    let start: Double
    var end: Double?
}

extension PlaybackController {
    /// Ein Knopf, drei Schritte: Start setzen, Ende setzen (die Schleife läuft
    /// sofort ab A), Schleife aufheben. Ein Ende unter einer Sekunde nach dem
    /// Start wird ignoriert.
    func advanceABLoop() {
        guard let id = current?.id else { abLoop = nil; return }
        guard let loop = abLoop, loop.trackID == id else {
            abLoop = ABLoop(trackID: id, start: position, end: nil)
            return
        }
        if loop.end == nil {
            guard position > loop.start + 1 else { return }
            abLoop?.end = position
            seek(to: loop.start)
        } else {
            abLoop = nil
        }
    }

    /// Läuft mit dem Positionstakt (4 Hz): springt am Ende zurück zum Start
    /// und vergisst die Schleife, wenn ein anderer Song läuft.
    func enforceABLoop() {
        guard let loop = abLoop else { return }
        guard loop.trackID == current?.id else { abLoop = nil; return }
        if let end = loop.end, position >= end {
            seek(to: loop.start)
        }
    }
}
