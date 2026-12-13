# Pulse Atlas Offline

The release APK runs on Android without an Internet permission. Install it alongside the legacy client. There is no automatic import, upload or dependency on the optional FastAPI service.

## Flow

1. MainActivity protects the screen and hosts the BLE service and Android authentication prompt. Flutter opens SQLCipher with a random 256-bit key in Android secure storage. It refuses a missing key for an existing file or an unavailable cipher. Backup is disabled.
2. Welcome records local consent, an optional nickname and a synthetic source. Later starts restore the dashboard. When enabled, the system PIN, pattern, password or biometric prompt protects UI access on startup and after backgrounding. The collector retains database access for locked-screen reception.
3. The simulator generates sim packets. In test mode the user selects a peripheral, completes authenticated pairing, and the protected identity read and Android bond check precede local address pinning, time synchronization and subscription. Real watch mode is unavailable.
4. Frames and Receiver validate BLE v1, serialize writes and retry ACKs. LocalStore commits validated packets and derived state in a transaction. Identical retransmissions are safe across restarts. Monitor refreshes the UI from local data. There is no upload queue. The foreground service remains tied to the app process.
5. SQL aggregation and scoring.dart serve History and Today. local_report.dart draws vector charts and produces PDFs from a local snapshot. Reports saves metadata, previews in memory and exports on request. Exported files are outside database protection.

## Boundaries

One profile per installation. Switch sources to stop monitoring and reload that source. Privacy can erase the active source or the entire profile. Android bonds and external copies are separate. App removal, loss of keys or phone loss may permanently lose records. Local enrollment does not establish global device ownership. Android reports bond status, and the peripheral must enforce authenticated encryption. There is no remote attestation.

Windows host tests inject synthetic SQLite only. To inspect the Android encryption gate, see LocalStore.encrypted and the release startup path. The optional backend, lib/api.dart and tool/live_test.dart remain a reference and regression harness. They are outside the Android entry point. The standalone target is Android. No web or cloud fallback is provided.
