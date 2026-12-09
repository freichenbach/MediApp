# Sichtbar machen, wann die App zuletzt abgeholt hat

Die Integration `dosicrew` läuft: Sie nimmt den Stand der App an, führt die
Aufgabenliste und die Warteschlange, und die beiden Endpunkte antworten.

Eine Sache lässt sich aber von außen nicht unterscheiden, und das wird beim
ersten Rätsel teuer: **eine leere Warteschlange und ein nie erfolgter Abruf
sehen identisch aus.** Hakt jemand am Wanddisplay ab und es passiert nichts,
weiß man nicht, ob die App nicht gefragt hat oder ob sie gefragt und nichts
bekommen hat. Das sind zwei völlig verschiedene Fehler — einer liegt beim
iPhone, der andere bei der Firewall oder am Token.

## 1. Ein Zeitstempel für den letzten Abruf

- Bei **jedem erfolgreichen, angemeldeten `GET /api/dosicrew/commands`** den
  aktuellen Zeitpunkt festhalten. Nur dort, nicht beim `ack` — der GET ist der
  Aufruf, der immer passiert.
- **Dauerhaft speichern**, am besten im selben `Store` wie die Warteschlange.
  Sonst sieht es nach jedem Neustart so aus, als hätte nie jemand abgeholt.
- Als **Sensor** bereitstellen, etwa `sensor.dosicrew_zuletzt_abgeholt`, mit
  `device_class: timestamp`.
- Solange noch nie abgeholt wurde: **`unknown`**, kein erfundener Wert.
- Als **Attribut** den Namen des angemeldeten Home-Assistant-Benutzers
  mitgeben, zu dem das verwendete Token gehört. Den gibt es im Request-Kontext.
  Mit zwei iPhones und zwei Token lässt sich damit später auseinanderhalten,
  welches Gerät zuletzt da war.

Für die Karte am Wanddisplay reicht dann eine Zeile wie:

```jinja
{% set t = states('sensor.dosicrew_zuletzt_abgeholt') %}
{{ 'Abgeholt: ' ~ as_local(t | as_datetime).strftime('%H:%M') if t not in ['unknown','unavailable'] else 'Noch nie abgeholt' }}
```

Ob du sie dort gleich einbaust, ist deine Entscheidung — der Sensor allein
genügt mir fürs Erste, den sehe ich in den Entwicklerwerkzeugen.

## 2. Kleinigkeit nebenbei: die Verwerf-Meldung lauter stellen

Wird ein Stand wegen eines zu alten `sent_at` verworfen, schreibt die
Integration das derzeit auf **Info**-Stufe — und damit landet es nie im Log,
weil Home Assistant erst ab Warnungen schreibt.

Mit der Zwei-Minuten-Toleranz ist ein Verwerfen selten genug, dass daraus keine
Flut wird. Wenn aber die Uhr eines iPhones systematisch nachgeht, will man das
erfahren, statt es in einer gespeicherten Datei suchen zu müssen. Bitte auf
**Warnung** heben.

## Was nicht angefasst werden soll

- **Die beiden Endpunkte bleiben, wie sie sind** — gleiche Pfade, gleiches
  JSON, gleiche Antwortform. Die App-Seite ist gebaut und ausgeliefert; eine
  Änderung am Format bräche sie.
- Die Automatisierung `DosiCrew empfangen`, die vier Sensoren und die
  Aufgabenliste bleiben unverändert.
- `requires_auth` bleibt an.
- Keine HACS-Erweiterung.

## Neustart

Eine Codeänderung an einer eigenen Integration braucht einen Neustart von Home
Assistant. Sag mir vorher Bescheid, damit ich weiß, warum die Anlage kurz weg
ist.

## Prüfen

1. `ha core check`, dann Neustart.
2. Von außen mit dem echten Token abfragen:
   ```bash
   curl -s -H 'Authorization: Bearer <token>' \
     https://ha.reichenbach.es/api/dosicrew/commands
   ```
   Erwartet: `{"commands":[]}` — und danach steht im Sensor die Uhrzeit dieses
   Aufrufs.
3. Home Assistant noch einmal neu starten: Der Sensor muss den Wert behalten.
4. Prüfen, dass der Sensor vor dem allerersten Abruf `unknown` zeigt und nicht
   etwa den Startzeitpunkt.

Sag mir am Ende: die Entitäts-ID des Sensors, ob er den Neustart überstanden
hat, welcher Benutzername im Attribut steht, und ob die Verwerf-Meldung jetzt
im Log auftaucht.
