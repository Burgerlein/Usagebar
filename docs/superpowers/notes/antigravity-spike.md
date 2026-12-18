# Antigravity-Spike: Ergebnis

Stand: 2026-12-18, Antigravity 2.40.0 (Hub), Language-Server 1.6.0, Plan "Google AI Pro".

## Ergebnis: ERFOLG

Prozent (als `remainingFraction`, 0..1) und Reset-Zeit (`resetTime`, ISO-8601 UTC) je Kontingent sind lokal lesbar.

## Zugriffsweg

1. Der Sprachserver wird von Antigravity (IDE-Hub) und vom `agy`-CLI gestartet. Die IDE gibt dem Prozess den Token per stdin (`--read_host_bridge_token_from_stdin`), die Prozessargumente enthalten KEINEN CSRF-Token. Die Ports (`--http_server_port 0`) sind zufaellig; per `lsof -nP -iTCP -sTCP:LISTEN -p <pid>` sichtbar (127.0.0.1). Alle ohne Token: `401 unauthenticated: missing CSRF token`.
2. Funktionierender Weg: Der `agy`-CLI-Daemon legt eine Datei an: `~/.gemini/antigravity-cli/daemon/cli_<pid>.json` (Ordner 0700) mit `pid`, `httpPort`, `httpsPort`, `lsVersion`, `csrfToken`, `subclientType: "cli"`. Port und Token von dort lesen (nur lesen, nie ausgeben). Der Daemon laeuft nur, solange `agy` laeuft (hier PID 18940, Port 51040); die IDE ist dafuer nicht noetig.
3. Aufruf (Connect-Protokoll, JSON, Klartext-HTTP auf localhost):
   `POST http://127.0.0.1:<httpPort>/exa.language_server_pb.LanguageServerService/GetUserStatus`
   Header: `Content-Type: application/json`, `Connect-Protocol-Version: 1`, `x-codeium-csrf-token: <csrfToken>`; Body `{}`.
4. Offen/ungeklaert: Wenn kein `agy`-Daemon laeuft, muss ein Fallback her (Prozessliste -> IDE-Sprachserver hat keinen lesbaren Token; `agy` ggf. selbst starten oder `/usage` im Print-Modus: `agy` loggt "running slash command /usage"; nicht getestet). Der Token-Weg ist inoffiziell und kann mit Updates brechen.

## Antwortform (geschwaerzt, gekuerzt)

`userStatus.cascadeModelConfigData.clientModelConfigs[]` - ein Eintrag je Modell, jeweils mit `quotaInfo`:

```json
{ "label": "Gemini 4 Neon (High)", "modelOrAlias": {"model": "MODEL_PLACEHOLDER_M532"},
  "quotaInfo": {"remainingFraction": 0.01653865, "resetTime": "2026-12-20T14:19:34Z"} }
{ "label": "Claude Sonnet 5.5 (High)", "modelOrAlias": {"model": "MODEL_PLACEHOLDER_M405"},
  "quotaInfo": {"remainingFraction": 1, "resetTime": "2026-12-18T13:41:27Z"} }
```

Weitere Felder: `planStatus.planInfo` (planName "Pro", monthlyPromptCredits 50000, monthlyFlowCredits 150000), `planStatus.availablePromptCredits`/`availableFlowCredits` (500/100), `userTier` (g1-pro-tier), sowie PII (name, email, profilePictureUrl - nicht speichern).

## Fensterform

Kontingente sind pro MODELLGRUPPE geteilt (alle Eintraege einer Gruppe haben identische Werte):

| Gruppe | Modelle | Beobachtet | Fenster |
|---|---|---|---|
| Gemini | Gemini 4 Neon/Carbon/Hydrogen (alle Stufen), Orchestrator | 1,65 % uebrig, Reset 2026-12-20T14:19:34Z | woechentlich (7 Tage) |
| Claude (via Antigravity) | Claude Opus 5.5 / Sonnet 5.5 (Low/Med/High) | 100 % uebrig, Reset 2026-12-18T13:41:27Z (in ~5 h) | 5 Stunden |

Die Fensterlaenge liefert die API NICHT als Feld. Ableitung: Claude-Reset liegt ~5 h nach "jetzt" (Fenster startet vermutlich erst bei Nutzung, daher 100 % und Reset in <=5 h). Gemini-Reset 2026-12-20T14:19:34Z liegt exakt 7 Tage nach dem ersten Gemini-Schritt im Transkript (2026-12-13T14:19:33Z) - starkes Indiz fuer ein rollierendes 7-Tage-Fenster ab erster Nutzung. Fensterlaenge also pro Gruppe fest in der App hinterlegen (Gemini = 7 d, Claude = 5 h) und per Beobachtung verifizieren. Ob Gemini zusaetzlich ein 5h-Fenster hat, ist nicht sichtbar (nur ein Wert je Modell).

Fuer die Kachel: eine Zeile je distinktem (remainingFraction, resetTime)-Paar, Label z. B. "Gemini" und "Claude (Antigravity)"; Verbrauch % = (1 - remainingFraction) * 100.

## Token-Zahlen fuer Dollar-Schaetzung

Ja, lokal vorhanden: `~/.gemini/antigravity-cli/brain/<conversation-id>/.system_generated/logs/transcript.jsonl` (JSONL). Zeilen vom Typ `PLANNER_RESPONSE` enthalten `created_at`, `model` (z. B. `gemini-4-neon-medium`), `input_tokens`, `cache_read_tokens`, `output_tokens`. Damit sind Dollar-Schaetzungen je Modell und Zeitraum moeglich (Preisliste noetig; Modelle sind neu/teils Platzhalter, Preise ggf. unbekannt). `conversation_summaries.db` und `conversations/*.db` liessen sich nicht mit sqlite3 oeffnen (vermutlich gesperrt/verschluesselt) - nicht weiter verfolgt. Bei Nutzung der IDE (`~/.gemini/antigravity/brain`) vermutlich gleiches Format; nicht geprueft.

## Empfehlung

Task 12 (Gemini via Antigravity) ist machbar. Gemini-Kachel zeigt "nicht verfuegbar", wenn kein `agy`-Daemon-File/keine Antwort da ist.
