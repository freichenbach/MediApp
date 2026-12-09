# Ansage und Dashboard-Karte für DosiCrew

Der Empfang steht schon: Die iPhone-App schickt den heutigen Medikamentenplan
per Webhook, die Automatisierung `DosiCrew empfangen` löst das Ereignis
`dosicrew_update` aus, und daraus leben vier ereignisgesteuerte Sensoren:

```
sensor.dosicrew_offene_gaben          Zahl
sensor.dosicrew_uberfallige_gaben     Zahl
sensor.dosicrew_nachste_gabe          Zeitstempel, unknown wenn nichts mehr aussteht
sensor.dosicrew_nachstes_medikament   z. B. "Lamotrigin 100 mg"
```

Daran soll jetzt zweierlei hängen: eine **Ansage auf dem Google-Lautsprecher**
und eine **Karte für das iPad**, das als Wanddisplay dient.

## Zuerst: die beiden Entitäten heraussuchen

Bevor du etwas anlegst, sieh in *Entwicklerwerkzeuge → Zustände* nach und sag
mir, was du gefunden hast:

- den **Google-Lautsprecher** (`media_player.…`)
- die **TTS-Entität** (`tts.…`) — Google Translate oder Google Cloud, was
  eingerichtet ist

Setz diese beiden echten IDs unten bei `lautsprecher` und `stimme` ein. Die
Werte im Entwurf sind Platzhalter und mit Sicherheit falsch.

## 1. Die Ansage

```yaml
automation:
  - alias: DosiCrew – offene Gabe ansagen
    id: dosicrew_ansage
    mode: single
    max_exceeded: silent

    variables:
      lautsprecher: media_player.kueche        # ← Platzhalter, ersetzen
      stimme: tts.google_translate_de          # ← Platzhalter, ersetzen
      ansage_lautstaerke: 0.6

    trigger:
      - platform: template
        value_template: >
          {{ states('sensor.dosicrew_offene_gaben') | int(0) > 0
             and has_value('sensor.dosicrew_nachste_gabe')
             and as_timestamp(now())
                 > as_timestamp(states('sensor.dosicrew_nachste_gabe')) + 1800 }}

      - platform: numeric_state
        entity_id: sensor.dosicrew_uberfallige_gaben
        above: 0

    condition:
      - condition: time
        after: "07:00:00"
        before: "21:30:00"

    action:
      - variables:
          vorher: "{{ state_attr(lautsprecher, 'volume_level') | float(0.4) }}"

      - repeat:
          sequence:
            - action: media_player.volume_set
              target:
                entity_id: "{{ lautsprecher }}"
              data:
                volume_level: "{{ ansage_lautstaerke }}"

            - action: tts.speak
              target:
                entity_id: "{{ stimme }}"
              data:
                media_player_entity_id: "{{ lautsprecher }}"
                cache: true
                message: >
                  Achtung.
                  {% set was = states('sensor.dosicrew_nachstes_medikament') %}
                  {{ was if was not in ['unknown', 'unavailable', 'nichts mehr heute']
                     else 'Eine Gabe' }} ist noch offen.

            - wait_template: "{{ is_state(lautsprecher, 'playing') }}"
              timeout: "00:00:15"
            - wait_template: "{{ not is_state(lautsprecher, 'playing') }}"
              timeout: "00:00:45"

            - action: media_player.volume_set
              target:
                entity_id: "{{ lautsprecher }}"
              data:
                volume_level: "{{ vorher }}"

            - delay: "00:15:00"
          until:
            - condition: or
              conditions:
                - condition: numeric_state
                  entity_id: sensor.dosicrew_offene_gaben
                  below: 1
                - condition: template
                  value_template: "{{ repeat.index >= 3 }}"
```

### Fünf Entscheidungen darin, die bitte so bleiben

1. **Zwei Auslöser, nicht einer.** Die Nachricht der App nennt unter „nächste
   Gabe" immer die nächste *kommende*; eine überfällige fällt dort heraus.
   Solange niemand die App benutzt, steht dort noch die alte Uhrzeit, und der
   gerechnete Auslöser greift 30 Minuten danach. Sobald jemand die App öffnet,
   wird der Wert unbekannt, und dann trägt der gemeldete Zähler. Mit nur einem
   von beiden entsteht je nach Tagesverlauf eine Lücke.
2. **Das „Achtung." am Satzanfang ist kein Füllwort.** Google-Cast-Geräte
   brauchen ein bis zwei Sekunden Verbindungsaufbau und schneiden so lange den
   Anfang ab. Ohne das Wort davor geht genau der Medikamentenname verloren.
3. **Die beiden `wait_template`** sorgen dafür, dass die Lautstärke erst
   zurückgestellt wird, wenn die Ansage durch ist — sonst käme sie mitten im
   Satz zurück.
4. **Höchstens drei Ansagen.** Wenn eine Gabe gegeben wurde, das iPhone aber
   gerade nicht senden konnte, weiß Home Assistant nichts davon und würde sonst
   den ganzen Abend reden. Nach dreimal ist Schluss.
5. **Das Zeitfenster.** Eine Ansage um drei Uhr nachts hilft niemandem und
   weckt das Kind.

## 2. Die Karte fürs iPad

```yaml
type: vertical-stack
cards:
  - type: conditional
    conditions:
      - entity: sensor.dosicrew_uberfallige_gaben
        state_not: "0"
    card:
      type: markdown
      content: >
        ## ⚠️ {{ states('sensor.dosicrew_nachstes_medikament') }}
        ist überfällig
      card_mod:
        style: "ha-card { background: #8B2E20; color: white; }"
  - type: entities
    title: Medikamente
    entities:
      - entity: sensor.dosicrew_offene_gaben
        name: Offen heute
      - entity: sensor.dosicrew_nachste_gabe
        name: Nächste Gabe
      - entity: sensor.dosicrew_nachstes_medikament
        name: Was
```

`card_mod` ist eine HACS-Erweiterung. **Installier sie nicht extra.** Prüf, ob
sie schon da ist; wenn nicht, lass den `card_mod`-Block weg. Die Karte
erscheint dann ohne roten Hintergrund, aber immer noch nur im Ernstfall — das
ist der größere Teil der Wirkung.

## Was nicht gemacht werden soll

- **Keine Ansage über das iPad.** Safari blockiert Tonausgabe ohne Berührung
  des Bildschirms, und nach jedem Schlafmodus ist sie wieder gesperrt. Browser
  Mod braucht es dafür nicht; das iPad ist die Anzeige, der Google-Lautsprecher
  die Stimme.
- **Nichts an der Automatisierung `DosiCrew empfangen` ändern.** Die darf
  weiterhin ausschließlich das Ereignis `dosicrew_update` auslösen und nichts
  schalten. Daran hängt die ganze Begründung, warum der Webhook aus dem
  Internet erreichbar sein darf: Wer die ID hätte, kann dann nur falsche Zahlen
  auf dem Dashboard erzeugen. Alles Schaltende hängt an den **Sensoren**, nie
  am Webhook.
- **Keine weiteren HACS-Integrationen installieren** (Chime TTS, Browser Mod,
  card_mod). Wenn du meinst, etwas davon wäre nötig, sag es mir, statt es zu
  tun.
- **Home Assistant nicht neu starten** ohne Rückfrage. Automatisierungen neu
  laden genügt.

## Prüfen

1. `ha core check` vor dem Neuladen.
2. Die Automatisierung einmal von Hand ausführen (*Entwicklerwerkzeuge →
   Automatisierungen → Ausführen*). Das überspringt Auslöser und Bedingung und
   spricht sofort. Kommt nichts, liegt es an Lautsprecher oder TTS-Entität,
   nicht an der Logik.
3. Nachsehen, ob die Lautstärke hinterher wieder auf dem alten Wert steht.
4. Die Karte auf dem iPad ansehen — und prüfen, ob der Zeitstempel dort in
   Ortszeit erscheint und nicht in UTC.

Sag mir am Ende: welche Entitäts-IDs du eingesetzt hast, ob die Ansage zu hören
war, ob die Lautstärke zurückgestellt wurde, ob `card_mod` vorhanden ist, und
ob du irgendwo vom Entwurf abweichen musstest.
