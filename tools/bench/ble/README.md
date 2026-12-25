# Bluetooth-Verbindung ohne Sensor prüfen
`bash run.sh <leerer Ordner>` baut den echten `SensorManager.swift` unter Linux mit einem nachgebauten CoreBluetooth (`CB.swift`) und spielt die Fälle aus `main.swift` durch: Suchen, Verbinden, Zuordnen, Trennen, Vergessen, Ersetzen, geänderte Dienste, Bluetooth aus und wieder an. Am Ende steht `ALL OK`, sonst die Zahl der Fehler und ein Fehlercode.

Das prüft die Abläufe der App, nicht Apples Bluetooth und nicht die Sensoren. Reichweite, Funkverluste und die Verbindung im Hintergrund zeigt erst ein iPhone mit beiden M5StickC PLUS2.
