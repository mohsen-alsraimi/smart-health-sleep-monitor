# Standalone Android database

LocalStore opens atlas.db in app-private support storage. SQLCipher uses a random key held through flutter_secure_storage. FULL synchronous transactions, secure deletion, memory temporary storage and foreign keys are enabled. No plaintext fallback. Keep the key separate from the database. Clearing Android storage removes both.

PRAGMA user_version migrations run atomically. Version 1 introduces preferences, devices, measurements, sleep_sessions and scores. Version 2 adds reports with source, UTC bounds, period, creation time and byte size. Version 3 backfills per-source totals and maintains them on insert to avoid scanning all history on each live update. Erase resets the matching totals. Newer versions are rejected. Device serial and address are unique, and the composite device/source foreign key prevents mixing origins. Each packet retains its validated JSON plus nullable query columns. The primary key is device and packet ID. A source/time index supports UTC ranges. Session bounds use observed minima and maxima. Daily health and sleep JSON includes version, coverage, components and weights. Erasing devices cascades to samples and sessions. Scores and report metadata are removed in the same transaction. Profile reset also clears preferences. Reopen after upgrading to verify consent and source counts.

## Optional service schema

# Storage and migrations

Revision 3 adds the test source to users and measurements after revisions 1 and 2. It preserves sim and watch rows. On SQLite it copies the two tables in a transaction, recreates indexes and checks foreign keys. On PostgreSQL it replaces the generated source checks. Stop writers first. Test accounts use separate user IDs, test_ device IDs and test provenance throughout storage and reports. The SQLite v2 upgrade has a regression test. PostgreSQL migration still requires staging verification.

Run `python -m backend.db` from the repo root before serving traffic. SQLite uses data/monitor.db with foreign keys enabled on every connection. For PostgreSQL use a postgresql+psycopg URL and a dedicated schema. Run one migration process under a DDL role with a verified backup. Grant the API role only required table access. Restore a backup for rollback. The revisions ledger applies version 1 (core schema) then 2 (scheduled_reports) in order. Keep shipped migrations stable and append a new explicit change for each upgrade.

|Tables|Purpose|
|---|---|
|users, sessions|Unique normalized email, salted scrypt hash, immutable source and consent timestamp. Expiring session token digests reference owner.|
|devices, measurements|Globally unique provisioned device ID. Device + packet ID primary key. Device, ts, ID index supports ranged reads and pagination. Source and quality checks.|
|sleep_sessions|First and last observed timestamps by device and explicit session ID. No staged-sleep labels.|
|daily_summaries, health_scores, sleep_scores|Owner and UTC midnight primary key. JSON statistics, components, weights, version and score materializations.|
|syncs|Account, receipt time, submitted and inserted counts.|
|reports, scheduled_reports|Audit metadata and a distinct PDF per owner, period and start for scheduled runs. Late packets invalidate intersecting archived periods.|

Ingestion locks the account for writes, verifies device ownership and compares existing payloads before insertion. Insertions, session bounds, day recalculation and receipt share one transaction. A retry after a lost response cannot double-count an identical packet. SQLite serializes writers. Test concurrency with PostgreSQL before any study.

DELETE /data removes device history, associated sessions of sleep, reports, receipts and scores while retaining the login. DELETE /me additionally cascades all sessions. Exported files, other offline clients and backups require separate retention controls. Epoch seconds use signed integer storage and the supported calendar report range is 2020 through 2037. Migrate timestamps to bigint before extending that horizon.
