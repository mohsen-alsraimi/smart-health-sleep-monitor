from pathlib import Path
import re
import pytest

from backend.contracts import Packet
from virtual_esp32.protocol import (
    ACK,
    DATA,
    IDENTITY,
    SERVICE,
    Transmitter,
    frames,
    parse_clock,
    sample,
)

UTC = 1735689600
ROOT = Path(__file__).resolve().parents[1]


@pytest.fixture
def tx(tmp_path):
    device = Transmitter(tmp_path / "bench.sqlite")
    try:
        yield device
    finally:
        device.db.close()


def test_contract_matches_firmware_and_flutter():
    firmware = (
        ROOT / "firmware/PlatformIO/Projects/ble-integration-test/src/main.cpp"
    ).read_text(encoding="utf-8")
    for uuid in (SERVICE, DATA, ACK, IDENTITY):
        assert str(uuid) in firmware
    payload = sample(7, UTC, False)
    assert payload.decode() in (ROOT / "mobile/tool/live_test.dart").read_text(
        encoding="utf-8"
    )
    parts = list(frames(payload))
    assert [p[0] for p in parts] == [*range(len(parts) - 1), 128 + len(parts) - 1]
    assert all(1 < len(p) <= 20 for p in parts)
    decoded = Packet.model_validate_json(b"".join(p[1:] for p in parts))
    assert decoded.source == "test" and decoded.spo2 is None
    assert Packet.model_validate_json(sample(1, UTC, False)).spo2 == 98
    assert Packet.model_validate_json(sample(1, UTC, True)).spo2 is None
    assert list(frames(b"abc")) == [b"\x80abc"]
    with pytest.raises(ValueError):
        list(frames(b"x" * 1025))


def test_clock_and_controls(tx):
    tx.tick(1)
    assert tx.head() is None
    for bad in [b"1", b"123456789x", b"1735689901", b"1735689299"]:
        with pytest.raises(ValueError):
            parse_clock(bad, UTC)
    tx.synchronize("one", parse_clock(b"1735689600", UTC), 2)
    tx.tick(2)
    id1, payload, _ = tx.due(2)
    assert payload == sample(1, UTC, False)
    assert tx.acknowledge(id1.encode())
    tx.tick(6.99)
    assert tx.head() is None
    tx.tick(7)
    tx.running = False
    tx.tick(12)
    assert tx.due(12) is None
    tx.running = True
    assert tx.due(12)[1] == sample(2, UTC + 5, False)


def test_retries_and_durable_ownership(tx, tmp_path):
    assert re.fullmatch("test_[a-f0-9]{15}", tx.serial)
    tx.synchronize("one", UTC, 0)
    tx.tick(0)
    key = tx.head()[0].encode()
    with pytest.raises(ValueError):
        tx.acknowledge(key)
    first = tx.due(0)
    for bad in [b"0000000000000002", key + b"\n", b"", key[:10]]:
        with pytest.raises(ValueError):
            tx.acknowledge(bad)
    tx.duplicate = True
    assert not tx.acknowledge(key)
    for due in [5, 15, 35, 65, 95]:
        assert tx.due(due - 0.01) is None
        assert tx.due(due)[:2] == first[:2]
    tx.db.close()
    other = Transmitter(tmp_path / "bench.sqlite")
    try:
        assert other.serial == tx.serial
        with pytest.raises(PermissionError):
            other.synchronize("two", UTC, 0)
        assert other.due(0) is None
        other.synchronize("one", UTC + 100, 0)
        assert other.due(0)[:2] == first[:2]
        assert other.acknowledge(key)
        other.tick(0)
        assert other.head()[0] == "0000000000000002"
    finally:
        other.db.close()
