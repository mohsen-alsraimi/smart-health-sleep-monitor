from datetime import date
from backend.jobs import run
from tests.test_api import client, SYNC, packets


def test_scheduled(client):
    assert run(date(2026, 1, 1)) == 3
    assert run(date(2026, 1, 1)) == 0
    r = client.get("/reports/yearly?anchor=2025-12-01")
    assert r.content.startswith(b"%PDF")
    assert client.post(SYNC, json={"packets": packets()}).is_success
    assert run(date(2026, 1, 1)) == 1
