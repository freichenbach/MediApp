# Eine kleine DosiCrew-Integration für Home Assistant

Heute geht die Verbindung nur in eine Richtung: Die iPhone-App schickt per
Webhook den heutigen Medikamentenplan, die Automatisierung `DosiCrew empfangen`
löst daraus das Ereignis `dosicrew_update` aus, und vier Sensoren leben davon.

Jetzt soll der Rückweg dazukommen: **am Wanddisplay eine Gabe abhaken, und die
App trägt sie ein.**

Die App kann nicht von außen beschrieben werden — iOS lässt keine App lauschen,
während sie geschlossen ist. Deshalb **parkt** Home Assistant, was abgehakt
wurde, und die App holt es ab, wenn sie ohnehin wach ist: nach jedem Senden,
also beim Abhaken auf dem iPhone, beim Öffnen und bei einer Änderung vom
anderen iPhone. Die App-Seite ist fertig und wartet auf die Gegenseite.

## Was zu bauen ist

Eine eigene Integration unter `/config/custom_components/dosicrew/` mit drei
Aufgaben:

1. dem Ereignis `dosicrew_update` zuhören und den letzten Stand merken
2. daraus eine **Aufgabenliste** (`todo`-Entität) mit den heute offenen Gaben
   bauen
3. ein abgehaktes Element in eine **Warteschlange** legen und diese über zwei
   HTTP-Endpunkte bereitstellen

## Die Nachricht, aus der die Liste entsteht

Das Ereignis `dosicrew_update` trägt `sent_at` und `children`. Je Kind:

```json
{
  "name": "Tanok",
  "open": 1, "given": 1, "skipped": 0, "refused": 0, "overdue": 0,
  "next": { "medication": "Lamotrigin", "amount": "100 mg", "at": "2026-12-09T16:00:00Z" },
  "today": [
    { "medication": "Lamotrigin",
      "medication_id": "3F2504E0-4F89-41D3-9A0C-0305E82C3301",
      "at": "2026-12-09T06:00:00Z",
      "amount": "125 mg", "state": "given", "by": "Frank" },
    { "medication": "Lamotrigin",
      "medication_id": "3F2504E0-4F89-41D3-9A0C-0305E82C3301",
      "at": "2026-12-09T16:00:00Z",
      "amount": "100 mg", "state": "open" }
  ]
}
```

- `medication_id` ist **neu** und steht ab der aktuellen App-Fassung in jeder
  Gabe. Genau damit wird der Rückweg eindeutig.
- `state` ist `open`, `given`, `skipped`, `refused` oder `extra`.
- `next` und `by` **fehlen ganz**, wenn es sie nicht gibt — sie sind dann nicht
  `null`, der Schlüssel ist weg. Mit `.get(...)` zugreifen.

## 1. Die Aufgabenliste

Eine `todo`-Entität, etwa „DosiCrew offene Gaben".

- **Ein Eintrag je Gabe mit `state: "open"`** aus `today`, über alle Kinder.
- **`uid` stabil** aus `medication_id` und `at` bilden, zum Beispiel
  `f"{medication_id}@{at}"`. Das ist wichtig: Die App sendet denselben Stand
  mehrmals am Tag, und ohne stabile `uid` entstünde jedes Mal ein neuer
  Eintrag.
- **Text** zum Lesen aus zwei Metern Entfernung, etwa
  `"Lamotrigin 100 mg · 17:00"`. Den Namen des Kindes voranstellen, sobald
  `children` mehr als einen Eintrag hat.
- **Fälligkeit** aus `at` setzen, in Ortszeit.
- Unterstützt werden soll nur das **Abhaken** (`UPDATE_TODO_ITEM`), nicht
  Anlegen oder Löschen von Hand. Die Liste gehört der App.
- Nach dem Abhaken soll der Eintrag **als erledigt stehen bleiben**, bis die
  App den nächsten Stand schickt — dann ist die Gabe dort nicht mehr `open` und
  der Eintrag verschwindet von selbst. Merk dir die abgehakten `uid`s dafür
  lokal.

## 2. Die Warteschlange

Wird ein Eintrag abgehakt, entsteht ein Auftrag:

```json
{ "id": "<eigene, eindeutige Kennung>",
  "medication_id": "3F2504E0-4F89-41D3-9A0C-0305E82C3301",
  "scheduled_at": "2026-12-09T16:00:00Z",
  "given_at": "2026-12-09T16:40:00Z",
  "by": "Wanddisplay" }
```

- `scheduled_at` ist das `at` des Eintrags, unverändert durchgereicht.
- `given_at` ist der Moment des Abhakens. Die App trägt die Gabe damit zur
  richtigen Zeit ein; ohne das Feld würde sie `scheduled_at` nehmen.
- `by` nach Möglichkeit der Name des Home-Assistant-Benutzers, der abgehakt
  hat, sonst ein fester Text. Er landet im Protokoll als „gegeben von".
- **Zweimal Abhaken darf nicht zwei Aufträge erzeugen.** Vor dem Anlegen
  prüfen, ob für dieselbe `uid` schon einer wartet.
- **Die Warteschlange muss einen Neustart überleben.** Nimm dafür
  `homeassistant.helpers.storage.Store`. Ein verlorener Auftrag ist eine
  verlorene Gabe im Protokoll.
- **Nach sieben Tagen** einen nicht abgeholten Auftrag verwerfen und das
  protokollieren. So lange holt die App ihn nicht ab, wenn sie niemand öffnet —
  und ein drei Wochen alter Auftrag gehört nicht mehr eingetragen.

## 3. Die beiden Endpunkte

Zwei `HomeAssistantView`, beide mit **`requires_auth = True`** (die Vorgabe —
bitte nicht ausschalten). Die App schickt ein langlebiges Zugriffstoken im
`Authorization: Bearer`-Header.

```
GET  /api/dosicrew/commands        →  {"commands": [ … ]}
POST /api/dosicrew/commands/ack    ←  {"ids": ["c-1", "c-2"]}
```

`ack` entfernt die genannten Aufträge und antwortet mit 200. Unbekannte
Kennungen sind kein Fehler.

### Zwei Formatfallen, die sonst einen Abend kosten

**Keine Sekundenbruchteile in den Zeitstempeln.** Die App liest ISO 8601 streng
nach `withInternetDateTime` — `2026-12-09T16:04:00Z` wird gelesen,
`2026-12-09T16:04:00.123456+00:00` nicht. Pythons `datetime.isoformat()` hängt
die Mikrosekunden standardmäßig an. Also vorher `replace(microsecond=0)`.

**Schlüssel in snake_case**, genau wie oben geschrieben. Die App liest
`medication_id`, `scheduled_at`, `given_at`, `by`, `id`. `medication_id` wird
unverändert durchgereicht, so wie es ankam.

## Was nicht gemacht werden soll

- **Die Automatisierung `DosiCrew empfangen` und die vier Sensoren bleiben, wie
  sie sind.** Die Integration hört nur demselben Ereignis zu. Alles Bestehende
  soll weiterlaufen, auch während gebaut wird.
- **`requires_auth` nicht abschalten.** Ohne Anmeldung wäre das eine Schnittstelle
  aus dem Internet, über die jeder Gaben ins Protokoll eines Kindes schreiben
  kann.
- **Keine HACS-Integration installieren**, nichts nachladen. Nur, was Home
  Assistant mitbringt.
- Die Integration soll **nichts schalten** — kein Licht, keine Ansage. Sie führt
  eine Liste und eine Warteschlange, mehr nicht.

## Einrichtung und Neustart

Eine neue eigene Integration braucht einen **Neustart** von Home Assistant,
Neuladen genügt nicht. Das ist hier in Ordnung — sag mir aber vorher Bescheid,
damit ich weiß, warum die Anlage kurz weg ist.

Ein minimaler Config-Flow ohne Eingabefelder reicht; die Integration wird
danach über *Einstellungen → Geräte & Dienste → Integration hinzufügen*
angelegt.

## Prüfen, in dieser Reihenfolge

1. `ha core check`, dann Neustart, dann die Integration hinzufügen.
2. Auf dem iPhone die App einmal öffnen, damit ein frischer Stand ankommt.
   Dann: Steht in der Aufgabenliste je offene Gabe ein Eintrag mit Text und
   Uhrzeit?
3. Einen Eintrag in der Oberfläche abhaken.
4. Mit einem langlebigen Token von innen prüfen:
   ```bash
   curl -s -H 'Authorization: Bearer <token>' \
     https://ha.reichenbach.es/api/dosicrew/commands
   ```
   Erwartet: genau ein Auftrag, mit `medication_id`, `scheduled_at`, `given_at`
   — und **ohne Sekundenbruchteile**.
5. Denselben Aufruf **von außen** wiederholen. Der Pfad `/api/dosicrew/*` geht
   neu durch die Web Server Protection der Sophos. Kommt ein 403, ist es die
   WAF und nicht Home Assistant; dann sag mir das, ich lasse es dort
   freistellen.
6. Erst danach die App öffnen. Die Gabe muss dort eingetragen sein, die
   Warteschlange leer und der Eintrag aus der Aufgabenliste verschwunden.

Sag mir am Ende: die Entitäts-ID der Aufgabenliste, ob beide Endpunkte von
innen und von außen antworten, wie ein Auftrag im JSON aussah, wo die
Warteschlange gespeichert wird — und ob du irgendwo vom Entwurf abweichen
musstest.
