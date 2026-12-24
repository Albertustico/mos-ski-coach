# Gewichtung des Alto:IQ je Fahrstil

Version `alto-iq.best8.8`, Verträge in `ScoreContract.swift`. Eigene Formel, keine Carv-Formel. Nicht auf Schnee geprüft.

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

## Das Fenster misst nur sich selbst (`best8.5`)
- Bis `best8.4` war der Rhythmus eines Laufs der Mittelwert der Schwungwerte, und jeder Schwung wurde mit den bis zu 5 Schwüngen **davor** verglichen. Dieselben 8 Schwünge bekamen dadurch einen anderen Wert, je nachdem was vorher war. Wer eine Abfahrt teilte, neu startete oder Schwünge verlor, konnte bis zu 4,7 Punkte gewinnen (Nachrechnung mit zufälligen Läufen: in 9 bis 22 % der Läufe ein Vorteil).
- Seit `best8.5` vergleicht `TurnQuality.window` die 8 Schwünge nur untereinander, mit ihrer eigenen mittleren Dauer. Formel, Gewichte und Auswahl sind gleich geblieben. Gespeicherte Läufe behalten Wert und Version, die Erklärung rechnet sie mit der alten Regel nach (`AltoScore.quality(of:version:)`).
- `ScoreFairnessTests` prüft: Aufteilen, Stoppen und fehlende Schwünge ergeben nie einen höheren Wert als die ganze Abfahrt.
- Ein Teil einer Abfahrt kann einen Wert haben, wenn die ganze keinen hat (95-%-Regel der Datenqualität). Der Wert dieser Schwünge ist derselbe.

## Ohne die Erschütterung des Skis (`best8.6`)
- Ein Ski auf Schnee schüttelt den Schuh mit 0,5 bis 1 g und 30 bis 60 °/s, stärker als der Schwung selbst. Bis `best8.5` ging das ungefiltert in Parallelität, seitliche Ruhe und Wechsel der Richtung ein, also in Rotary, dazu schwächer in Balance und Edging. Auf echten Aufnahmen mit zwei Sensoren am selben Ski, die immer parallel sind, kamen 63 bis 77 von 100 heraus. In Fahrten ohne Erschütterung (die alten Tests) fiel das nicht auf.
- Seit `best8.6` läuft alles, was für eine Bewegung des Fahrers steht, durch zwei Tiefpässe von 3 Hz (`BootSmoother`). Ohne Erschütterung ändert das die Werte im Median um 0,1 Punkte Parallelität und 0 Punkte Alto:IQ.
- Seitliche Unruhe (`lateralJerk`) zählt nur noch, was nicht zum Schwung selbst gehört. Vorher galt jeder kurze Schwung als unruhig, weil die Kraft in ihm schneller wächst und vergeht.
- Der Fahrstil hängt nicht mehr an der Stärke der Erschütterung. Vorher war auf Schnee fast jeder Schwung "skidded".
- Neu gewertet werden Schwünge von 6 bis 10 s, A-Stellung und Schneepflug. Vorher galten sie als verloren oder als schiefer Sensor. Bewegungen ohne Richtungsänderung (Schlittschuhschritt, Beine im Lift) zählen nicht mehr als Schwung.
- Formeln, Gewichte und die Auswahl der acht Schwünge sind gleich geblieben. Gemessen mit `tools/bench/turns`, nicht auf Schnee mit den eigenen Sensoren geprüft.

## Karte und Lücken ändern keinen Messwert (`best8.7`)
- Bis `best8.6` wurde auf bekannten Pisten eine aus Karte, Kurs und Barometer geschätzte Querneigung vom Winkel der Schuhe abgezogen. In den simulierten Fahrten mit bekannter Wahrheit machte das den Kantenwinkel selbst mit einer fehlerfreien Karte ungenauer (`tools/bench/turns`, `ALTO_BENCH_PISTE`). Dieselben Schwünge bekamen außerdem je nach Karte und GPS andere Werte. Seit `best8.7` zählt nur die Neigung des Schuhs gegen die Schwerkraft. Die Steilheit bleibt eine Angabe zum Untergrund.
- Der Rhythmus eines einzelnen Schwungs und `consistency` vergleichen nur noch mit den höchstens fünf Schwüngen, die lückenlos, gewertet und in passendem Stil direkt davor liegen (`AltoScore.row`). Nach einem verworfenen Schwung oder einer Lücke beginnt der Vergleich neu. Ohne Vergleich und ohne Zeit des Kantenwechsels ist der Rhythmus unbekannt (`rhythmKnown == false`): Die 50 wird weder angezeigt noch gemittelt noch als Fehlversuch gezählt.
- Auswahl, Formel, Gewichte und das Fenster der acht Schwünge sind gleich geblieben. Ohne Karte ändert sich kein Alto:IQ.

## Pflugverdacht an den Kanten erkannt (`best8.8`)
- Bis `best8.7` galt ein Schwung als Pflug, wenn sich die Schuhe verschieden schnell drehten. In einem gleichmäßigen Pflug tun sie das aber nicht. In den simulierten Fahrten fand die Regel 2 von 34 Pflugschwüngen, verdächtigte aber 9 von 45 gerutschten Schwüngen mit genau parallelen Ski und zog ihnen 15 Punkte in Rotary ab.
- Seit `best8.8` ist es ein Pflugverdacht, wenn beide Schuhe die meiste Zeit des Schwungs auf ihren Innenkanten stehen (`TurnQuality.standsOnInsideEdges`, Grenzen `aFrameDiff` und 30° wie bisher). Derselbe Unterschied heißt dann nicht zusätzlich A-Stellung, der Abzug fällt nur einmal an. Gewichte, Formel und Auswahl sind gleich geblieben.
- "Parallel Skis" vergleicht, wie ähnlich sich beide Schuhe drehen und kippen. Der Winkel zwischen den Ski ist nicht messbar: Es gibt keinen Kompass, und kein Sensor sitzt am Ski. Ski, die immer gleich weit zueinander zeigen, können unbemerkt bleiben.
- Der Pflug bekommt keinen eigenen Stil und keinen Alto:IQ. Die Teilwerte sind für ihn nicht gemacht: In der Simulation lägen Pflugschwünge damit über gerutschten parallelen.

## Warum sich ein Wert ändert
- Verglichen wird nur bei gleicher Version, gleichem Stil, gleicher Gewichtung und gleichem Untergrund (`ScoreContext`). Mittlere Schwünge sind ein eigener Stil mit eigenem Bestwert, außer im Training: dort zählen sie zum gewählten Stil.
- Ein Punkt eines Bereichs ist 1,6 × Gewicht wert. Daraus nennt `LiftReview.reason` den Bereich, der am meisten gab, und den, der am meisten kostete: "9 points down. Rhythm cost 8 points. Rotary added 1 point." Kleinere Beiträge bleiben ungenannt, die Summe muss darum nicht aufgehen.
- Dazu kommt genau ein Thema: der schwächste Bereich unter 85, mit Messwert, Rat und Übung. Sind alle gut, gibt es keine Korrektur.
- Liegt ein anderer Bereich weniger als 2 Punkte unter dem gewählten oder bisherigen Thema, ist die Reihenfolge nicht klar und das Thema bleibt. Die 2 Punkte sind die Grenze, mit der schon `FocusTarget` ein Ziel stehen lässt, kein gemessener Fehler.
- Rhythmus ist nur dann das Thema, wenn die Schwünge verschieden lang waren (im Mittel 8 % oder mehr vom mittleren Schwung entfernt). Sind sie gleichmäßig, kommt ein niedriger Rhythmuswert allein von der Zeit des Kantenwechsels. In langen Schwüngen dauert er länger, und niemand soll sich beeilen. Active wählt seinen Bereich nach derselben Regel.
- Für den nächsten Lauf gibt es eine Aufgabe (`LiftReview.tasks`): die Übung, beim zweiten Mal desselben Themas ein Satz des Coachs. Wer im Training eine Übung fährt, wird nicht zu einer anderen geschickt, im Modus Restart gibt es keine neue Übung.
- Dasselbe steht als Karte "Last run" im Aufnahmefenster (`RunRecap`), in jedem Modus, auch ohne Ton und nach STOP bis zum nächsten START.

## Segmente, Bestwert und Trophäen
- Segmente neuer Läufe nutzen dieselben Verträge. Segmentwerte sind nicht gespeichert, sie werden aus den Schwüngen berechnet. Läufe vor `best8.3` werden darum weiter mit den damaligen Gewichten (`Discipline.weights`) gerechnet und tragen `scale = segment.1`. Sonst besteht `scale` aus Scoreversion und Vertrag, damit auch `best8.3` bis `best8.8` getrennt bleiben. Der Rhythmus eines Segments bleibt der Mittelwert seiner Schwünge.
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
