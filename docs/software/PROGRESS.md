# Team 4 implementation log

## 2026-12-13 · Railway HTTPS ingress correction

Reproduced public HTTPS 400 on /health and /ready with valid TLS on the original deployment. Superseded peer discovery with opt-in environment trust for Railway's HTTP edge. [Deployment steps](DEPLOYMENT.md#verify-the-proxy-and-access-policy) require trusted private services and no direct TCP exposure. Proxy headers cannot prove edge identity. No IP ranges or individual addresses were added.

60 backend tests, both live API scenarios, 33 Flutter tests, Flutter analysis and debug APK build passed. A loopback-only Uvicorn smoke test with simulated Railway metadata and headers and a temporary PostgreSQL 17 instance verified public-style and internal probes, HTTP rejection, authentication, watch rejection, synthetic data operations, concurrent migrations and TLS hostname checks. The real environment isolation and updated public responses still require verification at rollout.

## 2026-12-13 · Phase 2 deployment checks

The feature-branch deployment uses a private Railway database hostname and honors the stricter PostgreSQL TLS setting from the URL or PGSSLMODE. The production probe accepts Railway's hostname with or without a port. Tests reject a lookalike hostname, query strings, authorization headers, other routes and untrusted forwarded headers.

All 47 backend tests and both live API scenarios passed. A disposable PostgreSQL 17 test with a temporary CA and a loopback-only application listener accepted the matching certificate and rejected a hostname mismatch. Concurrent migrations, HTTP probe behavior, authentication, synthetic ingestion, replay handling, scoring and PDF generation passed. Flutter regression tests passed (33), with clean static analysis.

The [Railway guide](DEPLOYMENT.md) covers the dashboard checks still required. No live Railway environment was provisioned. Docker build, private DNS resolution, the managed certificate and actual proxy peer allowlist remain deployment checks.

## 2026-12-13 · Railway Phase 1 preparation

Branch `feature/online-app` starts at the offline checkpoint `56c2058`. The offline application and firmware are unchanged. No cloud project, service, commit or deployment was created. The existing deletion of docs/team-test.md is outside this change.

- Added the Python 3.12 non-root Docker image definition, restricted build context, Linux hash lock, separate test dependencies, startup launcher and schema-validated railway.toml. [Deployment guide](DEPLOYMENT.md) covers dashboard setup, secret references, trusted proxies, healthchecks and rollback.
- Production requires PostgreSQL with TLS. Standard PostgreSQL URLs select psycopg 3. Startup serializes migration transactions and binds the runtime port only after success. The Railway launcher refuses watch mode. Direct HTTP is limited to the internal readiness check. Public HTTPS depends on verified proxy peers.
- Verified 23 hash-pinned Linux x86-64 runtime packages using uv platform resolution and installation. Ran 46 pytest cases successfully with isolated test dependencies and again through the existing Windows launcher. The older environment warns about Starlette's HTTPX fallback and has incomplete optional dependencies for PyMuPDF 2.2. The isolated set uses HTTPX2 and PyMuPDF 1.28.2. No existing packages were replaced.
- A temporary PostgreSQL 17 cluster on loopback with a temporary certificate and verify-full passed concurrent migrations, revision checks, dynamic port startup, HTTP rejection, trusted HTTPS forwarding, internal readiness, blocked watch registration, synthetic registration, device enrollment, duplicate ingestion, scores of 96 and 99, and PDF generation. The smoke harness restricted the listener to loopback and simulated proxy headers. Temporary storage was removed on shutdown.
- Regression checks passed for both live API scenarios, all 33 Flutter tests, flutter analyze and the debug APK build. No Flutter functionality changed.
- Pending verification includes an actual Docker build (no local container runtime), Railway edge addresses and HTTPS, managed database TLS and restore, resource limits, registration abuse controls and continuous monitoring. Use synthetic data only. Deployment and spending require separate approval.

## 2026-12-13 · Standalone Android release

The standalone release supersedes earlier online-client instructions. Android package com.team04.smart_health_monitor.offline installs separately. No automatic import from the earlier package. No changes to FastAPI, Windows virtual transmitter or ESP32 firmware for this conversion.

* Both debug and release APK builds passed. The release uses development signing. Android SDK tools verified v2 signing, API 24 minimum, arm64-v8a, armeabi-v7a and x86_64, and no Internet permission. SQLCipher is bundled for Android.
* 33 Flutter tests passed, static analysis clean. Six complete Python history comparisons including all five R5 cases and a mixed-quality boundary fixture. Nine synthetic PDF cases parsed successfully with PyMuPDF. Python reference regressions passed with 29 pytest cases and two live integration cases. Windows host tests use system SQLite for synthetic data and verify plaintext engine rejection by the app opener.
* Installed the release in a temporary Pixel 7 emulator with airplane mode on, mobile data and Wi-Fi off, Bluetooth adapter ON and no active default network. First-run synthetic consent, direct dashboard, 168 simulated samples, force-stop, cold recovery, weekly statistics and scores, monthly PDF preview and save succeeded. PyMuPDF verified the Android export with 161/168 quality-qualified samples and seven scored days. After source deletion and cold restart the dashboard showed zero records.
* Windows peripheral check passed on the laptop with all protected characteristics. Replayed actual Windows-generated fragments through Dart, checked ACK visibility through another SQLite connection, duplicates, conflicts, nullable values and reconnect after reopen. This checks software compatibility only.
* Pending real phone re-test with this APK, radio interruptions, Bluetooth permissions, authenticated pairing, sustained background collection, screen lock, optional PIN/biometrics, system sharing and R6. No clinical, participant or physical delivery results are inferred.

## Earlier online implementation history

### Plan and inputs

1. Inspect repository, pending changes, proposal, Assignment 2 and firmware.
2. Establish storage and contracts, then implement authentication, ingestion and analytics.
3. Integrate scoring, reports, simulated and BLE transport, durable sync and Flutter views.
4. Exercise regressions, build packages and document physical validation.

The branch was feature/mobile-app. The Flutter starter and mobile proposal were untracked. docs/team-test.md had already been removed locally. Preserve that state and the firmware. The reviewed external documents were the Team 4 commented Assignment 1 and Team04_Assignment2_Analysis.pdf. No document copies or private study records are committed.

## Implemented

* Three database revisions, account-scoped APIs, domain checks, device registration, sessions, time aggregation and experimental scoring.
* Isolated ESP32-C3 transmitter, authenticated BLE v1 setup, optional UTC write, device-owner mapping, per-device diagnostics and Android connected-device foreground service. See [physical test procedures](HARDWARE_INTEGRATION.md).
* Calendar reports with archived scheduled runs and late-data invalidation.
* Android BLE v1 client, Web and Android simulator, per-account queue, visible source labeling and Material UI.
* R1–R10 traceability, CSV validation utility, deployment and integration guides.

## Local verification

### Windows virtual ESP32

The Realtek Wireless Bluetooth Adapter reported peripheral support and radio ON. The Windows check created the v1 service, verified all three characteristic properties and encryption plus authentication settings, observed STARTED and stopped the advertisement. No Android phone was connected for over-the-air verification. The PowerShell launcher and [bench guide](WINDOWS_TRANSMITTER.md) are separate from the physical firmware and mobile application.

After adding the transmitter, 29 Python tests passed including simulated GATT requests, protected access decisions, replay and durable queue checks. Flutter analysis was clean, 15 Flutter tests and two live loopback tests passed and the Android debug APK rebuilt. The prior component results below predate this addition. Physical pairing, actual phone reception, reconnection and R6 remain unverified.

### Previous component checks

|Check|Result|
|---|---|
|Python 3.12, isolated SQLite|25 pytest cases passed, including v2 upgrade and test account isolation. Starlette warns about eventual deprecation of the HTTPX TestClient adapter.|
|R5 software subset|5 fixed score and 9 PDF scenarios passed, including missing and low-quality data. Synthetic yearly page rendered and visually reviewed.|
|Live transport|Two disposable-account tests passed against Uvicorn and SQLite. The simulator checked scores and PDFs. A synthetic fragmented packet and replay checked the receiver, ACK and one stored row without a radio.|
|Flutter Test|15 passed including diagnostics navigation, ID gaps, duplicate ACK, stale connections, malformed fragments and offline replay.|
|PlatformIO|esp32c3 build succeeded with Espressif32 6.10.0 and NimBLE-Arduino 1.4.3. No board flashed.|
|Android BLE debug build|Built with API_URL=http://127.0.0.1:8000 for USB reverse. Earlier emulator observations below predate the BLE update.|
|Static analysis|flutter analyze reported no issues.|
|Android launch|Temporary Pixel 7 AVD installed the APK. Initial activity wait timed out. On a fresh run ActivityTaskManager confirmed MainActivity displayed after 42.467 seconds with software graphics. The screenshot showed onboarding behind an Android “System UI isn't responding” dialog. Full interactive device testing remains open.|
|Packaging|Debug APK built against Android SDK 37. Web release compilation checked with https://example.invalid. Rebuild with a real endpoint for deployment.|

## Remaining work

* Provision a study environment and test production PostgreSQL, concurrent writers, restore, TLS proxy and private signing. No production deployment or OS scheduler was configured.
* Verify secure BLE pairing, sensor processing, buffering and reconnect on physical ESP32-C3 hardware. Device enrollment needs authenticated proof of possession before any real study.
* BME approval of experimental formulas, study approvals and consent precede human data. Run all controlled trials in TESTING.md. No assertion of physiological accuracy, packet delivery target, battery runtime, mass, strap fit or usability.
* Exercise sustained storage, device-specific permission prompts, locked-screen monitoring, Doze, downloaded file retention and the platform share sheet on target phones. No R6 result has been measured.
