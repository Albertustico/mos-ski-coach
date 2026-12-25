# Simulation der ganzen Firmware ohne Sensor

`sim.cpp` bindet den unveränderten Sketch ein und ersetzt nur die Bibliotheken (`fake.h`): Uhr, FreeRTOS, I2C, Messchip, Speicher, Display, Bluetooth. Dadurch laufen 2.2 und 2.3 mit denselben erfundenen Bewegungen und Störungen. `../run.sh <leerer Ordner>` führt alles aus, `../app/run.sh` liest die gesendeten Pakete mit dem echten Decoder und der echten Zeitlogik der App.

Angenommen, nicht gemessen: 100 µs Rechenzeit je Messung und 120 µs je Bluetooth-Paket bei 240 MHz (bei 80 MHz dreimal so lang), 20 ms je Speicherzugriff, Rauschen des Messchips. Der Funk selbst wird nicht nachgebildet.

`busy` ist der Anteil der Zeit, in der der messende Kern arbeitet oder in der Schleife wartet, statt zu ruhen. Das ist **kein Stromwert**. `spread` ist die Abweichung zwischen Zeitangabe und wirklichem Messzeitpunkt (99 %), `angle99` der Winkelfehler (99 %), `jumps` sind Zeitsprünge über 5 ms, wie sie die App erkennt.
