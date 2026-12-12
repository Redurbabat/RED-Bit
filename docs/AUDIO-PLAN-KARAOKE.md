# Audio-Plan: Karaoke (Gesang leiser)

## Ziel

Im Player-Menü stellt man „Karaoke“ auf eine von drei Stufen:

| Stufe | Wert |
|---|---|
| Aus | 0 |
| Gesang leiser | 0,6 |
| Fast ohne Gesang | 1,0 |

Die Musik läuft dabei ohne Unterbrechung weiter.

## Verfahren

`native-core/src/karaoke.rs` (`VocalReducer`) zerlegt jedes Stereobild in Mitte und Seite.

- Die Mitte oberhalb von etwa 180 Hz wird um die gewählte Stärke abgesenkt.
- Bass und Bassdrum bleiben über einen einpoligen Tiefpass erhalten.
- Die Stärke gleitet über 80 ms. Dadurch klickt das Umschalten nicht.
- Bei Stärke 0 wird bitgenau durchgereicht. Die Tests `off_is_bit_exact` und `amount_glides_without_a_jump` decken das ab.

## Einbau

- **Mixer:** `render.rs` ruft `vocal_reducer.process` vor dem Equalizer auf, auf dem fertigen Mix, nicht je Stimme. Übergänge und Smart Mix bleiben deshalb unberührt.
- **Steuerung:** Der Befehl `Command::SetVocalReduction` läuft über die bestehende Befehlswarteschlange, also ohne Sperren im Audio-Thread.
- **Abtastrate:** Wechselt die Ausgaberate, rechnet `set_sample_rate` den Tiefpass neu.
- **Swift:** `setKaraokeLevel` speichert den Wert unter `karaoke_level`. Beim Start der Engine wird der Wert wieder gesetzt.

## Grenzen (ehrlich)

- **Kein Stimmen-Trennungsmodell:** Mittige Instrumente werden mit leiser, und Hall oder Doppelungen der Stimme bleiben hörbar.
- **Mono-Aufnahmen:** Fast alles wird leise, außer dem Bass.
- **Bitgenau-Modus:** Hier läuft Karaoke nicht, weil der Mixer umgangen wird. Mit Dolby-Renderer gilt dasselbe.

## Risiken

- **Rechenlast:** Pro Bildpaar etwa zehn Gleitkommaoperationen. Das ist vernachlässigbar.
- **Lautheit:** Durch das Absenken wird es leiser. Die Lautstärkeangleichung gleicht das nicht aus, das ist Absicht.

## Nachweis

- **Rust-Tests:**
  - `cargo test --lib karaoke`: 5 von 5 bestanden.
  - `cargo test --lib`: 341 bestanden, 1 fehlgeschlagen. Der Fehler ist `aac_region_cuts_advance_without_reseeking_preroll` mit einer Zeitabweichung. Er tritt genauso ohne diese Änderung auf, hat also eine andere Ursache.
- **Hörtest am Gerät:** NICHT GETESTET.
