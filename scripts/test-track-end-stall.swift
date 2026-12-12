import Foundation

@main struct VerifyTrackEndStall {
    static func main() {
        // Nachbau der Diagnose vom 05.12.: Dauer 152,701 s, Position bleibt
        // bei 152,689 s stehen, Wiedergabe meldet weiter „spielt“.
        var d = TrackEndStallDetector()
        let duration = 152.701
        func tick(_ position: Double, _ now: Double, generation: UInt64 = 1,
                  eligible: Bool = true) -> Bool {
            d.observe(generation: generation, position: position, duration: duration,
                      eligible: eligible, now: now)
        }
        precondition(!tick(150.0, 0), "Erste Messung ist nur Ausgangslage")
        precondition(!tick(151.0, 1), "Laufender Song löst nichts aus")
        precondition(!tick(152.689, 2), "Fortschritt bis kurz vor Ende ist normal")
        precondition(!tick(152.689, 2.25), "Stillstand beginnt")
        precondition(!tick(152.689, 4.5), "Noch keine 2,5 s Stillstand")
        precondition(tick(152.689, 4.75), "Hängendes Songende muss erkannt werden")
        precondition(!tick(152.689, 9), "Pro Song nur einmal auslösen")

        // Wiederholen: derselbe Song beginnt von vorn und hängt erneut.
        precondition(!tick(0, 9.25), "Neubeginn ist kein Songende")
        precondition(!tick(152.689, 10), "Wieder am Ende")
        precondition(!tick(152.689, 10.25))
        precondition(tick(152.689, 12.75), "Zweites Hängen beim Wiederholen wird erkannt")

        // Neuer Song: neuer Zustand.
        precondition(!tick(0, 13, generation: 2), "Songwechsel setzt zurück")
        // Stillstand mitten im Song ist kein Songende.
        precondition(!tick(60, 14, generation: 2))
        precondition(!tick(60, 23, generation: 2), "Stillstand mitten im Song löst nicht aus")

        // Pause oder Puffern kurz vor Ende löst nicht aus.
        var p = TrackEndStallDetector()
        _ = p.observe(generation: 3, position: 152.6, duration: duration, eligible: false, now: 0)
        for second in stride(from: 0.25, through: 10, by: 0.25) {
            precondition(!p.observe(generation: 3, position: 152.6, duration: duration,
                                    eligible: false, now: second), "Pause zählt nicht")
        }

        // Unterbrochener Stillstand beginnt neu.
        var r = TrackEndStallDetector()
        _ = r.observe(generation: 4, position: 152.0, duration: duration, eligible: true, now: 0)
        precondition(!r.observe(generation: 4, position: 152.0, duration: duration, eligible: true, now: 1))
        precondition(!r.observe(generation: 4, position: 152.0, duration: duration, eligible: false, now: 2))
        precondition(!r.observe(generation: 4, position: 152.0, duration: duration, eligible: true, now: 3))
        precondition(!r.observe(generation: 4, position: 152.0, duration: duration, eligible: true, now: 5),
                     "Nach Pause muss der Stillstand neu gezählt werden")
        precondition(r.observe(generation: 4, position: 152.0, duration: duration, eligible: true, now: 5.5))

        // Unbekannte Dauer: nie auslösen.
        var u = TrackEndStallDetector()
        for second in 0..<10 {
            precondition(!u.observe(generation: 5, position: 0, duration: 0, eligible: true, now: Double(second)))
        }
        print("BESTANDEN: hängendes Songende erkannt, einmal pro Song, nicht bei Pause, Puffern, Songmitte oder fehlender Dauer")
    }
}
