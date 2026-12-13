# Standalone acceptance

From mobile run flutter test, flutter analyze, flutter build apk --debug and flutter build apk --release. Windows tests use the OS SQLite engine on synthetic databases because workstation policy blocks the unsigned SQLCipher DLL. The real opener rejects that engine. Android uses SQLCipher. Check Android cold startup, data recovery after process termination, system lock cancellation and retry, screen lock during reception and local deletion. Never use real records.

From the repository root run .venv\Scripts\python.exe -m tests.offline_vectors with the README Python environment to refresh fixtures. Review changes against the approved algorithm before accepting new outputs. The tests compare complete histories for six Python scenarios and replay exact Windows fragments across database reopen. For report review run flutter test --dart-define=EXPORT_TEST_PDFS=true from mobile. Inspect the nine synthetic files under data for period, provenance, missing values, trends, scores and disclaimer.

On a clean test installation, turn off Wi-Fi and mobile data, re-enable Bluetooth, consent and try the simulator. Load seven days, navigate all chart ranges, create and share a PDF locally, restart and compare counts. Switch to BLE test and follow [the transmitter trial](WINDOWS_TRANSMITTER.md). Compare addresses, unique IDs, ACKs, missing oxygen values and retries during radio loss. Repeat with another app foregrounded and screen locked. Test active-source erase, then reset all and verify onboarding. R6 needs measured radio evidence.

On the Android release, Download saves a PDF to the app-specific external files directory. On recent Android versions use Share to transfer it to another local app or save a user-accessible copy. Profiles and reports use UTC. Built-in PDF fonts substitute ? for non-ASCII nickname characters.

## Optional online reference tests

For the ESP32-C3 transmitter and controlled BLE trials follow [Hardware integration](HARDWARE_INTEGRATION.md). The bench live test constructs UTF-8 fragments in Dart, simulates a retransmission and checks the number of rows returned via authenticated HTTP. It exercises no physical radio. For physical trials choose BLE test mode and capture serial evidence separately.

Use the README environment first. From repository root run

```powershell
.venv\Scripts\python.exe -m pytest -q
.venv\Scripts\python.exe -m tests.live
Set-Location mobile
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze
flutter test
flutter build apk --debug
```

tests.live starts a disposable loopback server on an ephemeral port, exercises the Dart simulator and real HTTP outbox, verifies 24 hourly bins, scores and all three PDF responses, then deletes the temporary account and database. Pytest uses isolated SQLite databases. Inspect synthetic rendered PDFs in pytest temporary directories. Repeat API tests on a dedicated PostgreSQL test database before deployment. The included fixture deliberately uses SQLite.

## R5 regression set

Five score scenarios cover full (96, 99), insufficient components, poor quality, sparse hours and no explicit session (96, unavailable). The latter three missing-data gates suppress scores as specified in SCORING. Nine PDF scenarios cross daily/monthly/yearly with empty, one packet and five valid packets. Check period, provenance, unavailable state, scores, disclaimer and PDF readability. Require every case to pass. Rerun after any scoring or reporting change. Additional tests cover owner isolation, validation, retries, deletion, scheduling, BLE framing, outbox restart, authentication and navigation.

## Offline UI checks

With the phone isolated, repeat the acceptance sequence above on narrow and wide screens with both themes. Deny Bluetooth permissions once, verify recovery, compare saved packets after a force-stop and confirm that replay does not increment the stored count. Verify that the profile lock hides deep navigation routes and that erasing a single source leaves the other source intact.

## Controlled evidence

Use a private CSV in data/ with these optional columns

```csv
hr,hr_ref,spo2,spo2_ref,skin,skin_ref,movement,movement_ref,sent,received,completed
```

Run `python -m backend.validation data/trial.csv`. Leave unused cells empty. Preserve timestamps, reference instrument, firmware, conditions and trial ID separately. Use synthetic bench data until authorized.

* R1–R4 pair by time against a reference. Compare absolute errors and movement label matches. Report paired counts plus any missing readings or exclusions.
* R6 predeclare N unique IDs on one watch and log each under sent. Fix distance, interference, cadence, packet size, ACK timeout, allowed retries and cutoff before transmission. Export received IDs for the same device and interval from paginated /measurements after draining the phone. Log unmatched and repeated IDs. PDR = 100 × unique matched / unique sent. A backend receipt includes sync performance. Log BLE receive events separately to isolate the radio. Repeat across trials.
* R7–R9 record start, end and operating functions, calibrated total mass and strap fixture results. Record dropout and charging events.
* R10 obtain required permission and consent. Give participants identical prompts to find a measurement, explain a score and open a specified report. Predefine time limits and assistance rules. Enter one completed value (1 or 0) per attempted task including failures. Report task-level results, denominator, overall completion and usability issues. Never count widget tests as participants.
