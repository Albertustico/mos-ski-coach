# Gewichtung des Alto:IQ je Fahrstil

Version `alto-iq.best8.4`, Verträge in `ScoreContract.swift`. Eigene Formel, keine Carv-Formel. Nicht auf Schnee geprüft.

| Stil (vom Schwung geschätzt) | Vertrag | Balance | Edging | Rotary | Rhythm |
|---|---|---|---|---|---|
| Kurz | `short.1` | 30 | 25 | 30 | 15 |
| Mittel, lang, gerutscht, einzelner Schwung | `standard.1` | 30 | 30 | 25 | 15 |

`standard.1` sind die Gewichte aller früheren Versionen. Ohne klaren Stil gibt es keinen Alto:IQ (wie bisher), der Bereich zwischen kurz und lang ist "Medium" und zählt mit `standard.1`.

## Belege
- **Kurz: mehr Rotary, weniger Edging.** Der Deutsche Skilehrerverband ordnet kurzen Kurven ("S") Drehbewegungen und mittleren ("M") Kantbewegungen zu ([Fahrphilosophie 2023](https://skilehrerverband.de/wp-content/uploads/2024/04/Forum-Profi-Schule-2023_Fahrphilosophie.pdf), Prüfungsaufgabe Motorik, Level 1 und 2). PSIA-RM verlangt bei kurzen Schwüngen, dass das Drehen aus den Beinen kommt ([IDP Skiing, November 2025](https://www.psia-rm.org/download/resources/alpine-documents/IDP-Skiing-Updated-November-2025.pdf)). Rotary misst davon nur, ob sich beide Schuhe gemeinsam und ruhig drehen, nicht die Trennung von Bein und Oberkörper.
- **Annahme:** die Größe der Verschiebung (5 von 100 Punkten). Keine Quelle nennt Zahlen.
- **Rhythmus bleibt bei 15.** PSIA-RM nennt bei kurzen Schwüngen ausdrücklich gleichmäßigen Rhythmus. 40 % des Teilwerts belohnen aber einen schnellen Kantenwechsel, und das soll in keinem Stil mehr zählen als bisher.
- **Mittel und lang:** Die Quellen betonen das Kanten. Der Teilwert enthält Kantwinkel (25 von 100) und Belastung in g, darum steigt sein Gewicht nicht.
- **Gerutscht:** Schuh-Sensoren erkennen gerutschte Schwünge schlechter (Trefferquote 0,83 gegen 0,99 bei geschnittenen, [Martínez u. a.](https://pmc.ncbi.nlm.nih.gov/articles/PMC7739568)). Kein Beleg für eigene Gewichte.
- **Buckel und Tiefschnee:** keine eigene Gewichtung. Zwei Schuh-Sensoren erkennen beides nicht sicher, und eine vergleichbare Studie mit Schuh-Sensoren hat beides nicht geprüft ([Snyder u. a. 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8199039)). Die Wahl im Training ändert den Alto:IQ nicht.
- Dieselbe Studie zeigt die Grenze solcher Werte: Der Laufwert hing mit der bewerteten Dynamik zusammen (r = 0,71), mit der Gesamtqualität nicht gesichert (r = 0,59, p = 0,12).

Die beiden PDF-Dokumente wurden über einen Textauszug gelesen, dessen Spalten bei PSIA-RM durcheinander waren.

## Regeln
- Kein Vertrag gewichtet Edging über 30 oder Rhythm über 15.
- Der Stil steht vor dem Wert fest. Es wird nie mit mehreren Gewichtungen gerechnet, um die beste zu nehmen: Die gemeinsamen Standardgewichte bestimmen wie bisher, in welchem Stil der Lauf zählt, danach konkurrieren nur Fenster dieses Stils.
- Gespeicherte Läufe behalten Wert und Version. Verglichen wird nur bei gleicher Version und gleichem Stil (`scoreGroup`, `ScoreContext`).
- Segmentwerte sind kein Alto:IQ, sie brauchen nur drei Schwünge.

- Hangneigung zählt nie. Bis `best8.3` hoben Hänge über 15° Edging und Rotary leicht an (höchstens 4 % des Abstands zu 100), `best8.4` lässt das weg. Auf Eis, weichem und unebenem Schnee bleiben 8 %. Die Neigung wird weiter als Kontext angezeigt.

## Segmente, Bestwert und Trophäen
- Segmente neuer Läufe nutzen dieselben Verträge. Segmentwerte sind nicht gespeichert, sie werden aus den Schwüngen berechnet. Läufe vor `best8.3` werden darum weiter mit den damaligen Gewichten (`Discipline.weights`) gerechnet und tragen `scale = segment.1`. Sonst besteht `scale` aus Scoreversion und Vertrag, damit auch `best8.3` und `best8.4` getrennt bleiben.
- `comparable` lässt je Stil nur die Skala des neuesten Segments zu. `bestLikeNewest` nimmt den besten Wert im zuletzt gefahrenen Stil. Stile stehen nebeneinander, nie in einer Rangfolge.
- Bester Alto:IQ (Ansage, Coach, Bestenliste): nur Stil und Version des letzten gewerteten Laufs.
- Trophäen: ein einzelner Lauf mit gültigem Alto:IQ der aktuellen Version genügt, gleich in welchem Stil. Verdiente bleiben.
- Freunde: Eine geteilte Datei trägt Stil und Version des Werts. Einen Platz gibt es nur bei gleichem Stil und gleicher Version, ältere Dateien bleiben lesbar und ohne Platz.

## Erklärung neben dem Wert
`ScoreExplanation` bestimmt für die Detailansicht, aus welchen Schwüngen die Werte neben dem Alto:IQ stammen.
- Sowohl "Control, Intensity, Line" als auch "Score parts" zeigen die 8 Schwünge des Alto:IQ. Passen Zeiten oder Teilwerte der gespeicherten Schwünge nicht mehr zum Wert, erscheinen alle Schwünge des Laufs und die Ansicht sagt das. Die Diagramme hinter den Zeilen zeigen weiter den ganzen Lauf.
- Punkte je Teil gibt es nur für die aktuelle Version, direkt aus dem Vertrag. Einzelne Messwerte und die Gruppen Control, Intensity und Line bekommen keine Punkte.
- Jede Zeile nennt ihre Rolle (`ScoreRole`) und wie viele der Schwünge den Wert haben. Edging: Kantwinkel, Early Edging, Turn Shape. Rotary: Parallel, Edging Similarity. Rhythm: Transition Speed. Alles andere zählt nicht selbst.
- "Usual" ist der Median aus mindestens 5 anderen eigenen Läufen mit gleichem Stil, Untergrund, Schnee und gleicher Version, unter den letzten 20 mit gleichem Stil und gleicher Version. Kein Ziel, kein Vergleich mit anderen, keine Angabe für Kantwinkel und Schwungdauer.
