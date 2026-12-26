# Core for an ST sensor: 416 Hz inside, 104 values per second out

Preparation only. No board is chosen, nothing here has been compiled for one, flashed or run with a real sensor. The firmware of the M5 (`firmware/mos_fw`, 2.2, and the candidate 2.3 on its own branch) and the app are not touched, and nothing includes this folder except the bench.

| File | What it does |
|---|---|
| `lsm6ds3.h` | Reads the FIFO of an LSM6DS3TR-C. Overrun, missing words, silent chip, lost settings and a dead bus lead to a new start and a visible hole, never to values on the wrong axis |
| `clock.h` | Finds out when each reading was taken, on the crystal clock of the processor. The oscillator of the sensor may be off (tested up to 7 %) |
| `core.h` | Offset, attitude, vibration word, exactly 104 values per second, rest at 10, commands, the 88 byte packet |
| `from_2.3/` | Byte for byte from firmware 2.3 (b9138b6): attitude, offset, packet, and the old vibration word for a test. `run.sh` checks the sums |

What was decided and why:
- **Readings are counted, the time stamp of the chip is not used.** It would cost a third of the FIFO and runs over every 7 minutes. The count together with the moment the processor looks gives the same.
- **Not every fourth reading is sent.** That would be 104 per second only with an exact oscillator. The reading nearest to each place of an exact grid is taken; readings are never averaged (that raised Alto:IQ in an earlier attempt).
- **No vibration word without a complete window.** Its flag is then missing. The app reads such a packet and does not judge the snow.
- **Command 0x10 (another rate) stays without effect**, as in 2.2 and 2.3: the packet cannot tell another rate.

What a board has to add: bus (`read`, `write`, `micros` from the crystal, `wait`), the watermark interrupt that calls `service` (and a call every 100 ms at the latest), Bluetooth with the names, services, MTU and status of 2.3, storing `bias`, battery, sleep, and a firmware number that starts with 2. Axes are handed on as the chip has them.

Tests: `tests/run.sh <empty folder> [folder with ST's driver]`. `tests/chip.h` is a model written from ST's register names. `tests/play.cpp` lets the bench (`tools/bench/turns/rates.py`, sensors `core*`) play whole rides through chip, core and the receiver of the app.

To check first on a real chip, because ST's documents could not be opened from here: gyro before accel in the FIFO, what the counter shows when it is full, how far off the oscillator is (also cold), the settling time (0.1 s assumed), the filters, the computing time on the board.
