# Zwei Nachbesserungen am DosiCrew-Empfang

Beides klein, beides aus dem Betrieb gelernt. Der Empfang, die Sensoren, die
Ansage und die Karte laufen und bleiben im Übrigen unverändert.

## 1. Eine Toleranz beim Vergleich von `sent_at`

Eingebaut ist: Kommt ein Stand mit älterem `sent_at` als der zuletzt
verarbeitete, wird er verworfen. Der Gedanke ist richtig — eine Nachricht, die
sich überholt hat, soll den neueren Stand nicht zurückdrehen.

Nur laufen die Uhren der beiden iPhones unabhängig voneinander. Geht eines ein
paar Sekunden nach, können seine Nachrichten in einem Wettlauf stillschweigend
verworfen werden, obwohl sie den frischeren Sachverhalt tragen. Das heilt sich
von selbst, weil beide Telefone denselben Stand aus iCloud berechnen und die
nächste Nachricht es richtigstellt — aber bis dahin zeigt das Display das
Falsche, und niemand merkt warum.

**Änderung:** Nur verwerfen, wenn `sent_at` **mehr als zwei Minuten** älter ist
als der gespeicherte Wert. Alles innerhalb dieser Spanne wird angenommen.

Der Schutz gegen wirklich veraltete Nachrichten bleibt damit bestehen; nur die
Sekunden Uhrdifferenz zwischen zwei Telefonen fallen nicht mehr darunter.

## 2. Eine Zeile auf der Karte, die das Alter des Standes nennt

Beim Einrichten ist es einmal passiert: Test-Aufrufe haben die echten Werte
überschrieben, und das Wanddisplay zeigte „nichts mehr heute", obwohl um 17 Uhr
eine Gabe fällig war. Die Anzeige war falsch und sah dabei völlig normal aus.

Das lässt sich nicht verhindern, aber sichtbar machen. Die App sendet nur,
wenn jemand sie benutzt — eine Anzeige, die ihr eigenes Alter zugibt, ist etwas
grundlegend anderes als eine, die immer gleich aussieht.

**Änderung:** Eine Zeile oben auf die Karte, die sagt, wann der letzte Stand
hereinkam, und die deutlich wird, wenn er alt ist:

```yaml
  - type: markdown
    content: >
      {% set t = state_attr('automation.dosicrew_empfangen','last_triggered') %}
      {%- if t %}
      Stand: {{ as_local(t).strftime('%H:%M') }}
      {%- if (now() - t).total_seconds() > 10800 %} — über drei Stunden alt{% endif %}
      {%- else %}
      Noch keine Nachricht von der App
      {%- endif %}
```

Die drei Stunden sind ein Vorschlag. Wenn sich im Betrieb zeigt, dass tagsüber
ohnehin alle zwei Stunden etwas hereinkommt, darf die Schwelle enger werden.

Pass die Formatierung an, falls ein Filter bei dir anders heißt — der Inhalt
ist: Uhrzeit des letzten Empfangs, ein Zusatz wenn alt, und ein eigener Text,
solange noch gar nichts kam.

## Was nicht angefasst werden soll

- Die Automatisierung `DosiCrew empfangen` löst weiterhin **nur** das Ereignis
  `dosicrew_update` aus und schaltet nichts. Daran hängt die Begründung, warum
  der Webhook aus dem Internet erreichbar sein darf.
- Die vier Sensoren, die Ansage und die Integration `dosicrew` bleiben, wie sie
  sind.
- Keine HACS-Erweiterung installieren. Ohne `card_mod` bleibt die Karte
  schlicht, das genügt.
- Ein Neustart ist nicht nötig; Automatisierungen und Vorlagen neu laden reicht,
  die Karte ist ohnehin nur eine Dashboard-Änderung.

## Prüfen

1. `ha core check`, dann neu laden.
2. Die Karte ansehen: Steht dort eine Uhrzeit, und stimmt sie mit
   `last_triggered` der Empfangsautomatisierung überein?
3. Für die Toleranz: zwei Aufrufe kurz hintereinander schicken, den zweiten mit
   einem `sent_at`, das eine Minute **vor** dem ersten liegt. Er muss jetzt
   angenommen werden. Mit zehn Minuten Rückdatierung muss er weiterhin
   verworfen werden.
4. **Danach die App einmal öffnen**, damit wieder ein echter Stand auf dem
   Display steht. Nie mit einem Testwert enden — genau das war die Panne.

Sag mir am Ende: ob die Karte die Uhrzeit zeigt, wie die beiden Toleranztests
ausgegangen sind, und ob am Ende wieder echte Werte zu sehen waren.
