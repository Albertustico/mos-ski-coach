# Videoabgleich · Mo’s Ski Coach 2.8

Die vier Links zeigen unterschiedliche Generationen der App. Der doppelte Link zum Review 2026 zählt einmal. Dessen Navigation hat Vorrang. Ältere Auswahlmöglichkeiten sind über Audio und Legacy erreichbar.

## Abdeckung

| Video | Automatisch dekodierte Bilder | Bildrate | Gespeicherte Prüfbilder |
|---|---:|---:|---:|
| [2026 Review](https://www.youtube.com/watch?v=PSJlteQoDnE) | 26.907 | 24 | 1.157 |
| [50 Tage](https://www.youtube.com/watch?v=J-86QyL9Nr4) | 66.184 | 30 | 2.228 |
| [Personal Ski Coaching](https://www.youtube.com/watch?v=C8VxVx8DTTA) | 0 | – | 72 Vorschaubilder |
| [First impressions](https://www.youtube.com/watch?v=seR_hWqj7wg) | 30.847 | 25 | 1.271 |

Die Bildwechselprüfung umfasst 123.938 fortlaufend nummerierte Frames aus drei Streams mit jeweils erfolgreichem Decoderende. Sie vergleicht Helligkeitsänderungen in einem ausgedünnten Raster. Die Auswahl für die Sichtprüfung besteht aus regelmäßigen Bildern und zusätzlichen Szenenwechseln. Kontaktbögen, helle Hochformatbereiche und Untertitel halfen beim Auffinden der App. Nur ausgewählte Ausschnitte wurden im Detail gelesen. Kurze Einblendungen, kleine Textzeilen und Übergänge können fehlen. Die Prüfung belegt keine Pixelgleichheit. Lokale Protokolle liegen unter ios/build/{rv0,fast1,rv3}/frames.tsv. Das dritte Video lieferte HTTP 403 für den Videostream. Die Untertitel und 72 Vorschaubilder erlauben keine vollständige Prüfung seiner App-Ansichten.

## Vergleich und Prüffolge

| Referenz | Umsetzung und manuelle Prüfung |
|---|---|
| [2026 · Coaching ab 1:46](https://www.youtube.com/watch?v=PSJlteQoDnE&t=106s) | Home, Coaching, Ski, Community und More öffnen. Zwischen Parallel, Carving, Short Turns, Moguls und Powder wechseln. Saisonbestwert und mintfarbene Levelanzeige prüfen. Übung öffnen, Ziele aufklappen, Train Now wählen. Eigene Vektorgrafik und Übungstext ersetzen die Filmlektionen. |
| [2026 · Segment ab 3:35](https://www.youtube.com/watch?v=PSJlteQoDnE&t=215s) und [Detail ab 14:43](https://www.youtube.com/watch?v=PSJlteQoDnE&t=883s) | Abfahrt mit beiden Schuhsensoren öffnen. Abschnitt wählen, All metrics und einzelne Balken prüfen. All turns entfernt den Abschnittsfilter. Die Doppelspur zeigt den geschätzten mittleren Kantenverlauf. Weight release nutzt die Abnahme von Spitzenbeschleunigung zum Median im letzten Viertel eines Schwungs, höchstens 350 ms. Mindestens zwei positive Messwerte sind nötig. |
| [2026 · Moduswahl ab 4:23](https://www.youtube.com/watch?v=PSJlteQoDnE&t=263s) | Ski öffnet Activity, Coaching und Friends. Track, Learn, Train, Active Coach und Monitor wählen. Legacy bietet Training, Takt, Saisonstart und drei 30-Sekunden-Wertungen für saubere Kurven. Fast Turns zählt vollständige Kurven im Zeitfenster. Edge Angle speichert deren Spitzenwinkel. |
| [2026 · Profil ab 7:00](https://www.youtube.com/watch?v=PSJlteQoDnE&t=420s) und [Tipps ab 10:59](https://www.youtube.com/watch?v=PSJlteQoDnE&t=659s) | Radar aus fünf Disziplinen und lokales Tagesjournal prüfen. Wiedergabe im Stillstand testen. |
| [50 Tage · Profil ab 13:10](https://www.youtube.com/watch?v=J-86QyL9Nr4&t=790s) | Saison ab 1. Juli mit Tagen, Abfahrten, Schwüngen, Abschnitten, Höhenmetern und Strecke. Bestfahrten für geschätzt glatten und unebenen Untergrund direkt öffnen. |
| [50 Tage · Audio ab 18:01](https://www.youtube.com/watch?v=J-86QyL9Nr4&t=1081s) und [First impressions ab 15:29](https://www.youtube.com/watch?v=seR_hWqj7wg&t=929s) | Audio → Custom. Monitor spricht Zahlen. Adaptive setzt nach je zehn gültigen Schwüngen den Median plus eine Einheit als Ziel. Fixed bietet einen Regler. Für Zielvergleiche stehen sechs Metriken zur Verfügung, bei denen höhere Werte als Erfolg gewertet werden. Serienansagen, Töne, Tipps im Lift, Fokuswert, Bestleistung und Terrain separat prüfen. |
| [50 Tage · Recent performance ab 20:23](https://www.youtube.com/watch?v=J-86QyL9Nr4&t=1223s) | Coaching → Recent performance zeigt pro Disziplin die bis zu fünf stärksten Abschnitte aus den 50 jüngsten der Saison. Empfehlung nach der niedrigsten lokalen Zielstufe. Trainingsfortschritt ab 16 Treffern in 20 gewerteten Kurven, lokal pro Übung und Disziplin gesichert. |
| [Personal Ski Coaching ab 2:52](https://www.youtube.com/watch?v=C8VxVx8DTTA&t=172s) | Untertitel beschreiben Coaching und später frühes Aufkanten. Keine Layoutentscheidungen aus verdeckten Ansichten abgeleitet. |

## Grenzen und Folgeprüfung

- Die Formeln für Ski:IQ, die Disziplinen, die Stufen und die Empfehlungen sind lokale Näherungen. Mindestens drei zuverlässige aufeinanderfolgende Schwünge gleicher Klassifikation bilden einen Abschnitt. Weicher Schnee kann als Powder und zerfahrener Schnee als Moguls erscheinen.
- Die Aufnahmen zeigen auch Originalvideos, Olympioniken, fremde Profile, Gruppen, Resort-Ranglisten und nach Pisten gefilterte Verläufe. Diese Inhalte und Dienste sind nicht nachgebildet. Community arbeitet lokal. Der eigene Highscore ersetzt keinen externen Vergleich.
- Geräteprüfung offen für echte AirPods-Tasten, Bluetooth-Aussetzer, Audio bei laufendem Spotify und iPad. Die 22 Startansichten der Version 2.8 wurden auf dem simulierten iPhone 13 mini mit bestätigter Bewegungsfreigabe aufgenommen.
