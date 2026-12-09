# Sophos: den zweiten Pfad `/api/dosicrew/*` durchlassen

Auf meiner Sophos veröffentliche ich Home Assistant über **Web Server
Protection** unter `https://ha.reichenbach.es`. Der Webhook-Pfad
`/api/webhook/*` läuft bereits durch — **ohne dass dafür eine Regel
freigestellt werden musste**, die Schutzrichtlinie `HomeAssistant` hat ihn in
Filterstufe 1 anstandslos passieren lassen.

Jetzt kommt ein zweiter Pfad dazu, und der ist anders gebaut.

## Die beiden Anfragen, um die es geht

```
GET  https://ha.reichenbach.es/api/dosicrew/commands
     Authorization: Bearer <etwa 180 Zeichen, JSON Web Token>
     → Antwort: application/json, {"commands":[…]}

POST https://ha.reichenbach.es/api/dosicrew/commands/ack
     Authorization: Bearer <dasselbe Token>
     Content-Type: application/json
     Rumpf: {"ids":["c-3f9a…"]}
     → Antwort: application/json, {"removed":1}
```

Drei Unterschiede zum Webhook, und jeder davon ist ein möglicher Stolperstein:

1. **Ein sehr langer `Authorization`-Header.** Regelsätze haben Obergrenzen für
   Headerlängen und schlagen bei langen zufälligen Zeichenketten gern an.
2. **Ein GET, der Daten zurückgibt.** Beim Webhook floss alles nur hinein.
   Prüfungen, die *Antworten* umschreiben oder filtern, fallen hier zum ersten
   Mal ins Gewicht.
3. **Ein POST mit JSON-Rumpf** auf einem Pfad, der auf `/ack` endet.

## Der Test, der ohne Geheimnis auskommt

Das Token ist ein Zugangsmittel und soll nicht durch mehrere Hände gehen. Es
wird für diesen Test auch nicht gebraucht:

**Home Assistant antwortet auf eine Anfrage ohne gültiges Token mit `401`.**
Ein `401` ist also der Beweis, dass die Anfrage *durch die WAF gekommen* ist —
sie hat Home Assistant erreicht, und erst das hat sie abgelehnt. Ein `403`
dagegen kommt mit hoher Wahrscheinlichkeit von der Sophos.

```bash
# Erwartet: 401 von Home Assistant
curl -i https://ha.reichenbach.es/api/dosicrew/commands \
  -H "Authorization: Bearer $(head -c 180 /dev/urandom | base64 | tr -d '\n' | head -c 180)"

# Erwartet: ebenfalls 401
curl -i -X POST https://ha.reichenbach.es/api/dosicrew/commands/ack \
  -H "Authorization: Bearer $(head -c 180 /dev/urandom | base64 | tr -d '\n' | head -c 180)" \
  -H 'Content-Type: application/json' \
  -d '{"ids":["c-test"]}'
```

Das Zufallstoken in der passenden Länge ist Absicht: Es löst dieselben
Längen- und Entropieregeln aus wie das echte.

**Beides bitte von außen prüfen**, nicht aus dem LAN heraus — sonst testest du
an der WAF vorbei. Über die öffentliche IP per Hairpin geht auch, das hatten
wir beim Webhook schon so gemacht.

## Wenn ein 403 kommt

Dann derselbe Arbeitsgang wie beim letzten Mal, mit einer wichtigen
Einschränkung:

- Im **Reverse-Proxy-Protokoll** den Eintrag suchen, dort steht die **Rule ID**.
- **Vorsicht: Die Schutzrichtlinie `HomeAssistant` gilt auch für die
  Lupus-Regeln.** Eine dort freigestellte Rule ID schwächt also die
  Alarmanlage mit. Deshalb in dieser Reihenfolge vorgehen:
  1. Zuerst versuchen, die Ausnahme **auf den Pfad zu begrenzen** —
     `/api/dosicrew/*` —, statt eine Regel für die ganze Richtlinie
     abzuschalten.
  2. Geht das nicht, melde mir die Rule ID und was sie prüft, **bevor** du sie
     freistellst. Dann entscheide ich, ob mir das den Pfad wert ist.
- Ausnahmepfade unterscheiden Groß- und Kleinschreibung; der Pfad ist
  kleingeschrieben.

In Regel #7 stehen bisher Ausnahmen für `/auth/*` und
`/api/hassio_ingress/*` — da kommt `/api/dosicrew/*` sinngemäß dazu, falls es
nötig wird.

## Was nicht gemacht werden soll

- **Keinen zusätzlichen Port öffnen**, keine neue Weiterleitung.
- **Die WAF nicht global abschalten**, keine Schutzrichtlinie auf „keine
  Prüfung" stellen.
- **TLS nicht lockern.**
- **Keine Authentifizierung im Reverse Proxy** vor diesen Pfad legen. Die
  Anmeldung macht Home Assistant selbst über das Token; eine zweite davor
  könnte eine App nicht bedienen.
- Nichts an anderen veröffentlichten Servern ändern, Lupus eingeschlossen.
- Wenn das Ziel nur mit einer dieser Maßnahmen erreichbar wäre: nicht tun,
  sondern mir sagen, woran es liegt.

## Rückmeldung

Sag mir: welchen Statuscode die beiden Aufrufe von außen liefern, ob du etwas
ändern musstest, und falls ja — welche Rule IDs betroffen waren, was sie
prüfen, und ob die Ausnahme auf den Pfad begrenzt werden konnte oder für die
ganze Richtlinie gilt.
