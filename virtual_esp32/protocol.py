"""Pulse Atlas BLE v1. Independently testable without a Bluetooth radio."""

from __future__ import annotations

import hashlib
import json
import secrets
import sqlite3
from pathlib import Path
from uuid import UUID

SERVICE, DATA, ACK, IDENTITY = (
    UUID(f"c040000{n}-bb53-41af-835a-50028bff4010") for n in range(4)
)
PERIOD = 5
CAPACITY = 120
RETRY = (5, 10, 20, 30)


def sample(n: int, utc: int, missing: bool) -> bytes:
    if not 0 < n < 2**64 or not 1577836800 <= utc <= 2147483647:
        raise ValueError("Check sequence and UTC")
    packet = dict(
        v=1,
        source="test",
        id=f"{n:016x}",
        ts=utc,
        quality=0.95,
        hr=60 + n % 20,
        spo2=None if missing or n % 7 == 0 else 98,
        hrv=40 + n % 15,
        skin=34.2,
        movement=n % 2,
        breathing=14,
        snoring=0,
    )
    return json.dumps(packet, separators=(",", ":")).encode()


def frames(payload: bytes):
    if not 1 <= len(payload) <= 1024:
        raise ValueError("Invalid packet size")
    for offset in range(0, len(payload), 19):
        header = offset // 19 | (128 if offset + 19 >= len(payload) else 0)
        yield bytes([header]) + payload[offset : offset + 19]


def parse_clock(raw: bytes, local: int) -> int:
    if len(raw) != 10 or not raw.isdigit():
        raise ValueError("Expected ten UTC digits")
    utc = int(raw)
    if not 1577836800 <= utc <= 2147483647 or abs(utc - local) > 300:
        raise ValueError("Check automatic date and time on both devices")
    return utc


class Transmitter:
    """Keep identity, peer binding, sequence and in-flight bytes across restarts."""

    def __init__(self, path: Path):
        self.db = sqlite3.connect(path, timeout=1)
        self.db.execute("PRAGMA locking_mode=EXCLUSIVE")
        with self.db:
            self.db.execute(
                "CREATE TABLE IF NOT EXISTS identity (slot INTEGER PRIMARY KEY, serial TEXT, seq TEXT, peer TEXT)"
            )
            self.db.execute(
                "INSERT OR IGNORE INTO identity VALUES(1,?,'0',NULL)",
                ("test_" + secrets.token_hex(8)[:15],),
            )
            self.db.execute(
                "CREATE TABLE IF NOT EXISTS pending (id TEXT PRIMARY KEY,payload BLOB, attempts INTEGER)"
            )
        self.serial, self.peer = self.db.execute(
            "SELECT serial,peer FROM identity WHERE slot=1"
        ).fetchone()
        self.running = True
        self.missing = self.duplicate = self.cut = False
        self.clock_offset = None
        self.next_sample = self.next_send = 0.0

    def allowed(self, peer):
        return (
            self.peer is None or self.peer == hashlib.sha256(peer.encode()).hexdigest()
        )

    def synchronize(self, peer: str, utc: int, now: float):
        if not self.allowed(peer):
            raise PermissionError("A different phone owns this identity")
        if self.peer is None:
            digest = hashlib.sha256(peer.encode()).hexdigest()
            with self.db:
                self.db.execute("UPDATE identity SET peer=? WHERE slot=1", (digest,))
            self.peer = digest
        self.clock_offset = utc - now
        self.next_send = now

    def tick(self, now: float):
        if not self.running or self.clock_offset is None or now < self.next_sample:
            return
        self.next_sample = now + PERIOD
        if self.db.execute("SELECT count(*) FROM pending").fetchone()[0] >= CAPACITY:
            print("TEST queue full. Skipping sample.")
            return
        with self.db:
            n = int(self.db.execute("SELECT seq FROM identity").fetchone()[0]) + 1
            payload = sample(n, int(self.clock_offset + now), self.missing)
            self.db.execute("UPDATE identity SET seq=?", (str(n),))
            self.db.execute("INSERT INTO pending VALUES(?,?,0)", (f"{n:016x}", payload))

    def head(self):
        return self.db.execute(
            "SELECT id,payload,attempts FROM pending ORDER BY id LIMIT 1"
        ).fetchone()

    def due(self, now: float):
        if not self.running or now < self.next_send or self.clock_offset is None:
            return None
        row = self.head()
        if row:
            key, payload, attempts = row
            with self.db:
                self.db.execute(
                    "UPDATE pending SET attempts=attempts+1 WHERE id=?", (key,)
                )
            self.next_send = now + RETRY[min(attempts, 3)]
            return row
        return None

    def acknowledge(self, raw: bytes):
        row = self.head()
        if not row or not row[2] or row[0].encode() != raw:
            raise ValueError("Unexpected ACK")
        if self.duplicate:
            self.duplicate = False
            return False
        with self.db:
            self.db.execute("DELETE FROM pending WHERE id=?", (row[0],))
        self.next_send = 0
        return True
