# RED Bit – Entwicklungsphasen vom 15.12.2026

App-Name RED Bit behalten. Funktionsnamen natürlich, ohne zusätzliche Branding-Präfixe. Startseitenlayout und native Navigation erhalten. Bestehende Implementierungen erweitern statt doppelt aufbauen. Keine neue kostenpflichtige API, keine Umgehung von Berechtigungen oder Lizenzgrenzen. Jede Phase separat prüfen; kein automatischer Merge.

## Stabilisierung vor neuen Funktionen

- PR #65: 40ffacc korrigiert Swift-Typprüfung. GitHub macOS-Compiler meldet BUILD SUCCEEDED; Artefakt-Upload scheitert wegen Quota (Run 49628638902).
- Mac-Regression 2ca2f995-eac9-4567-846d-df63a6d4410f bestanden (1 XCTest, vier Prüfgruppen; kontrollierte Adapter, keine vollständige App).
- Telegram-Buildnachweis: Nachricht 27 bestätigt. Vorhandene App-Aufnahmen sind kein Nachweis eines neuen Builds.
- iPhone-CI und echte Geräteabnahme bleiben offen.

## Zehn Bereiche

| Phase | Bereich | Bestehender Einstieg / geplanter nächster Schritt | Abnahme |
| --- | --- | --- | --- |
| 1 | Empfehlungen | HomeDiscoveryPolicy, HomeDiscoveryModel: Tageszeit-Affinität und berechnete Basiswerte umgesetzt, kein neues Layout | Mac-Regression 6c6fc5bd-fcb3-4818-916d-0f07d8b9e11f bestanden; Native Build, echte Konten offen |
| 2 | Nahtlose Wiedergabe | PlaybackController, SourceResolution, InnertubeStreamResolver: vorhandene Recovery-Pfade untersuchen, keine parallelen Engine-Umbauten | 403-Recovery, Netzwechsel, Hintergrund, echtes hörbares Audio |
| 3 | Intelligente Suche | InnertubeSearch, SourceSearch, SearchView: vorhandene Vorschläge und Top-Resultate erhalten; Tippfehler und lokale Suche prüfen | Suchqualität, Abbruch, Konto, Musik/Alles, kein zusätzlicher Suchverlauf |
| 4 | Automix | AutomixQueueRanker und native-core: vorhandene Übergangsmodelle und Ranking prüfen | Rhythmus, Pegel, Übergang, Skip, CPU, hörbare Abnahme |
| 5 | Songtexte | LyricsAudioAligner, LyricsTranslator, LyricsPane: bestehende Ausrichtung, Quellen, Übersetzung und Karaoke prüfen | Synchronität, Offset, fehlende Texte, zulässige Inhalte |
| 6 | Klangqualität | EqualizerView und native-core: vorhandene DSP-Funktionen, Pegel und Clipping testen | Messsignale, Presets, Hörtest, keine Pegelsprünge |
| 7 | Offline-Modus | DownloadStore, DownloadsView, FileDownloadTransport: Wiederaufnahme, Speichergrenzen, lokale Suche | Offline-Kaltstart, Teiltransfer, rechtmässige Dateien |
| 8 | Apple-Integration | NowPlayingActivityController, Widget-Target, HandoffActivity: Sperrbildschirm, Dynamic Island, Widgets; CarPlay/Watch nur mit Zielgerät und Berechtigungen | Simulator und echtes Gerät, Signing separat |
| 9 | Hörstatistiken | ListeningStore, ListeningInsights, ReplayView: vorhandene Zeiträume und Datenschutzregeln erhalten | Zeitgrenzen, Privatmodus, Export, keine Doppelzählung |
| 10 | Synchronisation | PlaylistSyncPolicy, PartySync, HandoffActivity: vorhandene Sync-Protokolle inventarisieren, keine neue Cloud ohne Freigabe | Konflikte, Offline, Wiederaufnahme, Kontotrennung, Datenmigration |

Phasen 2–10 sind Arbeits- und Abnahmeziele, noch nicht als neu umgesetzt bestätigt. Erst nach erfolgreicher Prüfung der vorherigen Phase den nächsten Produktivpatch vornehmen. Nachweis je Phase: Revision, Befehl, Ergebnis, Plattform, echter Simulator-Screenshot soweit verfügbar; Telegram ausschliesslich über den lokal gekoppelten Bot.
