# DriveIn beacon prototype — ESP32 flashing guide

Two ESP32 dev boards emulate production vehicle beacons. Each
broadcasts a standard iBeacon frame with THE DriveIn UUID
(`A7E3D5C1-4B2F-4E8A-9D06-3F1B8C2A6E54`), `Major` = fleet id,
`Minor` = vehicle id. The app cannot tell them apart from ₹400
coin-cell beacons — that's the point: validate all app-side logic
before buying hardware.

## One-time Arduino IDE setup (never flashed an ESP32 before)

1. Install the Arduino IDE (2.x) from arduino.cc.
2. **File → Preferences → Additional boards manager URLs**, paste:
   ```
   https://espressif.github.io/arduino-esp32/package_esp32_index.json
   ```
3. **Tools → Board → Boards Manager…** → search `esp32` → install
   **"esp32 by Espressif Systems"** (takes a few minutes).
4. Plug the board in over USB. If no serial port appears (Windows),
   install the USB-UART driver for your board's chip — almost always
   either **CP210x** (Silicon Labs) or **CH340** (WCH); the chip name
   is printed on the board near the USB port.

## Flashing each board

1. Open `hardware/drivein_beacon/drivein_beacon.ino`.
2. Edit the two defines at the top:
   - Board A: `BEACON_MAJOR 1`, `BEACON_MINOR 1`
   - Board B: `BEACON_MAJOR 1`, `BEACON_MINOR 2`
   (same Major = same test fleet; Minor is the vehicle.)
3. **Tools → Board** → `ESP32 Dev Module` (fine for almost every
   generic dev board). **Tools → Port** → your board's COM port.
4. Click **Upload** (→ arrow). If the console hangs on
   `Connecting........`, hold the board's **BOOT** button until
   upload begins.
5. **Tools → Serial Monitor** @ **115200 baud** — you should see:
   `DriveIn beacon advertising: major=1 minor=1 @400ms`.
6. Repeat for board B with `BEACON_MINOR 2`.

Power thereafter is anything USB: car USB port, power bank, phone
charger. No code runs on the board beyond advertising — it is fire
and forget.

## Verifying without the DriveIn app

Install "nRF Connect" (Nordic, Play Store) → Scan. You should see a
non-connectable advertiser; open its raw data and check the iBeacon
frame: Apple manufacturer ID `0x004C`, the DriveIn UUID, and your
Major/Minor. RSSI in nRF Connect is also a handy sanity check of the
front-seat vs rear-seat signal gap before trusting the app's
strongest-RSSI vehicle picking.

## The endianness note (if you edit the UUID)

The sketch places the 16 UUID bytes into the advertisement manually,
in canonical big-endian order (`DRIVEIN_UUID[]` reads exactly like the
string the phone shows). No reversing — the old BLEBeacon-helper path
(which needed a byte-reversed string) was dropped 2026-07-13 because
its behaviour changed between ESP32 core 2.x and 3.x and produced a
board that powered up but never advertised a valid frame. If you
change THE UUID, edit `DRIVEIN_UUID[]` in `drivein_beacon.ino` and the
canonical string in `lib/beacon/beacon_constants.dart` to match. The
phone parser still accepts both byte orders, so a mismatch degrades to
"not detected", never to a wrong match.

## If the board powers up but no beacon is detected

Open **Tools → Serial Monitor @ 115200** and press the board's **EN/RST**
button. A healthy board prints:

```
DriveIn beacon booting...
DriveIn beacon advertising: major=1 minor=1 @400ms
manufacturer bytes: 4c0002154ce... (25 bytes)
beacon alive (heartbeat 1)
beacon alive (heartbeat 2)
...
```

- **Heartbeats print** → the sketch runs; if the phone still can't see
  it, it's a range/interference issue — move the board within a metre.
- **Nothing prints, or garbage/boot-loop** → wrong board variant.
  Many "ESP32" boards are actually **ESP32-C3** or **ESP32-S3**; pick
  the matching entry under **Tools → Board** and re-upload. The chip
  marking is printed on the metal can.
