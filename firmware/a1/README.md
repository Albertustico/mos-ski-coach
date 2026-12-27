# Firmware of the boot sensor A1 (nRF52832, LSM6DSOX)

**Never run on a board, because there is none yet.** Everything below was compiled and simulated on a computer. Simulation proves the logic, not the chip, the current, the range or the cold. Not cleared for winter, for a battery or for charging. Do not flash without Moritz' release.

It speaks the format of firmware 2.x, so the app needs no change. It reports itself as **2.10**. The M5 (`firmware/mos_fw`) and the core (`firmware/core416`, used here unchanged) are not touched.

| File | What it does |
|---|---|
| `src/lsm6dsox.h` | Driver: 416 Hz into the FIFO with tags and time stamps, one block at a time by interrupt. Overrun, missing readings, silence, lost settings, repeated values lead to a new start and a visible hole, never to values on the wrong axis or at the wrong time |
| `src/outbox.h` | Packets that wait for the radio. After a silent link what is older than 200 ms is dropped, not sent late |
| `src/plan.h` | Measuring, resting, sleeping, empty battery |
| `src/diagnosis.h` | Counters of everything that went wrong, readable with any Bluetooth tool (`6D6F7305`). The app does not know it |
| `src/board.h` | SPI, interrupt, battery voltage, watchdog |
| `src/main.cpp` | Bluetooth, commands, storage, loop |
| `boards/alto/alto_a1/alto_a1.dts` | **The only place with pin numbers.** `tests/pins.py <hardware folder>/design.py` compares it with the schematic (A1.2: the same) |

## Decisions
- **Time:** readings are counted, as in the core. The time stamp of the chip comes with every 8th reading and only checks the count: a lost reading shows at once, and values are not moved to a wrong time. Packets carry the time of the processor's crystal, set by the phone every 30 s.
- **Saving energy:** without a phone for 30 s the motion sensor only watches and the radio calls every 152.5 ms. After 3 minutes without movement, or by the app's command, the radio is off until the boot moves. Never while recording. Nothing polls: the sensor wakes the processor.
- **Battery:** off at 3.5 V displayed for 5 s, also while recording, on again from 3.65 V. The A1.2 cannot charge a cell below 2.9 to 3.31 V, and the converter may be wrong by about 0.14 V (assumed, to be measured). The battery is checked before the radio starts, so a sensor that crashes again and again stops too. A battery that cannot be measured for 10 minutes counts as empty. If the board does not start up properly, everything stays off for 10 minutes before the next attempt.
- **Sensor error:** reported when no reading was handed on for 2 s, until one is. A restart alone proves nothing.
- **No DC/DC converter:** its coils are not on the board. Switched on, the processor would stop.
- **Asleep, not off, when empty:** the processor has no line that says "USB is there". It looks at the voltage every 5 s.

## Build and test
```
tools/get.sh <folder>                     # once, about 2.5 GB, fixed versions (Zephyr 4.5.1, SDK 1.0.1, BabbleSim)
. <folder>/env.sh
tests/run.sh <empty folder> [folder with ST's lsm6dsox_reg.c]    # driver, battery, sleep on a model of the chip; needs only g++
tools/build.sh <out folder> radio         # two sensors and an imitated iPhone over simulated radio, nine rides, then tests/radio/check.py
tools/build.sh <out folder> board         # left and right image for the A1, the same bytes in any folder. Flashes nothing
tests/radio/fixture.py <out folder>/rides a1.bin                 # what the phone received, for A1ReplayTests.swift of the app
```
The simulated rides: ordinary; sensors 7 % too fast and too slow with crystals 180 ppm apart; 1 s and 0.8 s without radio; 5 s without radio; lying still, sleeping, woken by movement; sent to sleep; battery empty and charged; a motion sensor that is stuck. Found and mended this way: a state message that waited for a free buffer stopped the loop for 0.6 s and the FIFO ran over; the second sensor never got its longer connection timeout, because the phone was busy with the first.

What the model of the chip assumes comes from ST's public driver, not from its data sheet (ST's site is blocked here).

## Open, only with hardware
Order matters: without a cell first, supply with a current limit.
1. **Supply before anything else** (hardware list of the A1.2): voltages, charging limits, reverse polarity. **Flash the board before a cell is connected:** a blank processor does not watch the battery.
2. WHO_AM_I 0x6C, all settings read back, no counter of the diagnosis rises in an hour.
3. FIFO: order of gyro, accel, time; 96 ticks of 25 us per reading; reading on from 0x7E to 0x78; the flag at an overrun (stop the loop on purpose).
4. True rate and noise at +20, 0 and -20 degrees; settling time after a start (0.1 s skipped, up to 1 s awaited).
5. Axes and signs on the finished board against the M5.
6. The motion watch: switching it on must not count as movement (0.2 s waited, then cleared), or it never sleeps. INT1 wakes at a slight touch and not from a chairlift or a car.
7. **Voltage:** displayed against a multimeter at 3.4, 3.5, 3.7, 4.1 V, warm and cold, with the radio on. Only then does 3.5 V stand. Then discharge once completely under supervision: off above the limit of the charger, and charging starts again.
8. Current in every mode. No runtime is stated until then. The radio needs about twice as much without the DC/DC converter. Empty and off it still takes some uA (estimated 7): charge within days, not months.
9. Crystal: starts at -20 degrees, error below 100 ppm. If it never starts, the firmware waits for it in front of the watchdog and the battery check.
10. iPhone 16 Pro with both sensors, AirPods and Spotify: MTU at least 91, interval, lost packets, range with the body in between, 8 h without a break.
11. Watchdog, power loss while storing, a second programming through SWD (readout protection of newer nRF52832).
12. Wet, frozen, shaken, at the boot: only together with case and hardware tests.

No light: the board has none that the processor could switch, so the app's "blink" does nothing.
