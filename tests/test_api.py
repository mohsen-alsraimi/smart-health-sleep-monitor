import pytest, pymupdf
from sqlalchemy import create_engine, event
from fastapi.testclient import TestClient
from backend.main import app, db

DAY = 1735689600
DEVICE = "synthetic001"
SYNC = f"/devices/{DEVICE}/sync"
HISTORY = f"/history?start={DAY}&end={DAY+86400}"
LOGIN = dict(email="test@example.com", password="test only passphrase")


def packets():
    return [
        dict(
            v=1,
            id=f"{i:016x}",
            source="sim",
            ts=DAY + i * 3600,
            quality=0.9,
            hr=65,
            hrv=60,
            spo2=99,
            skin=34,
            movement=0,
            sleep="s1",
            snoring=0,
        )
        for i in range(5)
    ]


@pytest.fixture
def client(tmp_path, monkeypatch):
    engine = create_engine("sqlite:///" + str(tmp_path / "tests.sqlite"))
    event.listen(engine, "connect", lambda c, _: c.execute("pragma foreign_keys=on"))
    monkeypatch.setattr(db, "engine", engine)
    monkeypatch.setenv("ALLOW_WATCH", "false")
    db.migrate()
    db.migrate()
    with TestClient(app) as api:
        assert api.get("/ready").is_success
        r = api.post("/register", json=dict(**LOGIN, consent=True))
        assert r.status_code == 201, r.text
        api.headers["Authorization"] = "Bearer " + r.json()["token"]
        assert api.post("/devices", json=dict(id=DEVICE, label="Sim")).is_success
        yield api
    engine.dispose()


def test_auth(client):
    assert client.post("/logout").is_success
    assert client.get("/me").status_code == 401
    assert (
        client.post("/login", json=dict(LOGIN, password="bad password")).status_code
        == 401
    )
    assert client.post("/login", json=LOGIN).is_success
    assert (
        client.post("/register", json=dict(**LOGIN, consent=False)).status_code == 403
    )
    assert (
        client.post(
            "/register", json=dict(**LOGIN, source="watch", consent=True)
        ).status_code
        == 403
    )


def test_sync(client):
    p = packets()
    assert client.post(SYNC, json=dict(packets=p + p)).json()["added"] == 5
    assert client.post(SYNC, json=dict(packets=p)).json()["added"] == 0
    assert len(client.get("/measurements").json()) == 5
    assert client.post(SYNC, json=dict(packets=[dict(p[0], hr=71)])).status_code == 409
    for invalid in [
        dict(hr=-1),
        dict(spo2=101),
        dict(quality=2),
        dict(audio="x"),
        dict(v=2),
        dict(movement=True),
    ]:
        assert (
            client.post(SYNC, json=dict(packets=[dict(p[0], **invalid)])).status_code
            == 422
        )
    assert (
        client.post(SYNC, json=dict(packets=[dict(p[0], source="watch")])).status_code
        == 403
    )
    assert client.delete("/data").is_success
    assert client.get("/measurements").json() == []
    assert client.get(HISTORY).json()["health"] == []
    assert client.delete("/me").is_success
    assert client.get("/me").status_code == 401


def test_isolation(client):
    assert client.post(SYNC, json=dict(packets=packets())).is_success
    token = client.post(
        "/register", json=dict(LOGIN, email="other@example.org", consent=True)
    ).json()["token"]
    client.headers["Authorization"] = "Bearer " + token
    assert client.get("/measurements").json() == []
    assert client.get(HISTORY).json()["total"] == 0
    assert client.post(SYNC, json=dict(packets=packets())).status_code == 404
    assert (
        client.post("/devices", json=dict(id=DEVICE, label="Other")).status_code == 404
    )
    assert (
        "0 of 0 packets"
        in pymupdf.open(stream=client.get("/reports/daily?anchor=2025-01-01").content)[
            0
        ].get_text()
    )


@pytest.mark.parametrize(
    "case,expected",
    [
        ("full", (96, 99)),
        ("missing", (None, None)),
        ("low", (None, None)),
        ("sparse", (None, None)),
        ("awake", (96, None)),
    ],
)
def test_r5_scores(client, case, expected):
    p = packets()
    if case == "low":
        p = [dict(x, quality=0.1) for x in p]
    if case == "missing":
        p = [dict(x, hr=None, spo2=None, snoring=None, hrv=None) for x in p]
    if case == "sparse":
        p = p[:3]
    if case == "awake":
        p = [dict(x, sleep=None) for x in p]
    assert client.post(SYNC, json=dict(packets=p)).is_success
    result = client.get(HISTORY).json()
    assert tuple(result[k][0]["value"] for k in ("health", "sleep")) == expected


@pytest.mark.parametrize("period", ["daily", "monthly", "yearly"])
@pytest.mark.parametrize("mode", ["empty", "partial", "full"])
def test_r5_pdf(client, period, mode, tmp_path):
    if mode != "empty":
        assert client.post(
            SYNC, json=dict(packets=packets()[: 1 if mode == "partial" else 5])
        ).is_success
    r = client.get(f"/reports/{period}?anchor=2025-01-01")
    assert r.content.startswith(b"%PDF")
    doc = pymupdf.open(stream=r.content)
    t = doc[0].get_text()
    for phrase in [
        "SIMULATED DATA",
        period.title(),
        "Experimental",
        "Academic prototype",
        "96.0 / 100" if mode == "full" else "Unavailable",
    ]:
        assert phrase in t
    doc[0].get_pixmap().save(str(tmp_path / "report.png"))


def test_hourly_coverage_late_samples_and_range(client):
    p = packets()
    late = dict(p[0], id="f" * 16, ts=DAY + 1, hr=71)
    assert client.post(SYNC, json={"packets": p}).is_success
    assert client.post(SYNC, json={"packets": [late]}).is_success
    r = client.get(HISTORY).json()
    assert [x["ts"] for x in r["points"]] == [x["ts"] for x in p]
    assert r["points"][0]["hr"] == 68
    assert r["metrics"]["hr"] == dict(avg=66, count=6, min=65, max=71, buckets=5)
    assert client.get(f"/history?start={DAY+1}&end={DAY+86400}").status_code == 422


def test_watch_cannot_mix_simulation(client, monkeypatch):
    monkeypatch.setenv("ALLOW_WATCH", "true")
    body = dict(
        LOGIN, email="synthetic-watch@example.org", consent=True, source="watch"
    )
    account = client.post("/register", json=body).json()
    token = account["token"]
    import json

    monkeypatch.setenv("WATCH_OWNERS", json.dumps({"testwatch": account["id"]}))
    client.headers["Authorization"] = "Bearer " + token
    assert client.post("/devices", json=dict(id="testwatch", label="Test")).is_success
    path = "/devices/testwatch/sync"
    assert client.post(path, json={"packets": packets()}).status_code == 403
    assert client.get("/measurements").json() == []
    assert client.post(
        path, json={"packets": [dict(packets()[0], source="watch")]}
    ).is_success
    assert client.get(HISTORY).json()["source"] == "watch"
    monkeypatch.setenv("ALLOW_WATCH", "false")
    assert (
        client.post(
            path, json={"packets": [dict(packets()[1], source="watch")]}
        ).status_code
        == 403
    )


def test_https_only_in_production(client, monkeypatch):
    monkeypatch.setattr(db, "production", True)
    assert client.get("/health").status_code == 400
    assert client.get("https://testserver/health").is_success
