# Was in Home Assistant und an der Firewall einzurichten ist

Die vier Texte hier sind zum Weitergeben an einen Chat gedacht, der Zugriff auf
das jeweilige System hat — nicht zum Selberlesen, obwohl sie auch das
aushalten. Sie liegen im Repository, weil sie sonst in einem
Arbeitsverzeichnis verschwinden, das beim nächsten Aufräumen gelöscht wird.

In dieser Reihenfolge:

| | Für | Worum es geht |
|---|---|---|
| [1](1-sophos-webhook-freistellen.md) | Sophos | Den Pfad `/api/webhook/*` durch die Web Server Protection lassen |
| [2](2-empfang-einrichten.md) | Home Assistant | Webhook annehmen, vier Sensoren daraus bauen |
| [3](3-ansage-und-karte.md) | Home Assistant | Ansage auf dem Google-Lautsprecher, Karte fürs Wanddisplay |
| [4](4-integration-mit-rueckweg.md) | Home Assistant | Aufgabenliste und Warteschlange, damit am Display abgehakt werden kann |

Die Reihenfolge ist keine Formsache: Steht der Weg durch die Firewall nicht
fest, sieht jeder spätere Fehler wie ein Fehler in Home Assistant aus.

**Für Schritt 4 fehlt die Firewall-Seite noch.** Der neue Pfad
`/api/dosicrew/*` ist noch nicht freigestellt; dafür lässt sich Text 1
sinngemäß wiederverwenden, mit dem neuen Pfad und dem Unterschied, dass dieser
Endpunkt eine Anmeldung per Token verlangt.

Was hier **nicht** steht und auch nicht hierher gehört: die Webhook-ID und das
Zugriffstoken. Beide sind Geheimnisse und leben in `secrets.yaml` auf dem Pi
beziehungsweise im Schlüsselbund des iPhones.
