# Sophos: einen API-Pfad durch die Web Server Protection lassen

Auf meiner Sophos-Firewall veröffentliche ich Home Assistant über **Web Server
Protection** unter `https://ha.reichenbach.es`. Das funktioniert für den
Browser und die Home-Assistant-App.

Jetzt kommt ein neuer Client dazu: eine iPhone-App, die **per POST ein JSON an
einen Webhook** schickt. Dieser eine Pfad muss durch die WAF kommen. Alles
andere soll bleiben, wie es ist.

## Die Anfrage, um die es geht

```
POST https://ha.reichenbach.es/api/webhook/<lange zufällige ID>
Content-Type: application/json

{"sent_at":"…","children":[{"name":"…","open":1,"given":1,"overdue":0,
 "next":{"medication":"…","amount":"75 mg","at":"…"},"today":[…]}]}
```

- Kein Cookie, keine Session, **kein Anmeldeformular** — der Client ist eine
  App, keine Browsersitzung. Die lange ID im Pfad ist das Geheimnis.
- Wenige Kilobyte, ein paarmal am Tag.
- Erwartete Antwort: **200**.

## Warum das erfahrungsgemäß scheitert

Die WAF arbeitet mit ModSecurity und dem OWASP-Regelsatz, und der ist für
Browserverkehr gemacht. Ein JSON-POST ohne Cookie fällt auf und wird mit
**403 Forbidden** abgewiesen — und zwar von der Firewall, obwohl es aussieht,
als käme der 403 von Home Assistant. Genau diesen Fall wollen wir vorher
ausräumen.

## Was ich von dir brauche

**1. Die passende Schutzrichtlinie finden**, also die, die auf die
Firewall-Regel für `ha.reichenbach.es` angewendet wird. Sag mir, wie sie heißt
und welche Prüfungen darin aktiv sind.

**2. Für den Pfad `/api/webhook/*` prüfen und sicherstellen:**

- **Static URL hardening: aus.** Es signiert die URLs, die der Server
  ausliefert, und ergibt nur für einen Browser Sinn. Für einen API-Client
  bricht es die Verbindung sofort.
- **Form hardening: aus.** Gleicher Grund.
- **Cookie signing:** für diesen Pfad belanglos, darf aber nichts erzwingen.
- **Keine Authentifizierung im Reverse Proxy** vor diesem Pfad. Eine App kann
  kein Anmeldeformular ausfüllen. Der Schutz ist hier die lange ID im Pfad.
- Falls eine Prüfung „Verbindungen aus unbekannten Ländern blockieren" oder
  Ähnliches aktiv ist: prüfen, ob sie diesen Verkehr trifft.

Wenn sich das nur global und nicht pro Pfad einstellen lässt, ändere nichts
global, sondern sag mir, welche Einstellung im Weg steht.

**3. Die Gegenprobe, und zwar von außen** (nicht aus dem LAN heraus, sonst
testest du an der WAF vorbei):

```bash
curl -i -X POST https://ha.reichenbach.es/api/webhook/<id> \
  -H 'Content-Type: application/json' \
  -d '{"sent_at":"2026-12-08T17:00:00Z","children":[]}'
```

**4. Wenn ein 403 kommt — der eigentliche Arbeitsgang:**

- Im **Reverse-Proxy-Protokoll** den zugehörigen Eintrag suchen. Dort steht die
  **Rule ID**, die ausgelöst hat.
- Diese **eine bestätigte Rule ID** in der Schutzrichtlinie unter
  **Skip filter rules** eintragen — nicht einen ganzen Prüfbereich abschalten.
- Ausnahmepfade unterscheiden Groß- und Kleinschreibung und vertragen
  Platzhalter; der Pfad ist kleingeschrieben.
- Wiederholen, bis der Aufruf 200 liefert. Es können mehrere Regeln
  nacheinander greifen.
- Sag mir am Ende, welche Rule IDs du freigestellt hast und was sie prüfen.
  Ich will wissen, was ich aufgegeben habe.

## Grenzen — bitte wörtlich nehmen

- **Keinen zusätzlichen Port öffnen**, keine neue Weiterleitung, keine
  Veröffentlichung eines weiteren Dienstes.
- **Die WAF nicht global abschalten** und keine Schutzrichtlinie auf „keine
  Prüfung" stellen.
- **TLS nicht lockern**, kein eigenes Zertifikat gegen ein schwächeres
  tauschen.
- Nichts an anderen veröffentlichten Servern ändern.
- Wenn das Ziel nur mit einer dieser Maßnahmen erreichbar wäre: nicht tun,
  sondern mir sagen, woran es liegt.

## Noch eine Sache, die dazugehört

Home Assistant muss hinter dem Reverse Proxy wissen, von wem die Anfragen
kommen. Nenn mir dafür die **IP-Adresse, unter der die Sophos die Anfragen an
Home Assistant weiterreicht** — die trage ich dort unter `trusted_proxies`
ein. Ohne das sieht Home Assistant jede Anfrage von der Firewall kommen, und
ein einziger Fehlversuch von außen kann die Firewall-Adresse sperren und damit
alle aussperren.

Sag mir am Ende: wie die Schutzrichtlinie heißt, welche Ausnahmen jetzt für
`/api/webhook/*` gelten, welche Rule IDs freigestellt sind, ob der Aufruf von
außen 200 liefert, und die Weiterleitungs-IP für `trusted_proxies`.
