//! Karaoke: leisere Gesangsstimme durch Absenken der Stereomitte.
//!
//! Gesang liegt bei den meisten Produktionen in der Mitte (links = rechts),
//! Instrumente sind breiter verteilt. Der Reduzierer zerlegt jedes Bildpaar in
//! Mitte und Seite und senkt die Mitte oberhalb von etwa 180 Hz ab. Bass und
//! Bassdrum liegen ebenfalls mittig; sie bleiben über einen Tiefpass auf der
//! Mitte erhalten. Das ist kein Stimmen-Trennungsmodell: Mittige Instrumente
//! werden mit leiser, und Hall der Stimme bleibt hörbar. Dafür kostet es fast
//! nichts und funktioniert mit jeder Quelle.
//!
//! Die Stärke gleitet über rund 80 ms, damit Ein- und Ausschalten nicht klickt.
//! Bei Stärke 0 wird nichts verändert (bitgenau durchgereicht).

/// Mitte bleibt unterhalb dieser Grenze unangetastet.
const KEEP_LOW_HZ: f32 = 180.0;
/// Zeitkonstante für das Gleiten der Stärke.
const RAMP_SECONDS: f32 = 0.08;

pub struct VocalReducer {
    target: f32,
    current: f32,
    ramp_step: f32,
    lp_coeff: f32,
    lp_state: f32,
}

impl VocalReducer {
    pub fn new(sample_rate: u32) -> Self {
        let rate = sample_rate.max(1) as f32;
        Self {
            target: 0.0,
            current: 0.0,
            ramp_step: 1.0 / (RAMP_SECONDS * rate),
            lp_coeff: 1.0 - (-2.0 * std::f32::consts::PI * KEEP_LOW_HZ / rate).exp(),
            lp_state: 0.0,
        }
    }

    pub fn set_sample_rate(&mut self, sample_rate: u32) {
        let target = self.target;
        let current = self.current;
        *self = Self::new(sample_rate);
        self.target = target;
        self.current = current;
    }

    /// 0 = aus, 1 = Mitte oberhalb von 180 Hz ganz entfernt.
    pub fn set_amount(&mut self, amount: f32) {
        self.target = if amount.is_finite() { amount.clamp(0.0, 1.0) } else { 0.0 };
    }

    pub fn amount(&self) -> f32 {
        self.target
    }

    pub fn is_active(&self) -> bool {
        self.target > 0.0 || self.current > 0.0
    }

    /// Bearbeitet verschachteltes Stereo (L, R, L, R, …) an Ort und Stelle.
    pub fn process(&mut self, interleaved: &mut [f32]) {
        if !self.is_active() {
            // Tiefpass mitlaufen lassen wäre unnötig; beim Einschalten startet
            // er bei 0 und schwingt in wenigen Millisekunden ein, während die
            // Stärke ohnehin erst hochgleitet.
            self.lp_state = 0.0;
            return;
        }
        for frame in interleaved.chunks_exact_mut(2) {
            if self.current < self.target {
                self.current = (self.current + self.ramp_step).min(self.target);
            } else if self.current > self.target {
                self.current = (self.current - self.ramp_step).max(self.target);
            }
            let (l, r) = (frame[0], frame[1]);
            if !l.is_finite() || !r.is_finite() {
                // Ein kaputtes Bild darf den Tiefpass nicht dauerhaft vergiften:
                // sonst bliebe ab hier jede Ausgabe NaN, also stumm.
                frame[0] = 0.0;
                frame[1] = 0.0;
                continue;
            }
            let mid = 0.5 * (l + r);
            let side = 0.5 * (l - r);
            self.lp_state += self.lp_coeff * (mid - self.lp_state);
            let low = self.lp_state;
            let kept_mid = low + (mid - low) * (1.0 - self.current);
            frame[0] = kept_mid + side;
            frame[1] = kept_mid - side;
        }
        if self.current == 0.0 && self.target == 0.0 {
            self.lp_state = 0.0;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const RATE: u32 = 48_000;

    fn sine(freq: f32, frames: usize, left: f32, right: f32) -> Vec<f32> {
        (0..frames)
            .flat_map(|i| {
                let v = (2.0 * std::f32::consts::PI * freq * i as f32 / RATE as f32).sin();
                [v * left, v * right]
            })
            .collect()
    }

    fn rms(samples: &[f32]) -> f32 {
        (samples.iter().map(|s| s * s).sum::<f32>() / samples.len() as f32).sqrt()
    }

    #[test]
    fn off_is_bit_exact() {
        let mut reducer = VocalReducer::new(RATE);
        let input = sine(1_000.0, 4_800, 0.8, 0.3);
        let mut output = input.clone();
        reducer.process(&mut output);
        assert_eq!(input, output);
    }

    #[test]
    fn centered_voice_band_is_strongly_reduced() {
        let mut reducer = VocalReducer::new(RATE);
        reducer.set_amount(1.0);
        // Einschwingen lassen, dann messen.
        let mut warm = sine(1_000.0, RATE as usize / 2, 0.7, 0.7);
        reducer.process(&mut warm);
        let mut tone = sine(1_000.0, 4_800, 0.7, 0.7);
        let before = rms(&tone);
        reducer.process(&mut tone);
        assert!(rms(&tone) < before * 0.25, "mittige Stimme kaum leiser: {}", rms(&tone) / before);
    }

    #[test]
    fn side_content_and_bass_survive() {
        let mut reducer = VocalReducer::new(RATE);
        reducer.set_amount(1.0);
        // Nur links: Seite und Mitte gleich groß, die Seite bleibt erhalten.
        let mut warm = sine(1_000.0, RATE as usize / 2, 0.7, 0.0);
        reducer.process(&mut warm);
        let mut wide = sine(1_000.0, 4_800, 0.7, 0.0);
        let before = rms(&wide);
        reducer.process(&mut wide);
        assert!(rms(&wide) > before * 0.45, "seitliches Instrument verschwindet");

        let mut reducer = VocalReducer::new(RATE);
        reducer.set_amount(1.0);
        let mut warm = sine(50.0, RATE as usize, 0.7, 0.7);
        reducer.process(&mut warm);
        let mut bass = sine(50.0, 9_600, 0.7, 0.7);
        let before = rms(&bass);
        reducer.process(&mut bass);
        assert!(rms(&bass) > before * 0.85, "Bass in der Mitte geht verloren");
    }

    #[test]
    fn amount_glides_without_a_jump() {
        let mut reducer = VocalReducer::new(RATE);
        let mut tone = sine(1_000.0, 480, 0.7, 0.7);
        reducer.set_amount(1.0);
        reducer.process(&mut tone);
        // Nach 10 ms ist die Stärke erst bei etwa einem Achtel.
        assert!(reducer.current > 0.0 && reducer.current < 0.2, "kein Gleiten: {}", reducer.current);
        let mut more = sine(1_000.0, RATE as usize / 5, 0.7, 0.7);
        reducer.process(&mut more);
        assert_eq!(reducer.current, 1.0);
        reducer.set_amount(0.0);
        let mut back = sine(1_000.0, RATE as usize / 5, 0.7, 0.7);
        reducer.process(&mut back);
        assert!(!reducer.is_active());
    }

    #[test]
    fn a_broken_sample_does_not_silence_everything_after_it() {
        let mut reducer = VocalReducer::new(RATE);
        reducer.set_amount(0.6);
        let mut broken = sine(1_000.0, 480, 0.7, 0.2);
        broken[100] = f32::NAN;
        broken[101] = f32::INFINITY;
        reducer.process(&mut broken);
        assert!(broken.iter().all(|s| s.is_finite()), "NaN im Ausgang");
        let mut after = sine(1_000.0, 4_800, 0.7, 0.2);
        reducer.process(&mut after);
        assert!(after.iter().all(|s| s.is_finite()));
        assert!(rms(&after) > 0.1, "nach einem kaputten Wert bleibt es stumm");
    }

    #[test]
    fn invalid_amount_turns_it_off() {
        let mut reducer = VocalReducer::new(RATE);
        reducer.set_amount(f32::NAN);
        assert_eq!(reducer.amount(), 0.0);
        reducer.set_amount(3.0);
        assert_eq!(reducer.amount(), 1.0);
    }
}
