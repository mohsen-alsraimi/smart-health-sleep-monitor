# Multi-Sensor Health and Sleep Monitoring Smartwatch

**Team 4 · Pulse Atlas Offline** runs entirely on Android. Academic prototype with no clinical validation. Use synthetic data only.

## Install and run

Transfer **mobile/build/app/outputs/flutter-apk/app-release.apk** to the phone and open the trusted file in Files. Launch **Pulse Atlas Offline**, review consent, choose BLE test or Simulator and open the dashboard. No server, registration, network, USB or debugging is needed. Settings lets you switch sources, enable the phone lock or erase local data. This package installs alongside the old app. Existing online records and queues stay in the old system.

Build from the repository root with Flutter and Android SDK installed.

```powershell
Set-Location mobile
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

## FastAPI development on Windows

See [Railway setup](docs/software/DEPLOYMENT.md) for the synthetic API deployment. For local tests, install `backend/requirements-test.txt` in the existing environment. It includes the runtime dependencies. The Android companion stays offline.

With the environment already installed, run `./scripts/backend.ps1 serve` to migrate the local database and start the API. Use `./scripts/backend.ps1 test` or `./scripts/backend.ps1 live` for verification. The launcher detects the optional pure-Python libraries automatically. Equivalent manual commands follow.

Use the existing .venv and Flutter installation. Run from the repository root. On a clean checkout only, create the environment with `py -3.12 -m venv .venv` and install dependencies with `.venv\Scripts\python.exe -m pip install -r backend/requirements.txt`. Optionally copy .env.example to .env without replacing an existing file. The default SQLite database is under data/.

```powershell
if (Test-Path .venv\pure) { $env:PYTHONPATH = "$PWD\.venv\pure" }
.venv\Scripts\python.exe -m backend.db
.venv\Scripts\python.exe -m uvicorn backend.main:app --host 127.0.0.1 --port 8000
```

On this workstation Windows Application Control rejected the compiled SQLAlchemy extension. A pure-Python build is already in .venv/pure. If the same problem occurs on another machine, use `$env:DISABLE_SQLALCHEMY_CEXT='1'` followed by `.venv\Scripts\python.exe -m pip install --target .venv/pure --no-deps --no-binary sqlalchemy SQLAlchemy==2.1.10` and set PYTHONPATH as above in each backend terminal.

Open [API explorer](http://127.0.0.1:8000/docs) when working on the optional service. The standalone Android app does not use API_URL.

## Physical ESP32 bench testing

**Without a board on Windows 11** run `.\scripts\virtual-esp32.ps1 -Check` to check the Bluetooth peripheral, then `.\scripts\virtual-esp32.ps1` to advertise. Follow the [virtual ESP32 phone setup](docs/software/WINDOWS_TRANSMITTER.md) for authenticated pairing, terminal commands and fault injection.

See [Hardware integration](docs/software/HARDWARE_INTEGRATION.md) for the separate BLE test transmitter, physical phone setup, pairing code, diagnostic counters and controlled R6 trial. Choose **BLE test** and open **Watch & storage → BLE diagnostics**.

## Try the simulator

Choose Simulator and tap **Load 7 simulated days**. Open **Watch & storage** for streaming and fault injection. Inspect History, tap the score rings or open Reports and choose a complete past UTC day. Sparse days may have no score.

## Engineering references

* [Architecture](docs/software/ARCHITECTURE.md) and [API](docs/software/API.md)
* [Database migrations](docs/software/DATABASE.md) and [deployment](docs/software/DEPLOYMENT.md)
* [BLE handoff](docs/software/BLE_PROTOCOL.md) and [experimental scoring](docs/software/SCORING.md)
* [R1–R10 matrix](docs/software/REQUIREMENTS.md), [tests](docs/software/TESTING.md) and [progress](docs/software/PROGRESS.md)

## Team notes

Keep teammates informed of important changes here and coordinate completed work on development branches. The original proposal and mobile planning notes remain in proposal.md and docs/mobile/PROPOSAL.md. Firmware projects remain under firmware/PlatformIO/Projects/.
