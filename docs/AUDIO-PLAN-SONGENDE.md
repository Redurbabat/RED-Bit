# Audio-Plan: Song bleibt kurz vor dem Ende stehen

Stand: 06.12.2026 · Bereich: `native-core/src/decode` · Status: umgesetzt, am Gerät **NICHT GETESTET**

## Befund

Diagnosebericht vom 05.12. (Build f3b88ce, iOS 26.6.1):

- Die Position blieb bei 152,689 s von 152,701 s stehen.
- 19 Messungen lang meldete die App „spielt“, ohne Fortschritt, ohne Puffern und ohne Fehler.
- Ein Songwechsel wurde nie beobachtet.

## Ursache

Die Engine meldet das natürliche Ende erst, wenn der Decoder eine leere Lesung liefert (`voice.finished`). Bei Songs, die noch heruntergeladen werden, liest der Decoder aus `GrowingFile`.

Steht der Leser am Ende der Datei, wartet `GrowingFile::read`, bis die Marke `.complete` erscheint. Das Warten dauert bis zu 120 s je Versuch. Nach einem Zeitfehler versucht Symphonia es erneut, bis zu 256 Mal.

Liegen schon alle Bytes laut `clen` (`.len`) auf der Platte, aber `.complete` fehlt noch oder wird nie geschrieben, wartet der Decoder praktisch endlos. Die Musik steht dann kurz vor Schluss.

`HttpMediaSource` hatte dieselbe Lücke: Am bekannten Dateiende wartete sie auf das Ende der Abrufschleife.

## Änderung

1. **`GrowingFile::read`:** Hat die Leseposition die gemeldete Länge `clen` erreicht, gilt das als Dateiende, auch ohne `.complete`.
2. **`HttpMediaSource::read`:** Hat die Leseposition `total_len` erreicht, gilt das als Dateiende, ohne auf die Abrufschleife zu warten.
3. **Sicherheitsnetz in Swift** (Commit a903b8a, bleibt bestehen): `TrackEndStallDetector` startet den nächsten Song, wenn die Position 2,5 s in den letzten 1,5 s stillsteht.

Nicht geändert wurden Mixer, Überblendung, Automix, Pufferung, Seek-Verhalten und die Wartelogik mitten im Song.

## Risiken

- **`clen` zu klein:** Wäre `clen` kleiner als die echte Datei, würde der Song zu früh enden. `clen` ist die exakte Inhaltslänge von googlevideo. Der Test `declared_length_does_not_end_a_file_that_is_still_short` sichert ab, dass eine noch zu kurze Datei weiter wartet.
- **Fehlgeschlagener Download:** `.failed` wird vor dieser Prüfung ausgewertet und bleibt ein Transportfehler.

## Nachweise

- `cargo test --lib decode`: 38 bestanden.
- Neue Tests `all_declared_bytes_on_disk_end_without_complete_marker` und `declared_length_does_not_end_a_file_that_is_still_short`. Beide sind vor der Änderung fehlgeschlagen; der Leser wartete 120 s. Nach der Änderung sind beide bestanden.
- `scripts/test-track-end-stall.swift` in der CI.
- **Am Gerät NICHT GETESTET.** Prüfweg: mehrere Songs direkt nach dem Start (während des Downloads) bis zum Ende laufen lassen. Der nächste Song muss ohne Pause beginnen.
