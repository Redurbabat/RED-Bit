import Foundation

/// Einmalige Reparatur vertauschter Cover.
///
/// Bis zu dieser Version holte der automatische Liedwechsel (Automix, Gapless)
/// das Cover, bevor der Dateipfad auf das neue Lied umgestellt war. Dabei wurde
/// das Cover neben der Datei des vorigen Lieds gelesen und unter der Bildadresse
/// des neuen Lieds gespeichert, im Bildzwischenspeicher und neben der
/// zwischengespeicherten Audiodatei. Seitdem zeigte die App für einzelne Lieder
/// überall das Cover eines anderen.
///
/// Welche Einträge betroffen sind, lässt sich nachträglich nicht erkennen. Darum
/// werden einmal alle zwischengespeicherten Cover verworfen: der Bildspeicher und
/// die Cover neben den Stream-Dateien. Beides sind Zwischenspeicher, die Cover
/// laden beim nächsten Anzeigen neu. Downloads und eigene Dateien bleiben unberührt.
enum ArtworkHandoffRepair {
    static let doneKey = "redbit.artwork.handoff_repair_v1"

    static func runIfNeeded(defaults: UserDefaults = .standard) async {
        guard !defaults.bool(forKey: doneKey) else { return }
        ArtworkCache.shared.clear()
        await StreamFileCache.shared.removeArtworkSidecars()
        defaults.set(true, forKey: doneKey)
    }
}
