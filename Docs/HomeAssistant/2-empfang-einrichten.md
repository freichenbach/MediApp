# Home Assistant für DosiCrew vorbereiten

Ich habe eine iPhone-App (DosiCrew), die den heutigen Medikamentenplan meines
Kindes an Home Assistant schickt. Richte bitte die Empfangsseite ein.

Mein Home Assistant ist unter `https://ha.reichenbach.es` erreichbar, hinter
einer Sophos-Firewall mit Web Server Protection.

## Was die App tut

Sie schickt per **HTTP POST** ein JSON an einen Webhook. Keine Authentifizierung
im Header — die Webhook-ID ist das Geheimnis. Gesendet wird beim Abhaken einer
Gabe, beim Öffnen der App und wenn eine Änderung vom anderen iPhone eintrifft,
also mehrmals täglich, nicht im Sekundentakt.

Jede Nachricht beschreibt **den ganzen heutigen Tag**, nicht ein einzelnes
Ereignis. Eine verlorene Nachricht ist dadurch folgenlos.

So sieht sie aus:

```json
{
  "sent_at": "2026-12-08T17:04:11Z",
  "children": [
    {
      "name": "Tanok",
      "open": 1,
      "given": 1,
      "skipped": 0,
      "refused": 0,
      "overdue": 0,
      "next": {
        "medication": "Lamotrigin",
        "amount": "75 mg",
        "at": "2026-12-08T17:00:00Z"
      },
      "today": [
        { "medication": "Lamotrigin", "at": "2026-12-08T06:00:00Z",
          "amount": "125 mg", "state": "given", "by": "Frank" },
        { "medication": "Lamotrigin", "at": "2026-12-08T17:00:00Z",
          "amount": "75 mg", "state": "open" }
      ]
    }
  ]
}
```

**Drei Dinge, die die Vorlagen aushalten müssen:**

1. **`next` fehlt ganz**, wenn für heute keine Gabe mehr aussteht. Es ist dann
   nicht `null`, sondern der Schlüssel ist nicht da. Gleiches gilt für `by`,
   solange niemand abgehakt hat. Greif deshalb mit `.get(...)` zu, nicht mit
   Punktnotation, sonst bricht die Vorlage abends.
2. **`children` ist eine Liste.** Heute ein Kind, es können mehr werden.
3. **`state`** ist eines von `open`, `given`, `skipped`, `refused`, `extra`.
   `extra` ist eine Gabe außerhalb des Plans; sie zählt nicht in `given`.

## Was ich von dir brauche

**1. Eine Webhook-ID erzeugen.** Lang und zufällig, mindestens 32 Zeichen. Leg
sie in `secrets.yaml` unter `dosicrew_webhook` ab. Sie ist das einzige
Geheimnis dieser Schnittstelle — wer sie kennt, kann in dieses Home Assistant
schreiben. Gib sie mir am Ende einmal als vollständige URL aus
(`https://ha.reichenbach.es/api/webhook/<id>`), damit ich sie in der App
eintragen kann, und schreib sie in kein Protokoll.

**2. Die Automatisierung, die die Nachricht annimmt:**

```yaml
automation:
  - alias: DosiCrew empfangen
    trigger:
      - platform: webhook
        webhook_id: !secret dosicrew_webhook
    action:
      - event: dosicrew_update
        event_data: "{{ trigger.json }}"
```

`local_only` lasse ich bewusst auf der Vorgabe. Die App sendet über den
öffentlichen Namen; falls das deshalb scheitert, sag es mir, statt es
stillschweigend zu öffnen.

**3. Ereignisgesteuerte Template-Sensoren.** Bitte genau diese Bauart — ein per
REST gesetzter Zustand überlebt keinen Neustart, ein ereignisgesteuerter
Template-Sensor schon:

```yaml
template:
  - trigger:
      - platform: event
        event_type: dosicrew_update
    sensor:
      - name: "DosiCrew offene Gaben"
        unique_id: dosicrew_open
        state: "{{ trigger.event.data.children[0].open }}"

      - name: "DosiCrew überfällige Gaben"
        unique_id: dosicrew_overdue
        state: "{{ trigger.event.data.children[0].overdue }}"

      - name: "DosiCrew nächste Gabe"
        unique_id: dosicrew_next_at
        device_class: timestamp
        state: >
          {% set n = trigger.event.data.children[0].get('next') %}
          {{ n.at if n else none }}

      - name: "DosiCrew nächstes Medikament"
        unique_id: dosicrew_next_what
        state: >
          {% set n = trigger.event.data.children[0].get('next') %}
          {{ (n.medication ~ ' ' ~ n.amount) if n else 'nichts mehr heute' }}
```

**4. Prüfen, dass Home Assistant hinter dem Reverse Proxy richtig steht.** In
der `configuration.yaml` brauchen wir:

```yaml
http:
  use_x_forwarded_for: true
  trusted_proxies:
    - <IP der Sophos im LAN>
```

Fehlt das, sieht Home Assistant jede Anfrage von der Firewall kommen, und ein
einziger Fehlversuch von außen kann die Firewall-Adresse sperren und damit
alle aussperren. Sag mir, ob es schon steht, und trag die richtige IP ein.

**5. Gegenprobe im LAN**, bevor die App ins Spiel kommt:

```bash
curl -i -X POST https://ha.reichenbach.es/api/webhook/<id> \
  -H 'Content-Type: application/json' \
  -d '{"sent_at":"2026-12-08T17:00:00Z","children":[{"name":"Test","open":1,"given":0,"skipped":0,"refused":0,"overdue":0,"next":{"medication":"Lamotrigin","amount":"75 mg","at":"2026-12-08T17:00:00Z"},"today":[]}]}'
```

Erwartet wird 200, und danach müssen die vier Entitäten existieren und die
Werte aus dem Testaufruf zeigen. Prüfe das in den Entwicklerwerkzeugen.

Kommt ein **403**, ist das mit hoher Wahrscheinlichkeit nicht Home Assistant,
sondern die Web Application Firewall der Sophos. Das wird dort separat
freigestellt; sag mir in dem Fall einfach, dass der 403 kam, und mach an der
Home-Assistant-Konfiguration nichts weiter.

## Grenzen

- Ändere nichts an meiner übrigen Konfiguration, nur was oben steht.
- Schalte keine zusätzlichen Ports, keine Weiterleitungen und kein
  `local_only: false` ohne Rückfrage.
- Automatisierungen, die aus diesen Sensoren etwas machen — Ansage, Licht,
  Dashboard-Karte —, bauen wir danach. Erst soll der Empfang stehen.

Sag mir am Ende: welche Entitäts-IDs entstanden sind, ob der Testaufruf 200
ergeben hat, ob `trusted_proxies` jetzt stimmt, und die vollständige
Webhook-URL.
