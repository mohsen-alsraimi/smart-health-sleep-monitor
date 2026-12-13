# Pulse Atlas • ESP32-C3 and Android bench guide

If the board is unavailable, use the [Windows laptop peripheral](WINDOWS_TRANSMITTER.md) instead of flashing firmware. It works with the same Android BLE test mode and receiver. A Windows trial cannot validate physical ESP32 performance.

Use a **separate test board** or obtain the hardware team's agreement before flashing. Upload replaces the image on that board. No upload is required to compile. The existing idp-proto project is untouched. Use only synthetic data until institutional approval and applicable informed consent are in place.

## 1. Compile the isolated transmitter

Run PowerShell at the repository root. The project uses the same lolin_c3_mini ESP32-C3 board profile as idp-proto, Arduino USB CDC, Espressif32 6.10.0 and NimBLE-Arduino 1.4.3. Use a data-capable USB cable. The first build downloads dependencies.

```powershell
$pio = "$HOME\.platformio\penv\Scripts\pio.exe"
$project = "firmware/PlatformIO/Projects/ble-integration-test"
& $pio run -d $project -e esp32c3
& $pio device list
```

Choose the actual board port in place of COM7. Close other serial monitors before upload. If required by the board, hold BOOT while tapping RESET to enter the bootloader, then release BOOT. After upload, check whether Windows assigned a different port and reset once for normal boot.

```powershell
& $pio run -d $project -e esp32c3 -t upload --upload-port COM7
& $pio device monitor -p COM7 -b 115200
```

The console prints **Pulse Atlas TEST**, the provisioned test ID and a random six-digit passkey for this boot. Do not publish the passkey. Type a single command letter in the serial monitor. Newlines are ignored.

|Key|Effect|
|---|---|
|p|Show test ID, current pairing code and sent/acknowledged counters|
|r|Ignore the next matching ACK once. Wait for RETRY with the same ID and another ACK.|
|s|Pause or resume production of new packets. Pending retries continue.|
|d|Disconnect the central to exercise automatic reconnection.|

No sensors are needed. After the first valid clock write, generate one sample every five seconds. The sequence number n drives HR = 60 + n mod 20, HRV = 40 + n mod 15 and movement = n mod 2. Oxygen is null every seventh sample, otherwise 98. Skin 34.2, breathing 14, snoring flag 0 and quality 0.95 are synthetic constants. The timestamp and provisioned ID naturally differ by run.

## 2. Prepare the standalone phone

Install [Pulse Atlas Offline](../../README.md). Keep the previous companion disconnected. No API, forwarding or debugging is required. Check the phone clock, disable Wi-Fi and mobile data and leave Bluetooth on.

## 3. Pair and inspect

1. Review local consent and select **BLE test**. Check the BLE TEST header.
2. Turn on Bluetooth, verify automatic phone time and open **Settings → Watch & storage → BLE diagnostics**. Press Scan for watches. On Android 12+ grant nearby devices. On older Android grant location while using the app and enable location services. No location is recorded. Allow notifications to see the active monitoring indicator on Android 13+.
3. Select **Pulse Atlas TEST** by address. Enter the serial passkey if prompted. If the protected read fails, pair in Android Bluetooth Settings and reconnect. Check the connected ID against the board console. The protected identity read and Android bond must succeed. The phone binds the serial and address locally. An identity mismatch fails closed. If Android has cached an older GATT schema, forget that test bond and pair again.
4. Expect UTC sent, then a valid packet, local commit and ATT ACK. The serial console should show TEST TX and TEST ACK for the same ID. Compare the first accepted ID and nullable fields with the diagnostics JSON. Today should refresh without manual reload. Every seventh oxygen reading should be absent. Check that history and reports label the data as synthetic.
5. Use r and verify a duplicate and an additional ACK write without a second unique measurement. Use d and check that the same identity reconnects, synchronizes UTC and resubscribes. If the peer address changes, verify it independently before resetting enrollment. Deleting source data also removes its measurements. To test an incomplete frame, disconnect while the board is fragmenting a packet. The app should never acknowledge a partial payload.
6. Observe saved count and continued ACKs with both network transports disabled. Close and reopen the app. Confirm the latest packet and history survive, then reconnect and replay.
7. With the link connected, lock the phone for a timed interval. Record screen state, battery policy, Doze, interruptions and TX/ACK logs. Unlock and compare IDs, dashboard and saved counts. Repeat with Bluetooth toggled and another app foregrounded. The connectedDevice foreground service raises process priority while monitoring. Android can suspend timers or terminate the process. Swiping away the task, force-stop, reboot and activity destruction are outside guaranteed collection. Reopen and reconnect. No automatic boot start, permanent wake lock or native independent collector is installed.
8. Tap Disconnect and confirm the notification disappears and reconnect attempts stop. Pause the transmitter with s. The 120-entry board RAM FIFO spans roughly ten minutes at five-second cadence. Full FIFO skips new samples with a serial warning. Power loss clears pending packets, while device identity and next ID persist in NVS. Available local storage limits the phone database. Storage failure withholds ACK.

## 4. Integrate into the actual watch

The normative [v1 packet schema and examples](BLE_PROTOCOL.md) apply. Reuse the isolated project's GATT setup and receiver callbacks in a separate firmware branch. Do not copy the synthetic generator into study firmware.

|Role|UUID|
|---|---|
|Advertised service|c0400000-bb53-41af-835a-50028bff4010|
|Measurement notifications|c0400001-bb53-41af-835a-50028bff4010|
|16-byte ASCII ACK write with response|c0400002-bb53-41af-835a-50028bff4010|
|Provisioned ID read and optional 10-byte ASCII UTC write|c0400003-bb53-41af-835a-50028bff4010|

* Use a persistent non-test identifier. Authenticate pairing with the physical button and OLED code, enforce encrypted bonded access and restrict re-enrollment. Preserve counter allocation across restart. Implement a persistent circular queue and wear-conscious ID allocation for prolonged operation. Keep display and sensor loops responsive by scheduling BLE work separately.
* Source watch is reserved for authorized real measurements. Keep unvalidated channels null or absent. MAX30102 IR/red counts do not establish HR, SpO2 or HRV. The MAX die and BME280 measure device or ambient conditions. A dedicated skin-contact sensor is needed. ADXL345 axes require a validated activity classifier. Approximate INMP441 sound level alone establishes neither breathing rate nor snoring. Never send raw audio.
* Human collection is blocked in the standalone application. Institutional approval, informed consent, a reviewed identity provisioning design and a separate reviewed software change are required before enabling it.
* Test devices use source test and test_ IDs. Simulator profiles use source sim and have no BLE intake. Never repurpose a test ID or relabel stored packets. The app hides raw JSON for watch data and logs no health payloads. Use synthetic trials for debugging.

## 5. R6 controlled packet delivery trial

Predeclare the trial conditions, expected distinct packet count N, fixed separation, radio environment, phone/OS, board build, 5 s cadence, retry policy, disconnect schedule and observation cutoff. Run a clean baseline separately from fault injection. Start a fresh app session and record the first **TX** ID. Keep a redacted serial trace without passkeys. Count distinct TX IDs only, excluding RETRY and ACK lines. Use s to stop new generation and wait for the defined cutoff. If the planned count is not reached, mark the trial incomplete and record skipped samples, resets and buffer saturation.

For contiguous IDs enter the initial 16-digit hexadecimal ID and actual distinct TX count in BLE diagnostics. The formula is 100 × distinct locally stored IDs in the transmitted interval / distinct transmitted IDs. Missing equals transmitted minus matched. Without a known interval the app shows internal gaps only. An ACK write indicates an Android write response. Check the board's matching ACK lines separately. Counters are in memory per device and reset on logout/process restart. Save evidence before leaving.

For non-contiguous runs reconcile sets externally. Record the matching received IDs from diagnostics during the trial. Populate private CSV columns sent,received using distinct TX IDs and received IDs in the same encoding and run `python -m backend.validation data/trial.csv`. Repeat if incomplete. Include N, numerator, lost IDs, retries, invalid packets, duplicates, delays and exact unrounded ratio. The R6 target is ≥99% under the agreed controlled conditions. Compilation, software fixtures and ACK counts alone cannot establish it.
