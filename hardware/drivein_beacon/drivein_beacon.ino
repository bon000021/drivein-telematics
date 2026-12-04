// DriveIn vehicle beacon — ESP32 prototype.
//
// Emits a standard iBeacon advertisement indistinguishable (at the
// app layer) from a production coin-cell beacon:
//   UUID  = THE DriveIn beacon UUID (fixed for every DriveIn beacon,
//           mirrored in lib/beacon/beacon_constants.dart)
//   Major = fleet id     (same on every vehicle of one fleet)
//   Minor = vehicle id   (unique per vehicle within the fleet)
//
// Flash board A with BEACON_MINOR 1 and board B with BEACON_MINOR 2
// (same BEACON_MAJOR = same test fleet). See hardware/README.md for
// step-by-step Arduino IDE instructions.
//
// 2026-07-13 REWRITE: the manufacturer payload is now assembled BYTE
// BY BYTE and handed to setManufacturerData() directly, instead of
// going through the BLEBeacon helper. The helper's behaviour shifted
// between ESP32 Arduino core 2.x and 3.x and produced a beacon that
// powered up but never put a valid iBeacon frame on the air (verified
// with an in-app manufacturer-data dump — zero 0x02/0x15 frames). The
// manual bytes below are version-proof. A 5-second serial heartbeat
// makes "is it actually advertising?" answerable from the Serial
// Monitor alone.

#include <BLEDevice.h>
#include <BLEUtils.h>
#include <BLEAdvertising.h>

// ── Per-board configuration — EDIT THESE BEFORE FLASHING ────────────
#define BEACON_MAJOR 1   // fleet id   (test fleet = 1)
#define BEACON_MINOR 1   // vehicle id (board A = 1, board B = 2)

// THE DriveIn beacon UUID, canonical big-endian (exactly as the phone
// displays it and as beacon_constants.dart holds it). Transmitted in
// this order — no reversing, because we place the bytes ourselves.
//   A7E3D5C1-4B2F-4E8A-9D06-3F1B8C2A6E54
static const uint8_t DRIVEIN_UUID[16] = {
    0xA7, 0xE3, 0xD5, 0xC1, 0x4B, 0x2F, 0x4E, 0x8A,
    0x9D, 0x06, 0x3F, 0x1B, 0x8C, 0x2A, 0x6E, 0x54,
};

// Calibrated RSSI at 1 m, as a signed byte. -59 dBm = 0xC5.
#define TX_POWER_1M 0xC5

BLEAdvertising* gAdvertising = nullptr;

void setup() {
  Serial.begin(115200);
  delay(200);
  Serial.println();
  Serial.println("DriveIn beacon booting...");

  BLEDevice::init("DriveIn Beacon");

  // iBeacon manufacturer-specific data (25 bytes):
  //   [0..1]  company id 0x004C, little-endian on the wire → 4C 00
  //   [2]     iBeacon type   0x02
  //   [3]     iBeacon length 0x15 (21 bytes follow)
  //   [4..19] proximity UUID (big-endian)
  //   [20..21] major (big-endian)
  //   [22..23] minor (big-endian)
  //   [24]    measured power (signed)
  uint8_t mfg[25];
  mfg[0] = 0x4C;
  mfg[1] = 0x00;
  mfg[2] = 0x02;
  mfg[3] = 0x15;
  memcpy(&mfg[4], DRIVEIN_UUID, 16);
  mfg[20] = (uint8_t)((BEACON_MAJOR >> 8) & 0xFF);
  mfg[21] = (uint8_t)(BEACON_MAJOR & 0xFF);
  mfg[22] = (uint8_t)((BEACON_MINOR >> 8) & 0xFF);
  mfg[23] = (uint8_t)(BEACON_MINOR & 0xFF);
  mfg[24] = (uint8_t)TX_POWER_1M;

  BLEAdvertisementData advData;
  advData.setFlags(0x04);  // BR/EDR not supported — BLE-only beacon
  // setManufacturerData wants the raw company-id + payload bytes. Feed
  // it a String built from our 25 bytes so no core-version helper is
  // involved. (String, not const char*, so embedded 0x00 bytes survive.)
  String payload;
  payload.reserve(25);
  for (int i = 0; i < 25; i++) payload += (char)mfg[i];
  advData.setManufacturerData(payload);

  gAdvertising = BLEDevice::getAdvertising();
  gAdvertising->setAdvertisementData(advData);
  // Non-connectable broadcaster like a real beacon.
  gAdvertising->setAdvertisementType(ADV_TYPE_NONCONN_IND);
  gAdvertising->setMinInterval(640);  // 640 * 0.625 ms = 400 ms
  gAdvertising->setMaxInterval(640);
  gAdvertising->start();

  Serial.printf(
      "DriveIn beacon advertising: major=%d minor=%d @400ms\n",
      BEACON_MAJOR, BEACON_MINOR);
  Serial.print("manufacturer bytes: ");
  for (int i = 0; i < 25; i++) {
    if (mfg[i] < 0x10) Serial.print('0');
    Serial.print(mfg[i], HEX);
  }
  Serial.println();
}

void loop() {
  // Heartbeat so the Serial Monitor proves the board is alive and the
  // sketch didn't crash/boot-loop. The BLE controller advertises
  // autonomously; nothing else to do here.
  static uint32_t beats = 0;
  Serial.printf("beacon alive (heartbeat %lu)\n", (unsigned long)++beats);
  delay(5000);
}
