# Die Ansage soll auch die Morgengabe erwischen

Heute früh um sieben kam keine Ansage, und das Display sagte, es sei nichts
fällig. Beides war aus Sicht von Home Assistant richtig: Die App hatte zuletzt
am Vorabend um 21:33 gesendet, da war alles erledigt. Zwischen diesem
Zeitpunkt und der ersten Berührung des iPhones am Morgen kommt nichts an — und
eine Gabe, von der Home Assistant nichts weiß, kann es nicht ansagen.

Die App schickt deshalb ab sofort **den Plan voraus**.

## Was neu in der Nachricht steht

Je Kind ein zusätzliches Feld `upcoming`: alles, was **nach heute** ansteht,
36 Stunden weit — die Gabe von morgen früh ist also auch in einer Nachricht
von abends um halb zehn enthalten.

```json
"upcoming": [
  { "medication": "Lamotrigin",
    "medication_id": "3F2504E0-4F89-41D3-9A0C-0305E82C3301",
    "at": "2026-12-11T06:00:00Z",
    "amount": "125 mg" }
]
```

Diese Einträge tragen **keinen Zustand** — ihnen ist noch nichts passiert.
`today` bleibt unverändert und führt weiterhin die Gaben des laufenden Tages
mitsamt `state`.

Die Automatisierung `DosiCrew empfangen` muss das Feld durchreichen:

```yaml
        event_data:
          sent_at: "{{ trigger.json.sent_at }}"
          sent_by: "{{ trigger.json.sent_by }}"
          children: "{{ trigger.json.children }}"
```

`children` trägt `upcoming` ohnehin mit, da ist also nichts zu ändern —
bitte nur prüfen, dass es in der Integration ankommt und gespeichert wird.

## Was daraus entstehen soll

**Ein Sensor für die nächste fällige Gabe**, etwa
`sensor.dosicrew_naechste_faellige_gabe`, mit `device_class: timestamp`.

Er nennt den **frühesten** Zeitpunkt aus beiden Quellen zusammen:

- aus `today` alle Gaben mit `state: "open"` — auch solche, deren Zeit schon
  verstrichen ist, denn die sind ja gerade das, was zu tun ist
- aus `upcoming` alles

Als Attribute dazu: `medication`, `amount`, `kind` (der Name des Kindes) und
`quelle` mit `heute` oder `geplant`.

Gibt es nichts: `unknown`.

**Warum beide Quellen in einem Sensor:** Abends ist der Zustand bekannt,
morgens nur der Plan. Ein Sensor, der beides zusammenfasst, macht den
Unterschied für die Automatisierung bedeutungslos — und genau dieser
Unterschied ist es, der heute früh die Ansage verhindert hat.

## Die Ansage umstellen

Die bestehende Automatisierung `DosiCrew – offene Gabe ansagen` behält ihr
Zeitfenster, ihre Lautstärkebehandlung und die Obergrenze von drei Ansagen.
Nur die **Auslöser** werden ersetzt — die beiden bisherigen durch **einen**:

```yaml
    trigger:
      - platform: template
        value_template: >
          {{ has_value('sensor.dosicrew_naechste_faellige_gabe')
             and as_timestamp(now())
                 >= as_timestamp(states('sensor.dosicrew_naechste_faellige_gabe')) }}
```

Drei Auslöser für denselben Zustand gäben doppelte Ansagen; deshalb
ersetzen und nicht ergänzen.

**Der Ansagetext muss aus den Attributen dieses Sensors kommen**, nicht mehr
aus `sensor.dosicrew_nachstes_medikament`. Der trägt um sieben Uhr noch den
Stand vom Vorabend und sagte dann „nichts mehr heute". Also etwa:

```jinja
Achtung. Für {{ state_attr('sensor.dosicrew_naechste_faellige_gabe','kind') }}
ist {{ state_attr('sensor.dosicrew_naechste_faellige_gabe','medication') }}
{{ state_attr('sensor.dosicrew_naechste_faellige_gabe','amount') }} fällig.
```

Das „Achtung." am Anfang bitte stehen lassen — Google-Cast-Geräte schneiden
beim Verbindungsaufbau den Anfang ab.

## Eine Karte zum Abhaken fehlt noch

`todo.dosicrew_offene_gaben` gibt es, aber auf dem Wanddisplay ist keine Karte
dafür. Deshalb gab es heute früh keinen Knopf. Bitte ergänzen:

```yaml
  - type: todo-list
    entity: todo.dosicrew_offene_gaben
    title: Abhaken
```

## Was nicht angefasst werden soll

- Die beiden Endpunkte `/api/dosicrew/commands` und `.../ack`: gleiche Pfade,
  gleiches JSON, gleiche Antwortform. Die App-Seite ist ausgeliefert.
- Die vier bestehenden Sensoren bleiben, wie sie sind. Der neue kommt dazu.
- `requires_auth` bleibt an, die Empfangsautomatisierung schaltet weiterhin
  nichts.
- Keine HACS-Erweiterung.

## Prüfen

1. `ha core check`, Neustart (Codeänderung an der Integration), Integration
   lädt.
2. Die App einmal öffnen. Steht in `upcoming` die Gabe von morgen früh?
3. Zeigt `sensor.dosicrew_naechste_faellige_gabe` jetzt die nächste offene
   Gabe von heute — und abends, wenn heute alles erledigt ist, die von morgen
   früh mit `quelle: geplant`?
4. Die Ansage einmal von Hand ausführen und prüfen, dass der Text den
   richtigen Namen und die richtige Menge nennt.
5. Die Aufgabenliste muss jetzt auf dem Wanddisplay als Karte erscheinen.

Der eigentliche Test ist morgen früh um sieben. Sag mir danach, ob die Ansage
kam und ob die Karte einen Eintrag zum Abhaken zeigte.
