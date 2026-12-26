#!/usr/bin/env python3
"""usage: pins.py <hardware folder>/design.py: does the firmware use the pins of the schematic? Run it again after every change of the board."""
import pathlib, re, sys

design = pathlib.Path(sys.argv[1]).read_text()
dts = re.sub(r"/\*.*?\*/", "", (pathlib.Path(__file__).parent.parent / "boards/alto/alto_a1/alto_a1.dts").read_text(), flags=re.S)
# Raytac MDBT42Q, specification version P, pages 13 and 14: pad of the module and port of the nRF52832
PORT = {17: 4, 25: 11, 26: 12, 27: 13, 28: 14, 29: 15, 30: 16, 35: 21}
SENSOR = {"1": "IMU_MISO", "4": "IMU_INT1", "9": "IMU_INT2", "12": "IMU_CS", "13": "IMU_SCK", "14": "IMU_MOSI"}   # LSM6DSOX, SPI
block = re.search(r"mod\.update\(\{(.*?)\}\)", design, re.S)[1]
net = {name: PORT.get(int(pad)) for pad, name in re.findall(r'"(\d+)":"(\w+)"', block)}
imu = dict(re.findall(r'"(\d+)":"(\w+)"', re.search(r"^imu=\{(.*)\}", design, re.M)[1]))


def one(pattern): return int(re.search(pattern, dts)[1])


bad = [f"LSM6DSOX pin {p}: {imu.get(p)}, not {n}" for p, n in SENSOR.items() if imu.get(p) != n]
for name, here in {"IMU_CS": one(r"cs-gpios = <&gpio0 (\d+)"), "IMU_SCK": one(r"SPIM_SCK, 0, (\d+)"), "IMU_MOSI": one(r"SPIM_MOSI, 0, (\d+)"),
                   "IMU_MISO": one(r"SPIM_MISO, 0, (\d+)"), "IMU_INT1": one(r"int1-gpios = <&gpio0 (\d+)"),
                   "VBAT_MEAS": {2: 4}.get(one(r"NRF_SAADC_AIN(\d)")), "RESET": 21}.items():
    print(f"{name:10} board P0.{net.get(name)}  firmware P0.{here}")
    if net.get(name) != here: bad.append(name)
print("pins ok" if not bad else f"WRONG: {bad}")
sys.exit(bool(bad))
