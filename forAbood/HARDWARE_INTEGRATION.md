# Pulse Atlas â€¢ ESP32-C3 and Android bench guide

If the board is unavailable, use the Windows laptop peripheral (distributed separately) instead of flashing firmware. It works with the same Android BLE test account and receiver. A Windows trial cannot validate physical ESP32 performance.

Use a **separate test board** or obtain the hardware team's agreement before flashing. Upload replaces the image on that board. No upload is required to compile. The existing idp-proto project is untouched. Use only synthetic data until institutional approval and applicable informed consent are in place.

## 1. Compile the isolated transmitter

Run PowerShell at the repository root. The project uses the same lolin_c3_mini ESP32-C3 board profile as idp-proto, Arduino USB CDC, Espressif32 6.10.0 and NimBLE-Arduino 1.4.3. Use a data-capable USB cable. The first build downloads dependencies.

```powershell
$pio = "$HOME\.platformio\penv\Scripts\pio.exe"
$project = "forAbood/ble-integration-test"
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

## 2. Prepare the API and Android phone

Stop old workers and back up any existing database before migration. The launcher applies schema v3. Existing logins retain their source and history. Keep ALLOW_WATCH=false for bench work. No watch enrollment entry is needed for a test account. Use a clean test account for each independent bench device and retain that login for reconnects. First registration binds a test ID to one owner. Sign-out does not release it.

```powershell
./scripts/backend.ps1 serve
```

### USB debug setup

Enable USB debugging on the phone, authorize the workstation and keep the phone connected. Use a second PowerShell terminal in the repository root.

```powershell
$adb = "$env:LOCALAPPDATA\Android\sdk\platform-tools\adb.exe"
& $adb devices
& $adb reverse tcp:8000 tcp:8000
& $adb install -r mobile/build/app/outputs/flutter-apk/app-debug.apk
```

If several devices are present, add -s PHONE_SERIAL immediately after $adb to each command. The debug APK targets http://127.0.0.1:8000 through the USB reverse rule. Check http://127.0.0.1:8000/ready in the phone browser. Reapply reverse after unplugging or rebooting. The emulator-only address 10.0.2.2 is inappropriate for a physical phone. Remove forwarding after testing with `& $adb reverse --remove tcp:8000`.

### Untethered local network

Use a trusted HTTPS hostname resolving to the workstation's private LAN address on the phone, for example api-lab.your-domain.example with your own DNS name and matching certificate. Both devices need reachability on the same private network. Limit firewall access to the test network. Use a valid chain trusted by Android. Do not disable certificate checks. From the root, with the private key outside Git, replace the placeholders and start one TLS listener instead of the USB server.

```powershell
./scripts/backend.ps1 migrate
if (Test-Path .venv\pure) { $env:PYTHONPATH = "$PWD\.venv\pure" }
.venv\Scripts\python.exe -m uvicorn backend.main:app --host 192.168.1.20 --port 8443 --ssl-certfile C:\certs\fullchain.pem --ssl-keyfile C:\certs\server.key
```

In a second terminal build and install the matching APK. Check /ready from the phone over HTTPS first.

```powershell
Set-Location mobile
flutter build apk --debug --dart-define=API_URL=https://api-lab.your-domain.example:8443
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

Rebuild the USB variant with `flutter build apk --debug --dart-define=API_URL=http://127.0.0.1:8000`. A changed URL has a separate credential and queue namespace. Drain pending packets before switching. For production use a managed HTTPS endpoint, PostgreSQL, ENVIRONMENT=production, a private release signing key and an explicit HTTPS API_URL as described in deployment guide (distributed separately). Do not deploy debug signing keys, raw LAN HTTP, or serial passkey output.

## 3. Pair and inspect

1. Sign out of any app simulator session. Create an account with a new email and choose **ESP32 BLE test Â· synthetic**. Leave watch study mode disabled. Check that the header says BLE TEST.
2. Turn on Bluetooth, verify automatic phone time and open **Settings â†’ Watch & sync â†’ BLE diagnostics**. Press Scan for watches. On Android 12+ grant nearby devices. On older Android grant location while using the app and enable location services. No location is recorded. Allow notifications to see the active monitoring indicator on Android 13+.
3. Select **Pulse Atlas TEST** by address. Enter the serial passkey if prompted. If the protected read fails, pair in Android Bluetooth Settings and reconnect. Check the connected ID against the board console. An Android bond and initial online authorization are required. Reuse the original account on later runs. If Android has cached an older GATT schema, forget that test bond and pair again.
4. Expect UTC sent, then a valid packet, local queue entry, ATT ACK and backend receipt. The serial console should show TEST TX and TEST ACK for the same ID. Compare the first accepted ID and nullable fields with the diagnostics JSON. Today should refresh without manual reload. Every seventh oxygen reading should be absent. Check that history and reports label the data as synthetic.
5. Use r and verify a duplicate and an additional ACK write without a second unique measurement. Use d and check that the same identity reconnects, synchronizes UTC and resubscribes. A changed Android address requires a new selection. To test an incomplete frame, disconnect while the board is fragmenting a packet. The app should never acknowledge a partial payload.
6. Stop the backend after successful pairing. Keep the app process running. Observe local queue growth and continued BLE ACKs. Restart the server and check that the queue drains automatically. Compare /measurements with TX IDs. Test a restart with pending packets, then retry an upload. Reopening the app recovers the durable queue. The first device authorization after a fresh start requires connectivity.
7. With the link connected, lock the phone for a timed interval. Record screen state, battery policy, Doze, interruptions and TX/ACK logs. Unlock and compare IDs, dashboard and queue. Repeat with Bluetooth toggled and another app foregrounded. The connectedDevice foreground service raises process priority while monitoring. Android can suspend timers or terminate the process. Swiping away the task, force-stop, reboot and activity destruction are outside guaranteed collection. Reopen and reconnect. No automatic boot start, permanent wake lock or native independent collector is installed.
8. Tap Disconnect and confirm the notification disappears and reconnect attempts stop. Pause the transmitter with s. The 120-entry board RAM FIFO spans roughly ten minutes at five-second cadence. Full FIFO skips new samples with a serial warning. Power loss clears pending packets, while device identity and next ID persist in NVS. The phone's secure queue holds up to 2,000 packets subject to device storage. Storage failure withholds ACK.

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
* After study approval only, the administrator may enable ALLOW_WATCH=true, register a consented study user, copy the immutable account ID from Profile and set WATCH_OWNERS in the server environment, for example `WATCH_OWNERS={"unit_0001":"ACCOUNT_ID_FROM_PROFILE"}`. Restart the API. Both registration and ingestion verify the mapping and database ownership. Never use the email or access token as the device identifier. Access to a provisioned account does not cryptographically attest the sensor. Evaluate device keys and signed provenance before real deployment.
* Test accounts use source test and test_ IDs. Simulator accounts use source sim and have no BLE intake. Never repurpose a test ID or relabel stored packets. The app hides raw JSON for watch data and logs no health payloads. Use synthetic trials for debugging.

## 5. R6 controlled packet delivery trial

Predeclare the trial conditions, expected distinct packet count N, fixed separation, radio environment, phone/OS, board build, 5 s cadence, retry policy, disconnect schedule and observation cutoff. Run a clean baseline separately from fault injection. Start a fresh login and record the first **TX** ID. Keep a redacted serial trace without passkeys. Count distinct TX IDs only, excluding RETRY and ACK lines. Use s to stop new generation and wait for the defined cutoff. If the planned count is not reached, mark the trial incomplete and record skipped samples, resets and buffer saturation.

For contiguous IDs enter the initial 16-digit hexadecimal ID and actual distinct TX count in BLE diagnostics. The formula is 100 Ã— distinct locally stored IDs in the transmitted interval / distinct transmitted IDs. Missing equals transmitted minus matched. Without a known interval the app shows internal gaps only. An ACK write indicates an Android write response. Check the board's matching ACK lines separately. Counters are in memory per device and reset on logout/process restart. Save evidence before leaving.

For non-contiguous runs reconcile sets externally. Export /measurements filtered by device and timestamps, paging until exhausted after the queue drains. Populate private CSV columns sent,received using distinct TX IDs and received IDs in the same encoding and run `python -m backend.validation data/trial.csv`. This checks end-to-end delivery including server sync. Record BLE-only results separately. Include N, numerator, lost IDs, retries, invalid packets, duplicates, delays and exact unrounded ratio. The R6 target is â‰¥99% under the agreed controlled conditions. Compilation, software fixtures and ACK counts alone cannot establish it.
