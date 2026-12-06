#!/usr/bin/env python3
"""Quellprüfung gegen vertauschte Cover beim automatischen Liedwechsel.

Der Fehler: `handleHandoff` rief `refreshArtwork(entry)` auf, bevor
`loadedSourcePath` auf die Datei des neuen Lieds zeigte. `refreshArtwork` las
dann das Cover neben der Datei des vorigen Lieds und speicherte es dauerhaft
unter der Bildadresse des neuen. Diese Prüfung hält beide Schutzmaßnahmen fest.
"""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parent.parent
SESSION = ROOT / "AppleApp/Sources/PlaybackSession"
failures: list[str] = []


def check(condition: bool, message: str) -> None:
    if not condition:
        failures.append(message)


def function_body(text: str, signature: str) -> str:
    start = text.find(signature)
    if start < 0:
        return ""
    depth = 0
    for index in range(text.index("{", start), len(text)):
        if text[index] == "{":
            depth += 1
        elif text[index] == "}":
            depth -= 1
            if depth == 0:
                return text[start:index]
    return text[start:]


events = (SESSION / "PlaybackController+EngineEvents.swift").read_text(encoding="utf-8")
handoff = function_body(events, "func handleHandoff(")
check(bool(handoff), "handleHandoff nicht gefunden")
path_set = handoff.find("loadedSourcePath = info.source", handoff.find("if let entry = current"))
id_set = handoff.find("engineLoadedId = entry.id", handoff.find("if let entry = current"))
refresh = handoff.find("refreshArtwork(entry)")
check(refresh > 0, "handleHandoff ruft refreshArtwork(entry) nicht mehr auf")
check(0 < path_set < refresh,
      "handleHandoff: loadedSourcePath muss vor refreshArtwork(entry) auf das neue Lied zeigen")
check(0 < id_set < refresh,
      "handleHandoff: engineLoadedId muss vor refreshArtwork(entry) auf das neue Lied zeigen")

automix = (SESSION / "PlaybackController+AutomixState.swift").read_text(encoding="utf-8")
artwork = function_body(automix, "func refreshArtwork(")
check(bool(re.search(r"engineLoadedId\s*==\s*entry\.id\s*\?\s*loadedSourcePath\s*:\s*nil", artwork)),
      "refreshArtwork: das Cover neben der Datei darf nur gelten, wenn engineLoadedId == entry.id")
check("let sourcePath = loadedSourcePath" not in artwork,
      "refreshArtwork: loadedSourcePath ungeprüft übernommen")

load_results = (SESSION / "PlaybackController+LoadResults.swift").read_text(encoding="utf-8")
first_refresh = load_results.find("refreshArtwork(entry)")
check(0 < load_results.find("loadedSourcePath = info.source") < first_refresh,
      "LoadResults: loadedSourcePath muss vor refreshArtwork(entry) gesetzt sein")

app = (ROOT / "AppleApp/Sources/App/RedBitApp.swift").read_text(encoding="utf-8")
check("ArtworkHandoffRepair.runIfNeeded()" in app, "Einmalige Cover-Reparatur wird beim Start nicht ausgeführt")

if failures:
    for failure in failures:
        print(f"FEHLER: {failure}")
    sys.exit(1)
print("Cover-Zuordnung beim Liedwechsel: alle Prüfungen bestanden")
