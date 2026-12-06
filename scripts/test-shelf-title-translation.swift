import Foundation

@main struct VerifyShelfTitleTranslation {
    static func main() {
        let de = Locale(identifier: "de_DE")
        let en = Locale(identifier: "en_US")
        func t(_ text: String, _ locale: Locale = de) -> String {
            ShelfTitleTranslation.translate(text, locale: locale)
        }
        precondition(t("New releases") == "Neuerscheinungen")
        precondition(t("Albums & singles") == "Alben & Singles")
        precondition(t("  Quick picks ") == "Schnellauswahl")
        // Großgeschriebene Untertitel bleiben großgeschrieben.
        precondition(t("SIMILAR TO") == "ÄHNLICH WIE")
        // Titelanfang übersetzt, Künstlername bleibt unverändert.
        precondition(t("Similar to Ciwan Haco") == "Ähnlich wie Ciwan Haco")
        // Unbekannte Titel und Eigennamen bleiben stehen.
        precondition(t("Ciwan Haco") == "Ciwan Haco")
        precondition(t("Kurdish Classics") == "Kurdish Classics")
        // Englische App-Sprache: nichts übersetzen.
        precondition(t("New releases", en) == "New releases")
        print("BESTANDEN: Regaltitel deutsch, Großschreibung, Titelanfänge, Eigennamen und englische Sprache")
    }
}
