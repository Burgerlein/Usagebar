# Usagebar – Design

Stand: 2026-12-18 · Mockup: `.superpowers/brainstorm/84484-1797581300/content/popup-v4.html` (nicht eingecheckt)

## Absicht

Der Nutzer nutzt mehrere KI-Abos parallel (zwei Claude-Accounts, ChatGPT/Codex, Gemini über Antigravity) mit vielen
gleichzeitigen Agenten. Er will **ohne Kontextwechsel** sehen:

1. wie nah jeder Account an seinem **5‑Stunden‑ und Wochenlimit** ist und wann sie zurückgesetzt werden,
2. was die Nutzung **als API-Gegenwert in Dollar** gekostet hätte (heute, diese Woche, Verlauf) – es gibt keine
   echten Kosten, alles läuft über Abos.

Erfolg: Ein Blick auf die Menüleiste zeigt den Tageswert, ein Klick zeigt alle Limits; nie mehr `/usage` in
mehreren Terminals abfragen.

## Ziele

- Menüleisten-App für macOS, Text in der Leiste: **Dollar-Gegenwert heute über alle Accounts** (`$47,20`).
- Popup mit Glas-Hintergrund: Kopfzeile `$… heute` + Pille `$… diese Woche` + Refresh-Button.
- Pro Account eine Kachel: **Doppelring in Markenfarbe** (außen 5‑h‑Session, innen Woche, % in der Mitte),
  Name, Dollar-Gegenwert heute (nicht bei Claude, siehe „Entschieden“), beide Prozentwerte mit Reset-Zeitpunkt. Drei Kacheln pro Reihe, keine Zeilenumbrüche.
- Farben: Claude Orange-Töne (`#D97757` und Abstufungen je Account), Codex Grün `#10A37F`, Gemini Blau `#4C8DF6`.
- Aktualisierung alle 5 Minuten automatisch, sofort per Refresh-Button.
- Menü im Popup: **Verlauf & Statistik ›**, **Einstellungen… ⌘,**, **Beenden ⌘Q**, darunter „zuletzt aktualisiert / nächstes Update“.
- Statistik-Ansicht mit Zeitraum **7 T · 14 T · 30 T · Gesamt**:
  - 4 Kennzahlen: Gegenwert im Zeitraum, Ø pro Tag, teuerster Tag, Anzahl erreichter 5‑h‑Limits.
  - Gestapelte Balken Gegenwert je Anbieter (Claude/Gemini/Codex): pro Tag, bei „Gesamt“ pro Monat. Hover-Tooltip.
  - Linien Wochenlimit-Auslastung pro Account: Tagesende-Wert, bei „Gesamt“ Wochen-Spitzenwert. Crosshair-Tooltip.
    Standardmäßig 3 Linien sichtbar, weitere zuschaltbar.

## Nicht-Ziele

- Keine echten Rechnungen/Billing-APIs, keine API-Key-Nutzung.
- Keine Erfassung von Browser-Chats (claude.ai, chatgpt.com, gemini.google.com) oder anderen Rechnern/VMs.
- Kein App Store, keine Notarisierung im ersten Schritt – lokaler Build für den eigenen Mac.
- Keine Warnungs-Benachrichtigungen (kann später kommen).

## Anti-Ziele

- Die App darf **niemals Logins verändern**: keine Token-Refreshes, die in den Schlüsselbund zurückschreiben, kein
  Ausloggen von Claude Code/Codex. Nur lesen.
- Keine Daten verlassen den Mac außer den Limit-Abfragen an die Anbieter selbst.
- Kein spürbarer CPU-/Akku-Verbrauch: Logs inkrementell lesen, nicht alle 5 min komplett neu parsen
  (`~/.claude/projects` hat >1.300 Session-Dateien).

## Datenquellen (recherchiert auf dem Entwickler-Mac)

### Claude – Accounts
- Accounts werden von Paseo verwaltet. Account 1: `CLAUDE_CONFIG_DIR` = `~/.claude` (Standard).
  Account 2 („privat“): `~/.claude-config/claude-a1b2c3d4`, Startskript `~/.claude-config/claude-privat.sh`
  (von Paseo generiert, enthält `CLAUDE_CONFIG_DIR`).
- `~/.claude-privat` ist **kein** aktiver Account (keine Logs).
- Erkennung: Standard-Account plus Auswertung der `*.sh`-Skripte in `~/.claude-config/` (Name aus Dateiname /
  Kommentar „Starts the Claude CLI on "privat"“). In den Einstellungen manuell ergänz-/umbenennbar.

### Claude – Limits
- Zugangsdaten im macOS-Schlüsselbund, Dienst `Claude Code-credentials` (Standard) bzw.
  `Claude Code-credentials-<hash>` mit `<hash>` = erste 8 Hex-Zeichen von SHA‑256 des Config-Pfads
  (verifiziert: `7c311f07` für Account 2).
- Abfrage: `GET https://api.anthropic.com/api/oauth/usage` mit dem OAuth-Access-Token (der Endpunkt hinter
  `/usage` in Claude Code, Header `anthropic-beta: oauth-2025-04-20`). Liefert u. a. `five_hour` und `seven_day`
  mit Auslastung und `resets_at`. **Inoffiziell** – kann sich ändern; Parser tolerant bauen.
- Abgelaufenes Token: nicht selbst erneuern (Anti-Ziel). Kachel zeigt „Login abgelaufen – Claude einmal starten“
  und letzten bekannten Wert ausgegraut.
- Erster Schlüsselbund-Zugriff löst eine macOS-Abfrage aus („Immer erlauben“) – im Onboarding erklären.

### Claude – Dollar-Gegenwert
- Session-Logs `~/.claude/projects/**/*.jsonl`; Einträge mit `message.usage`
  (`input_tokens`, `output_tokens`, `cache_creation_input_tokens`, `cache_read_input_tokens`), `message.model`,
  `timestamp`, `requestId`. Dedupe über `requestId`/`message.id` (Streaming schreibt Mehrfacheinträge).
- **Wichtig: Paseo verlinkt `projects/`, `sessions/` und `history.jsonl` des zweiten Accounts per Symlink auf
  `~/.claude`.** Die Logs beider Claude-Accounts liegen also gemischt, ohne Account-Kennung.
  → Dollar-Gegenwert ist für Claude **nur als Summe beider Accounts** verlässlich. Siehe „Offene Entscheidung“.
- Preise: mitgelieferte Preistabelle (JSON, pro Modell: Input, Output, Cache-Write, Cache-Read pro 1 M Token),
  in den Einstellungen aktualisierbar. Unbekanntes Modell → nach Modellfamilie zuordnen, sonst als „unbewertet“ zählen.

### Codex
- Logs `~/.codex/sessions/YYYY/MM/DD/*.jsonl`. Ereignisse mit `token_count` enthalten Token-Nutzung **und**
  `rate_limits`: `primary` (300 min = 5 h) und `secondary` (10080 min = Woche) mit `used_percent` und `resets_at`
  (Unix-Zeit). Limits kommen also **ohne Netzwerk** aus dem jüngsten Ereignis.
- Token-Zähler je Session kumulativ → Differenzen bilden, nicht aufsummieren. Preise über die gleiche Preistabelle.
- Hinweis: Limits sind nur so aktuell wie die letzte Codex-Nutzung; Kachel zeigt das Alter der Werte, abgelaufene
  `resets_at` → 0 %.

### Gemini über Antigravity
- Antigravity ist installiert (`~/Library/Application Support/Antigravity`, `~/.gemini/antigravity/`).
- Kontingente liegen laut Community-Tools beim lokalen Antigravity-Sprachserver-Prozess (nur während Antigravity
  läuft), Zugriff undokumentiert. **Unverifiziert → eigener Spike vor der Umsetzung.** Gemini ist in Phase 1
  optional; scheitert der Spike, zeigt die Kachel „nicht verfügbar“, die App funktioniert ohne.
- Dollar-Gegenwert für Gemini nur, wenn der Spike Token-Zahlen findet (z. B. `conversations`/`.db`), sonst „–“.

## Ansätze

| | Ansatz | Vor-/Nachteile |
|---|---|---|
| **A (gewählt)** | **Native SwiftUI-App** (`MenuBarExtra` mit `.window`-Stil, Swift Charts, macOS 26 Liquid Glass) | Echtes Glas, wenig RAM, Swift Charts deckt Balken/Linien inkl. Hover ab, Schlüsselbund direkt über Security-Framework. Swift 6.4 / Xcode vorhanden. Nachteil: Mockup-HTML nicht wiederverwendbar. |
| B | Tauri (Rust + Web-UI) | Mockup fast 1:1 übernehmbar; Glas nur angenähert, zweite Sprache, eigener Schlüsselbund-Zugriff. |
| C | SwiftBar/xbar-Plugin (Skript) | Sehr schnell, aber keine Ringe, kein Glas, keine Diagramme – erfüllt das Ziel nicht. |

Wahl: **A** – Der Nutzer hat das Wie freigegeben; nur A liefert Glas + Ringe nativ und ressourcenschonend.

## Architektur (Vorschlag)

- **Provider-Protokoll**: jede Quelle liefert `limits()` (5 h / Woche: Prozent, Reset, Stand) und
  `usage(since:)` (Token-Ereignisse mit Modell und Zeit). Implementierungen: `ClaudeLimits` (je Account),
  `ClaudeLogs` (gemeinsam), `Codex`, `Antigravity`.
- **Log-Indexer**: liest JSONL inkrementell (Byte-Offset + Dateigröße/mtime je Datei), schreibt normalisierte
  Ereignisse in eine lokale SQLite-DB in `~/Library/Application Support/Usagebar/`. Erstlauf füllt die komplette
  Historie (für „Gesamt“) im Hintergrund.
- **Limit-Snapshots**: alle 5 min ein Datensatz je Account in derselben DB → Grundlage für die Wochenlimit-Kurve
  und den Zähler „5‑h‑Limit erreicht“ (Snapshot ≥ 100 %, je Fenster einmal gezählt). Historie beginnt mit Installation.
- **Scheduler**: Timer 5 min + manueller Refresh; Sleep/Wake berücksichtigen.
- Tages-/Wochengrenzen in lokaler Zeitzone; Woche ab Montag.
- Autostart beim Login über `SMAppService`.

## Entschieden (Nutzer, 2026-12-18)

**Dollar: Claude als eins, Limits pro Account.** Wegen der Paseo-Symlinks sind die Claude-Logs beider Accounts nicht
trennbar. Die Claude-Kacheln zeigen keinen Dollar-Wert; der Claude-Gegenwert erscheint einmal als „Claude gesamt“.
Ringe und Reset-Zeiten bleiben pro Account. Keine Account-Zuordnung von Claude-Token-Ereignissen im Datenmodell.

## Entscheidungen aus dem Builder-Check (Claudes Entscheidungen, vom Nutzer prüfbar)

- **Preise:** Die Preistabelle wird als JSON mit der App ausgeliefert und lässt sich in den Einstellungen per Import
  ersetzen. Es gibt keinen automatischen Online-Abruf, so bleibt das Anti-Ziel „keine Daten verlassen den Mac“ gewahrt.
  Gespeichert werden **nur Token-Mengen**, Dollar werden beim Anzeigen berechnet. Neue Preise gelten dadurch
  automatisch auch rückwirkend für den gesamten Verlauf.
- **Gemini-Spike:** Er ist das erste Arbeitspaket im Plan, auf einen halben Tag begrenzt. Erfolgreich ist er, wenn
  Kontingent-Prozent und Reset-Zeit aus Antigravity lesbar sind. Das Provider-Protokoll erlaubt **1 bis n Fenster**.
  Passen die Fenster nicht zu „5 h / Woche“, zeigt die Gemini-Kachel einen Ring je Fenster mit dessen Namen, und die
  Wochenlinie lässt Gemini weg.
- **Historie ab Tag 1:** Codex-Logs enthalten vergangene `rate_limits`. Der Indexer schreibt daraus auch rückwirkend
  Limit-Snapshots, sodass Codex-Verlauf und „5‑h‑Limit erreicht“ sofort Daten haben. Claude-Limits beginnen mit der
  Installation. Der Zähler umfasst alle Accounts mit 5‑h-Fenster.

## Dem Bauenden überlassen

Projektstruktur (Xcode-Projekt vs. SwiftPM + App-Bundle), SQLite-Bibliothek (GRDB o. ä.), exakte Abstände/Größen
nach Mockup, Fehler- und Ladezustände, Tests (Parser mit Fixture-Logs, Preisberechnung, Dedupe, Limit-Zähler).
