# Shazam-Synchronisierung (iPhone)

Basis: main 75fbd3d. Opt-in unter Einstellungen > Konto & Integrationen > Shazam.
Shazam selbst synchronisiert neue Erkennungen in Spotify (My Shazam Tracks).
Der Nutzer kopiert den Playlist-Link. RED Bit nutzt den vorhandenen Spotify-Import
und sucht neue Titel ueber die bestehende Musiksuche. Keine direkte Shazam-History-API.
Die Playlist Shazam bleibt lokal, auch nach Trennung. Nur neue Titel werden ergaenzt;
nicht sicher zugeordnete Titel bleiben sichtbar. Pro Abgleich maximal 100 neue Titel.
Wird ein Titel lokal entfernt, kann ihn der naechste Abgleich erneut hinzufuegen.
Bei privater Playlist muss der vorhandene Spotify-Zugriff die Playlist lesen koennen.
Keine Aufforderung, die private Playlist oeffentlich zu machen.
Keine garantierte Hintergrundzustellung; Abgleich bei Start, Rueckkehr und manuell.

## Nachweise
- Swift-Linux: Identitaetshelfer und Pruefskript bytegleich mit REDHome-Dateien (SHA256).
  Befehl: swiftc -parse-as-library AppleApp/Sources/PlaybackSession/ShazamSyncIdentity.swift scripts/shazam-sync-verify/main.swift -o /tmp/shazam-check && /tmp/shazam-check
  Ergebnis: 10/10 Identitaetspruefungen bestanden (Linkvalidierung und Duplikate).
- String-Katalog per .NET JSON-Parser lesbar; git diff --check bestanden.
- NICHT GETESTET: Xcode-App-Build, SwiftUI, echter Spotify-Zugriff, Live-Shazam,
  iPhone-Installation, Offline-Retry und vollstaendige Ende-zu-Ende-Synchronisierung.
- Abnahme: verbinden, Lied in Shazam erkennen, Spotify-Sync abwarten, RED Bit
  oeffnen, Bibliothek > Playlists > Shazam pruefen, mehrfach abgleichen,
  Netzwerkfehler und Wiederverbindung pruefen; keine doppelten Songs.
