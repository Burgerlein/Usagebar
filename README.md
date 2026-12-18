# Usagebar

Menüleisten-App für macOS, die zeigt, was deine KI-Abos heute **als API-Gegenwert** gekostet hätten – und wie nah
jeder Account an seinem **5‑Stunden‑ und Wochenlimit** ist. Für mehrere Claude-Accounts, Codex und Gemini (über
Antigravity).

| Popup | Verlauf & Statistik |
|---|---|
| ![Popup](docs/images/popup.png) | ![Statistik](docs/images/statistik.png) |

<sub>Bilder: Vorschau-Modus der App (`--preview`) mit Beispieldaten.</sub>

## Was die App zeigt

- **Menüleiste:** Dollar-Gegenwert von heute über alle Accounts.
- **Popup:** eine Kachel pro Anbieter (Claude, Codex, Gemini · Antigravity) mit dem Dollar-Gegenwert von heute.
  Jedes Abo bekommt einen Doppelring – außen das 5‑h‑Fenster, innen die Woche – plus Reset-Zeiten. Mehrere Abos
  eines Anbieters (z. B. zwei Claude-Accounts) stehen gemeinsam in einer Kachel; Logins, die dasselbe Abo melden,
  werden zusammengefasst. Dazu Summe „heute“ und „diese Woche“ und ein Refresh-Button; Aktualisierung alle 5 Minuten.
- **Verlauf & Statistik:** 7 T / 14 T / 30 T / Gesamt – Gegenwert pro Tag bzw. Monat je Anbieter und
  Wochenlimit-Auslastung pro Account.
- **Einstellungen:** Accounts umbenennen/hinzufügen, Preistabelle importieren, Autostart.

## Woher die Daten kommen

| Anbieter | Dollar-Gegenwert | Limits |
|---|---|---|
| Claude Code | Session-Logs `~/.claude/projects` (Token × Preistabelle) – alle Accounts zusammen | pro Account aus ZeroSub (`~/.paseo/zerosub/usage.json`, höchstens 10 min alt), sonst über den Login im Schlüsselbund (`/api/oauth/usage`) |
| Codex | Session-Logs `~/.codex/sessions` (+ `sessions` weiterer ZeroSub-Logins) | aus den Logs (`rate_limits`) oder der neueren ZeroSub-Messung; weitere Codex-Logins aus ZeroSub |
| Gemini / Antigravity | – | `agy -p /usage --output-format json` (höchstens alle 5 min, 20 s Timeout) |

Claude-Accounts werden automatisch erkannt (`~/.claude` plus Paseo-Startskripte in `~/.claude-config/*.sh`).
Weil Paseo die Logs der Accounts zusammenlegt, gibt es den Claude-Dollarwert nur als Summe („Claude gesamt“).

**Datenschutz:** Die App liest nur. Sie schreibt nie in den Schlüsselbund, erneuert keine Logins und schickt
nichts außer der Limit-Abfrage an Anthropic (nur ohne frische ZeroSub-Messung) bzw. über die `agy`-CLI. Alles Weitere bleibt in
`~/Library/Application Support/Usagebar/`.

**Preise:** mitgelieferte Tabelle (`Sources/UsagebarCore/Pricing/prices.json`, Stand 2026‑12‑18), in den
Einstellungen ersetzbar. Unbekannte Modelle zählen als „unbewertet“. Lange Kontexte mit Aufpreis sind nicht
modelliert – die Werte sind eine Untergrenze.

## Bauen und starten

Voraussetzung: macOS 26, Xcode/Swift 6.4.

```bash
scripts/bundle.sh                       # baut Usagebar.app (Release, ad-hoc signiert)
cp -R Usagebar.app /Applications/
open /Applications/Usagebar.app
```

- Beim ersten Start fragt macOS pro Claude-Account nach Schlüsselbund-Zugriff → **Immer erlauben**
  (nach jedem Neu-Build erneut, da ad-hoc signiert).
- Der erste Start liest den kompletten Verlauf ein (~1 Minute); bis dahin stehen Dollar-Beträge auf „–“,
  die Limits erscheinen sofort.
- Vorschau mit Beispieldaten, ohne Schlüsselbund: `open Usagebar.app --args --preview`
  (`--preview-stats` öffnet direkt die Statistik).

## Tests

```bash
swift test
```

## Projektaufbau

- `Sources/UsagebarCore` – Logik: Log-Parser, Preistabelle, SQLite-Speicher (GRDB), inkrementeller Indexer,
  Limit-Clients, Aggregation, Refresher.
- `Sources/Usagebar` – SwiftUI-App (`MenuBarExtra`, Swift Charts).
- `docs/superpowers/` – Design-Dokument, Umsetzungsplan, Antigravity-Recherche.
