# Windows virtual ESP32 • Pulse Atlas BLE TEST

The laptop replaces only the peripheral. The phone still discovers, pairs, writes UTC, subscribes, commits to encrypted SQLite and acknowledges. The transmitter has no API client, credentials or access to the backend database. Choose BLE test mode. No ESP32 or second Android phone is required on a supported laptop.

## Run on this laptop

Open PowerShell at the repository root. Windows Bluetooth must be on. The optional check briefly advertises the service, verifies the three protected characteristics and stops without accepting measurements or pairing requests at the application layer.

```powershell
.\scripts\virtual-esp32.ps1 -Check
```

The existing .venv has the Windows bindings. On another Windows 11 workstation with Python 3.12 in .venv, run `.\scripts\virtual-esp32.ps1 -Setup -Check` once. Only use Setup if dependencies are missing. Use the Windows Terminal or VS Code interactive PowerShell terminal, not a redirected input stream.

1. Install [Pulse Atlas Offline](../../README.md) and stop any previous companion still connected to the transmitter.
2. Run `.\scripts\virtual-esp32.ps1` from the root. Leave the terminal open.
3. Review consent and choose **BLE test** on the phone. You can switch sources in Settings.
4. Open **Settings → Watch & storage → BLE diagnostics → Scan for watches**. Grant Nearby devices on Android 12+ or location on older Android. Select the Windows laptop. Windows controls the local name. It may appear as the PC name or the app's generic Pulse Atlas label. No laptop rename is needed. Turn off other bench peripherals if identification is ambiguous.
5. Complete the Windows and Android system pairing dialogs. Compare matching numeric codes on both screens or enter the code shown by the OS. Never approve an unexpected prompt. Unlike the board, Windows handles the passkey. There is no hardcoded or automatically accepted PIN. If the initial protected read fails, open Windows Bluetooth settings, pair the same laptop and phone using the system dialogs and retry the scan. A classic-only bond or unauthenticated link is insufficient. Keep protection enabled.
6. Verify the terminal's test_ identifier matches **Connected ID**, then look for UTC sync, notification subscription, TX and ACK. Return to **Today** for live updates. **BLE diagnostics** shows decoded values, quality, saved count, unique IDs, duplicates and ACKs. Open History after the first commit. An empty dashboard before UTC and subscription is expected.

## Keyboard controls

Use one key in the transmitter terminal, without Enter.

|Key|Effect|
|---|---|
|S|Start or resume. Generation starts automatically after the first authenticated UTC write.|
|P|Pause sampling and new sends. Keep the bond and queue. An in-flight ACK can still finish.|
|M|Toggle missing oxygen on every new packet. Normally every seventh packet omits oxygen via null.|
|R|Ignore the next matching ACK once. Expect a byte-identical retry, a duplicate in diagnostics and only one database row.|
|I|Interrupt the next packet after its first fragment. The receiver discards it after timeout. Expect no ACK until the full retry.|
|D|Exit the GATT server process and restart it after ten seconds. Windows controls the underlying Bluetooth link. If Android holds a stale connection, disconnect and rescan. For actual radio loss toggle phone Bluetooth separately.|
|Q|Stop and withdraw the service. Ctrl+C also exits. Restart with the same command.|

## Behavior and limits

* [BLE v1](BLE_PROTOCOL.md) specifies the four unchanged UUIDs. The server verifies encrypted authenticated protection on all three local characteristics. It checks the Windows bond and targets only the subscribed session that read identity and supplied the clock. Windows manages the pairing ceremony. See [Microsoft's GATT server overview](https://learn.microsoft.com/en-us/windows/uwp/devices-sensors/gatt-server).
* The synthetic payload matches the ESP32 test firmware. Every five seconds it includes HR, SpO2, HRV, skin temperature, movement, estimated breathing and snoring flag 0. All packets use source test. Phone and Windows time must agree within five minutes. The 19-byte fragments use the original final-bit framing, 35 ms spacing and 5/10/20/30-second retry schedule. After an outage the FIFO may drain faster than one packet per five seconds.
* A separate local file under ignored data/virtual-esp32.sqlite stores a random test ID, a hash of the bound peer ID, the sequence and up to 120 pending synthetic packets. Full queue skips new samples. Only one transmitter process should run. First successful clock sync pins this identity to that paired phone. Keep the file private and stable. After reinstallation or re-pairing a changed device ID may require provisioning a fresh test identity. Stop the transmitter, archive the state file privately and start a new bench run. A changed serial on a pinned address requires clearing the old local enrollment. Erasing the source also erases its readings.
* Enable airplane mode, then re-enable Bluetooth. Check saved counts, ACKs, duplicates, interruption and cold restart recovery. Delivery counters are session-local. Select the transmitter again after process exit.
* Windows STARTED confirms local advertising only. Confirm discovery, protected pairing, reconnect, screen-lock operation and TX/ACK behavior with the phone. This does not demonstrate real ESP32 radio performance or R6. Do not publish pairing codes, logs containing identifying information or local state.
