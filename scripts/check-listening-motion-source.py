#!/usr/bin/env python3
"""Statische Invarianten für Hörstatistik, Widgets und neue Bewegungseffekte.

Ersetzt weder Swift-Typecheck noch Gerätetest. Prüft, dass Rücksicht auf
Reduce Motion, Energiesparmodus und Transparenz verdrahtet bleibt, dass
Erweiterungs- und Plattformgrenzen stimmen und jeder neue Text einen
deutschen Katalogeintrag hat. Ohne Xcode ausführbar:
    python3 scripts/check-listening-motion-source.py
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
failures: list[str] = []


def source(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def need(condition: bool, message: str) -> None:
    if not condition:
        failures.append(message)


mesh = source("AppleApp/Sources/UI/NowPlaying/MeshBackdrop.swift")
need("accessibilityReduceMotion" in mesh, "MeshBackdrop: Reduce Motion fehlt")
need("reduce_dynamic_blur" in mesh, "MeshBackdrop: Schalter für weniger Unschärfe fehlt")
need("PowerState.shared.lowPower" in mesh, "MeshBackdrop: Energiesparmodus fehlt")
need("ShaderLibrary.coverWash" in mesh, "MeshBackdrop: Shader nicht verwendet")
need("paused: !moving" in mesh, "MeshBackdrop: Zeitleiste muss außerhalb von Bewegung ruhen")
need(".blur(radius" not in mesh, "MeshBackdrop: bildschirmfüllende Unschärfe ist zurück")
wash = source("AppleApp/Sources/UI/NowPlaying/CoverWash.metal")
need("[[ stitchable ]] half4 coverWash(" in wash, "CoverWash.metal: Shader-Signatur fehlt")

tap = source("AppleApp/Sources/UI/LiquidMotion/DoubleTapLike.swift")
need("accessibilityReduceMotion" in tap, "DoubleTapLike: Reduce Motion fehlt")
need("accessibilityAction" in tap, "DoubleTapLike: VoiceOver-Aktion fehlt")
stage = source("AppleApp/Sources/UI/NowPlaying/NowPlayingView+Stage.swift")
need(".doubleTapLike(" in stage, "Player: Doppeltippen nicht verdrahtet")

transport = source("AppleApp/Sources/UI/NowPlaying/NowPlayingView+Transport.swift")
need("struct PlayerPositionControls" in transport, "Player: Positionsbalken nicht mehr eigene Ansicht")
need("accessibilityReduceTransparency" in transport, "Positionsbalken: Transparenz-Rücksicht fehlt")

top = source("AppleApp/Sources/UI/TopResultSection.swift")
need("accessibilityReduceTransparency" in top, "Top-Ergebnis: Transparenz-Rücksicht fehlt")

persona = source("AppleApp/Sources/UI/Insights/ListeningPersona.swift")
for view in ("struct PersonaCard", "struct DailyGoalRing"):
    block = persona.split(view, 1)[1].split("\nstruct ", 1)[0]
    need("accessibilityReduceMotion" in block, f"{view}: Reduce Motion fehlt")

video = source("AppleApp/Sources/UI/Insights/ReplayVideoExport.swift")
need("MeshBackdrop" not in video, "Rückblick-Video: keine Zeitleisten-Ansichten im ImageRenderer")
need("nonisolated static let size" in video, "Rückblick-Video: Größe muss nonisolated sein")

csv = source("AppleApp/Sources/UI/Insights/ListeningCSVExport.swift")
need('joined(separator: ";")' in csv, "CSV: Semikolon als Trenner für deutsches Excel")
need("\\u{FEFF}" in csv, "CSV: UTF-8-BOM fehlt")

widget = source("AppleApp/Sources/Widget/ListeningStatsWidget.swift")
need("#if os(iOS)\n        case .accessoryCircular" in widget, "Widget: Sperrbildschirm-Formen nur auf iOS")
need("String(localized" not in widget and "LocalizedStringKey" not in widget,
     "Widget: Erweiterung hat keinen Katalog, Texte deutsch und wörtlich")
bundle = source("AppleApp/Sources/Widget/RedBitWidget.swift")
need("#if os(iOS)\n        RedBitTopSongsControl()" in bundle, "Steuerelement nur auf iOS")

power = source("AppleApp/Sources/UI/LiquidMotion/PowerState.swift")
need("NSProcessInfoPowerStateDidChange" in power, "PowerState: Systemmeldung nicht beobachtet")

catalog = json.loads(source("AppleApp/Resources/Localization/Localizable.xcstrings"))["strings"]
keys = [
    "Night Owl", "Your listening type", "Biggest climber", "Milestones", "Daily Goal",
    "Last 7 Days", "Compare Months", "Export as CSV", "Create video", "Share video",
    "Up next: %@", "Day %lld in a row", "Most Played", "Play My Top Songs",
    "And this is how you **listen**.", "In your Top 5 in %lld months",
]
for key in keys:
    value = (catalog.get(key, {}).get("localizations", {}).get("de", {})
             .get("stringUnit", {}).get("value"))
    need(bool(value), f"Katalog: deutscher Eintrag fehlt für „{key}“")

if failures:
    for line in failures:
        print("FAIL", line)
    sys.exit(1)
print(f"Hörstatistik- und Bewegungs-Invarianten erfüllt ({len(keys)} Katalogschlüssel). "
      "Swift-Kompilierung und Gerät: NICHT GETESTET.")
