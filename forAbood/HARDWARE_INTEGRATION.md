# Pulse Atlas Offline · ESP32-C3 bench guide for Abood

**Goal:** see a synthetic reading on Android and the matching acknowledgement on the ESP32 serial monitor. The phone connects directly over Bluetooth Low Energy (BLE), saves validated packets in encrypted SQLite and computes history, scores and reports locally. The phone can stay offline and unplugged throughout the test.

The team has manually tested Pulse Atlas Offline on a physical Android phone. Run the checks below with your board to verify its link. This is an academic prototype. Use synthetic data only. The current release blocks human measurements.

## 1. Install the Android release

1. Get **app-release.apk** from the team separately. This folder contains the firmware and instructions. Use an Android 7.0+ phone with BLE. For the current handoff build, compare the SHA-256 from `Get-FileHash .\app-release.apk -Algorithm SHA256` with `B76C0CCE651E9204DC50E9D03C3D324442042497AC4907892035EC37DA6C1788`. If it differs, confirm the build with the team before installing.
2. Transfer the APK to the phone, open it in **Files** and tap **Install**. If prompted, allow this file manager to install apps temporarily and revoke that permission afterward.
3. Open **Pulse Atlas Offline** (`com.team04.smart_health_monitor.offline`). It can coexist with the older companion. Disconnect any other app or phone using the board.
4. Review the privacy notice, optionally enter a nickname, choose **BLE test**, accept local storage if you agree, then tap **Open dashboard**. On subsequent starts the dashboard opens directly unless the optional phone lock is enabled. If you see **SIMULATED DATA**, use **Settings → Switch to BLE test**. The simulator has its own history and cannot receive BLE packets.

## 2. Build and flash the test board

Use an ESP32-C3 SuperMini, a data-capable USB cable and PlatformIO with the specified packages installed or cached. No sensors are required. **Uploading replaces the board's running firmware.** Use a spare board or arrange a restore plan with the hardware team first. Leave the integrated prototype project unchanged.

Run PowerShell from the repository root containing `forAbood`. The [project configuration](ble-integration-test/platformio.ini) selects Arduino, `lolin_c3_mini`, Espressif32 6.10.0 and NimBLE-Arduino 1.4.3. PlatformIO may fetch missing packages during setup.

```powershell
$pio = "$HOME\.platformio\penv\Scripts\pio.exe"
$project = "forAbood/ble-integration-test"
& $pio run -d $project -e esp32c3
& $pio device list
```

Wait for a successful build. Identify the board by unplugging and reconnecting it if needed. Replace **COM7** with its port and close other serial monitors.

```powershell
$port = "COM7"
& $pio run -d $project -e esp32c3 -t upload --upload-port $port
& $pio device monitor -p $port -b 115200
```

If upload stalls, hold BOOT, tap RESET, release BOOT and retry. Reset once after flashing if needed. Check the port again if Windows reassigns it.

The [test firmware](ble-integration-test/src/main.cpp) prints **Pulse Atlas TEST**, a persistent `test_` ID and a six-digit pairing code for this boot. Type **p** to show them again. Keep the code private and redact it from logs.

## 3. Pair and receive a reading

1. Check the phone clock and turn on Bluetooth. For an isolated test, turn off Wi-Fi and cellular data or enable airplane mode and turn Bluetooth back on.
2. Go to **Settings → Watch & storage → BLE diagnostics → Scan for watches**. On Android 12+ grant Nearby devices. On older Android, grant location while using the app and enable location services for discovery. Allow notifications on Android 13+ to see the monitoring indicator.
3. Select **Pulse Atlas TEST**. If only **Pulse Atlas** appears, isolate the board from other transmitters and verify the address. Enter the current serial code in the Android pairing dialog when prompted. An existing bond may reconnect without a prompt. If the protected identity read fails, pair through Android Bluetooth settings, then scan and select the board again.
4. Compare **Connected ID** with the serial ID. Android must be bonded and the board must report `TEST authenticated bond`. The app stores the serial and address together locally. A mismatched identity is rejected. Never weaken pairing to get past an error.
5. Check **Clock → UTC sent** and `TEST UTC set`. The board starts generating one sample every five seconds after its first valid time write. Notifications require both the secure link and subscription.
6. Compare `TEST TX id=...` with **Last valid packet** and `TEST ACK ...`. All three IDs must match. The phone sends the ACK after the database transaction commits. Go back to **Today** for live values and **History** for trends. **Reports** generates PDFs on the phone. Expect the **BLE TEST · SYNTHETIC** label. Scores can remain unavailable until enough good hourly data exists.

For sequence 7, expect HR 67 BPM, HRV 47 ms, movement 1, skin 34.2 °C, breathing 14/min, snoring 0 and quality 0.95. Oxygen is missing every seventh packet and 98% otherwise. The sequence persists across restarts. See [BLE v1](BLE_PROTOCOL.md) for the exact schema and bytes.

## 4. Read diagnostics and exercise recovery

|Section|What to check|
|---|---|
|Android link|Bluetooth ready, permissions granted, connection status, address, connected ID, clock and foreground service. Use Refresh after a permission change.|
|Delivery · current session|Unique IDs, duplicates, invalid packets, incomplete frames, acknowledged IDs and ACK writes for the trial device. A successful phone write and a board-confirmed ACK are separate observations.|
|Local storage|Saved count for all devices in the selected source and last save time in UTC. These survive app restart. Session counters reset on process restart or source change.|
|Last valid packet|Compare UTC, quality, decoded values and JSON with the board's sequence. Missing values stay unavailable.|

Type one lowercase letter at a time in the serial monitor.

|Key|Expected behavior|
|---|---|
|p|Print ID, current code and sent/acknowledged totals.|
|r|Ignore the next matching ACK once. Expect a RETRY for that ID, an additional ACK write and a duplicate without another saved row for that ID.|
|s|Pause or resume new samples. Pending packets still retry.|
|d|Drop the connection. Keep the board powered. The app should retry after about five seconds, check identity, write UTC again and resubscribe. The oldest pending packet goes first.|

- **No TX:** check the selected source, permissions, bond, UTC write, subscription and pause state. A scan lasts 15 seconds. Rescan if needed.
- **Repeated RETRY:** inspect invalid or incomplete counters, phone storage and the original packet. Preserve the original ID, timestamp and payload. A conflicting replay or failed save gets no ACK.
- **Enrollment mismatch:** check the board and serial independently. Do not accept a changed identity blindly. Removing an Android bond does not erase the app's pin. **Settings → Privacy & data → Delete readings and devices** erases the entire selected source and its enrollments. Use only for an intentional reset after preserving required evidence.
- **Lock and restart:** compare TX and ACK logs before and after locking the screen. The foreground service depends on the app process. Android may suspend or end it. Reopen the app, verify saved history and select the board again after process exit. **Disconnect** intentionally stops retries.
- **Buffer limit:** the board holds 120 pending packets in RAM, about ten minutes at this cadence. A full queue skips new samples. Power loss clears pending samples. NVS retains identity and next ID.

## 5. Integrate actual sensors in a separate firmware branch

Keep this test project as the known-good reference. First reproduce the synthetic exchange in the integrated build with sensor collection disabled. Reuse the GATT setup, protected callbacks, UTC handling, notification framing and ACK state machine in [main.cpp](ble-integration-test/src/main.cpp). Keep all four UUIDs and the [v1 wire contract](BLE_PROTOCOL.md) unchanged.

1. Separate sensor acquisition, derived-value calculations and BLE transmission. Keep the display and sensor loops responsive. Buffer an immutable snapshot of each packet at acquisition, including its UTC timestamp, persistent unique ID and quality. The test sketch can regenerate deterministic values from a sequence. Real readings must be retained for retransmission.
2. Keep raw signals on the device. Use absent or null fields for unavailable or unreliable results. Unknown keys fail validation. Never encode missing values as zero.

|Input|Required processing before a v1 field is available|
|---|---|
|MAX30102 red/IR|Validate pulse, oxygen and beat-interval processing separately before supplying `hr`, `spo2` or `hrv`.|
|ADXL345 acceleration|Validate the movement classifier before sending `movement`. Rest alone cannot establish a sleep session or stage.|
|BME280 and sensor die temperature|Keep ambient and device temperatures separate. Only a validated skin-contact measurement can supply `skin`.|
|INMP441 sound level|Leave `breathing` and `snoring` unavailable until corresponding algorithms are validated. Never store or transmit raw audio.|

3. For future approved hardware, provision a persistent non-test serial, keep authenticated encrypted bonding, authorize pairing with the button and display the code on the OLED. Persist packet allocation and plan a wear-conscious queue that survives power loss.
4. **Stop at the synthetic bench boundary for this APK.** `test_` identities and `source: "test"` are exclusively synthetic. The app rejects `source: "watch"`. Never relabel real readings to make them pass. Human use requires institutional approval, informed consent and a separately reviewed app and firmware change.

## 6. Measure packet delivery for R6

Choose the trial duration, expected distinct transmissions, distance, interference conditions, phone and board builds, retry policy and observation cutoff in advance. Keep baseline and fault-injection runs separate. Start a fresh app session with no pending backlog. Record the first TX ID and every distinct TX ID from the serial trace. Exclude RETRY and ACK lines. Pause new generation with **s** at the target count and observe until the cutoff. Record skips, resets and overflows. Mark a short run incomplete.

For contiguous IDs enter **First ID · 16 hex digits** and **Unique transmitted** in diagnostics, then tap **Calculate PDR**. Without a known range, gaps alone cannot establish delivery. For non-contiguous IDs, record received IDs during the run and compare the two distinct sets manually.

**PDR = 100 × distinct transmitted IDs stored on the phone ÷ distinct transmitted IDs.** Record the numerator, denominator, missing IDs, duplicates, invalid packets and unrounded ratio before restarting the app. The target is at least 99% under the agreed controlled conditions. Manual phone testing and ACK totals alone do not establish R6.
