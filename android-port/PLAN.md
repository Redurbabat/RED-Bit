# RED BIT Android

## Ziel
Native Android-App auf Basis des originalen BitChord mit eigenem Branding und RED-Morph-Oberfläche. AppleApp bleibt unverändert.

## Integration
- Originalquelle und exakten Upstream-Commit samt Lizenz und Notices vor Import verifizieren.
- Android-Build zunächst isoliert unter android-port halten; keine Änderungen an root Gradle, shared oder AppleApp ohne Konfliktprüfung.
- PR #59 verändert 811 Dateien, darunter shared, Gradle und UpdateChecker; gemeinsame Schnittstellen erst nach dessen Integration abstimmen. PR #61 betrifft Audio, #62 MCP, #63 Home Server, #64 Feature-Wellen. Keine fremden Branches verändern.
- Android-Engine und Medienservice aus Upstream erhalten; RED Morph mit Compose, Nested Scroll, animierter Dock-/Mini-Player-Zusammenführung, Shared-Element-Zoom, Blur-Fallback und Reduce-Motion nachbilden. Keine Apple-API-Kompatibilität behaupten.

## Updates
- Eigene stabile applicationId und eigener dauerhaft geschützter Release-Signaturschlüssel; niemals Schlüssel committen.
- Öffentlicher HTTPS-Release-Kanal unabhängig vom privaten Quellrepo; GPL-konformen korrespondierenden Quellcode bereitstellen.
- Beim Start und bei Rückkehr in die App Versionscode prüfen; Stable/Beta trennen, Release Notes anzeigen, Download auf Nutzeraktion, Größe und SHA-256 sowie Paket-ID und Signatur prüfen. Android-Systeminstaller zur Bestätigung öffnen. Keine Downgrades.
- CI baut signierte APKs erst nach Tests und Freigabe; Release-Manifest erst nach erfolgreichem Upload veröffentlichen.

## Abnahme
1. Upstream-Build reproduzieren und Lizenz prüfen.
2. RED-BIT-Branding und Compose-Dock mit Scroll-/Zoom-Tests.
3. Wiedergabe, Hintergrund, Offline, Audio-Fokus auf realem Gerät.
4. Zwei signierte Versionen installieren und Update mit erhaltenen Nutzerdaten testen; manipulierte APK und Downgrade ablehnen.
5. Apple-Regression und Konfliktprüfung vor Integration.

## Stand 11.12.2026
- Upstream-Quellcode unter `android-port/upstream` importiert; eigene Paket-ID `com.babat.redbit`, Dev-ID `com.babat.redbit.dev` und Test-APK-Workflow vorhanden.
- Update-Checker prüft HTTPS, SHA-256, Größe, Paket-ID, steigenden Versionscode und identische aktuelle Signaturzertifikate. Schlüsselrotation ist damit bewusst noch nicht unterstützt.
- Öffentlicher Release-Endpunkt bleibt deaktiviert, bis ein eigener GPL-konformer Kanal eingerichtet ist.
- Kompilierung, CI-Ergebnis, Geräteprüfung und vollständige Importabdeckung noch nicht verifiziert.

