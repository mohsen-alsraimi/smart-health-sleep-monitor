# Pulse Atlas BLE v1

The Windows virtual ESP32 (distributed separately) implements the same test profile. Windows handles authenticated passkey entry or numeric comparison through the OS. The server also requires a bonded peer and directs notifications only to the synchronized subscriber. The serial-console passkey below applies to the physical test board.

The ESP32-C3 is the peripheral. Android is the central. [Hardware integration](HARDWARE_INTEGRATION.md) covers setup, provisioning, firmware and the R6 procedure. Keep these existing 128-bit UUIDs and the v1 header.

|GATT item|UUID|Operations|
|---|---|---|
|Service|c0400000-bb53-41af-835a-50028bff4010|Advertise the UUID. Put the display name in scan response if needed.|
|Measurements|c0400001-bb53-41af-835a-50028bff4010|Notify with CCCD subscription. One fragment per notification.|
|Acknowledgement|c0400002-bb53-41af-835a-50028bff4010|Write with response. Exactly 16 lowercase ASCII hex characters, no prefix, newline or NUL.|
|Identity and optional UTC|c0400003-bb53-41af-835a-50028bff4010|Read immutable ASCII device ID. When write-with-response is advertised, accept exactly ten ASCII decimal UTC epoch seconds and keep subsequent reads returning the ID.|

The optional clock capability adds no characteristic and leaves read-only v1 implementations supported. On those devices provision UTC independently. Never interpret the clock write as a new identity. Resynchronize on each connection and timestamp at acquisition. Do not retimestamp a backlog or substitute uptime. Use automatic date/time on phone and server. The test transmitter begins sampling only after its first valid UTC write since boot.

## Connection state

1. Scan by service for 15 seconds. Display local name and Android address. Do not use that address as the database key.
2. Connect, rediscover characteristics and verify capabilities every time. Require encrypted, authenticated bonding before reading ID, writing the clock or ACK and delivering notifications. The test device shows a random six-digit passkey on its USB serial console. Keep it private.
3. Read 8â€“64 ASCII characters from [A-Za-z0-9_-]. Use a unique persistent provisioned ID. The bench device uses test_ followed by 15 lowercase hexadecimal digits. Reserve test_ for synthetic peripherals only. Verify the Android bond, account class and device ownership before subscribing. Production firmware should authorize pairing via a physical button and show the passkey on the OLED. Do not rely on the name or ID as proof of possession.
4. Write UTC if supported and subscribe. On disconnect discard partial bytes. Attempt reconnection to the selected Android address after five seconds. Repeat discovery, identity, clock and subscription. Explicit disconnect, sign-out and account changes end monitoring. Select again after an address change or app restart.

## Measurement schema

One compact UTF-8 JSON object, maximum 1,024 bytes, unknown keys rejected. No device field in payload. Device scope comes from the authenticated identity read. JSON numbers must be finite. Transport bounds do not represent clinical reference ranges.

|Key|Required|Type and meaning|
|---|---|---|
|v|Yes|Integer 1|
|source|Yes|String test for bench transmitter, watch for approved physical data. sim is exclusively app-generated and rejected over BLE.|
|id|Yes|String matching ^[0-9a-f]{16}$, monotonically increasing unsigned 64-bit ID. Persist allocation before sending. Never reuse after restart.|
|ts|Yes|Integer UTC Unix seconds from 1577836800, no more than 300 seconds ahead of the receiver or server. Keep below signed 32-bit rollover.|
|quality|Yes|Number 0â€“1 for packet confidence. Default display and score threshold 0.7.|
|sleep|No|String of 1â€“32 ASCII letters, digits, underscore or hyphen for an explicitly marked window.|
|hr|No|Number 1â€“300 BPM|
|spo2|No|Number 0â€“100 percent|
|hrv|No|Number 0â€“2000 ms|
|skin|No|Number âˆ’10 to 60 Â°C from a skin-contact sensor|
|movement|No|Integer 0 resting, 1 moving|
|breathing|No|Number 0â€“100 estimated breaths/min|
|snoring|No|Integer 0 absent, 1 detected in sample interval|

Every optional field may be absent or null. Never use 0 to mean unknown. Suppress an individually unreliable metric even if other channels are usable. A resting state does not establish sleep. No audio, raw optical counts, environmental readings, sound level, email or personal identifiers belong in the payload.

Example synthetic measurement at sequence 7, with missing oxygen

```json
{"v":1,"source":"test","id":"0000000000000007","ts":1735689600,"quality":0.95,"hr":67,"spo2":null,"hrv":47,"skin":34.2,"movement":1,"breathing":14,"snoring":0}
```

Example watch envelope without available derived readings

```json
{"v":1,"source":"watch","id":"0000000000000001","ts":1735689600,"quality":0,"hr":null,"skin":null}
```

## Fragments, queue and retries

* Split encoded bytes before decoding. Each notification carries one unsigned header byte then 1 through MTUâˆ’4 payload bytes. Low seven bits are a zero-based fragment index. High bit marks the final fragment. An unfragmented packet has header 0x80. Three fragments use 0x00, 0x01, 0x82. No padding. Test firmware uses 19-byte chunks at any MTU with 35 ms spacing.
* Send a single ID at a time. Index zero replaces an unfinished partial. Gaps, impossible index 127 without final bit, overflow, malformed UTF-8/JSON, invalid schema and wrong source receive no ACK. Receiver drops an unfinished packet after three seconds without a fragment or on disconnect.
* The app serializes local writes and commits to the account-specific secure outbox before attempting an ACK. If writing fails or the queue is full, retain the peripheral packet. An already accepted identical retry is acknowledged again. A changed payload for an existing ID is a conflict. Android ATT write success is counted separately from the ESP32 receiving that ACK.
* For the example above write ASCII 0000000000000007. Remove only an exact match for the head ID. Retry from index zero after 5, 10, 20, then 30 seconds, capped at 30. Retain ID, timestamp and all values. On resubscription retry the oldest pending packet first. Log loss and overflow separately.
* Server receipts are independent of BLE ACKs. Upload to /devices/{id}/sync in batches of up to 100. The server validates owner and source and enforces (device, packet ID) uniqueness. The queue removes only fully acknowledged batches. Replayed IDs are safe after a lost response or app restart. Investigate 403, 409 and 422 before further collection.
