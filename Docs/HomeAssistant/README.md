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
| [5](5-sophos-integration-freistellen.md) | Sophos | Den Pfad `/api/dosicrew/*` durchlassen — anders gebaut als der Webhook |
| [6](6-zwei-nachbesserungen.md) | Home Assistant | Uhren-Toleranz beim Stand, und eine Karte, die ihr eigenes Alter nennt |
| [7](7-zuletzt-abgeholt.md) | Home Assistant | Sichtbar machen, wann die App zuletzt abgeholt hat |
| [8](8-geplante-gaben-nutzen.md) | Home Assistant | Den vorausgeschickten Plan nutzen, damit die Morgengabe angesagt wird |

Die Reihenfolge ist keine Formsache: Steht der Weg durch die Firewall nicht
fest, sieht jeder spätere Fehler wie ein Fehler in Home Assistant aus.

Text 5 gehört zu Text 4 und kann parallel laufen: Der eine baut die
Schnittstelle, der andere macht den Weg dorthin frei.

Was hier **nicht** steht und auch nicht hierher gehört: die Webhook-ID und das
Zugriffstoken. Beide sind Geheimnisse und leben in `secrets.yaml` auf dem Pi
beziehungsweise im Schlüsselbund des iPhones.
