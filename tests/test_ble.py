import pymupdf
from sqlalchemy import create_engine, select
from sqlalchemy.schema import CreateTable
from backend import db
from tests.test_api import LOGIN, packets, client


def test_bench_isolation(client):
    device = dict(id="test_000000000000001", label="Pulse Atlas TEST")
    assert client.post("/devices", json=device).status_code == 403
    account = client.post(
        "/register",
        json=dict(LOGIN, email="bench@example.org", source="test", consent=True),
    ).json()
    client.headers["Authorization"] = "Bearer " + account["token"]
    assert (
        client.post("/devices", json=dict(id="other123", label="Watch")).status_code
        == 403
    )
    assert client.post("/devices", json=device).is_success
    path = "/devices/" + device["id"] + "/sync"
    for source in ("sim", "watch"):
        assert (
            client.post(
                path, json={"packets": [dict(packets()[0], source=source)]}
            ).status_code
            == 403
        )
    p = dict(packets()[0], source="test", spo2=None)
    assert client.post(path, json={"packets": [p]}).json()["added"] == 1
    assert client.post(path, json={"packets": [p]}).json()["added"] == 0
    assert client.get("/measurements").json()[0]["source"] == "test"
    doc = pymupdf.open(stream=client.get("/reports/daily?anchor=2025-01-01").content)
    assert "BLE TEST / SYNTHETIC DATA" in doc[0].get_text()
    client.headers["Authorization"] = (
        "Bearer " + client.post("/login", json=LOGIN).json()["token"]
    )
    assert client.get("/measurements").json() == []


def test_unprovisioned_watch(client, monkeypatch):
    monkeypatch.setenv("ALLOW_WATCH", "true")
    monkeypatch.setenv("WATCH_OWNERS", "{}")
    account = client.post(
        "/register",
        json=dict(LOGIN, email="study@example.org", source="watch", consent=True),
    ).json()
    client.headers["Authorization"] = "Bearer " + account["token"]
    assert (
        client.post("/devices", json=dict(id="other123", label="Watch")).status_code
        == 403
    )


def test_v2_upgrade_preserves_ownership_and_measurements(tmp_path, monkeypatch):
    engine = create_engine("sqlite:///" + str(tmp_path / "v2.sqlite"))
    monkeypatch.setattr(db, "engine", engine)
    with engine.begin() as c:
        c.exec_driver_sql("CREATE TABLE revisions (version INTEGER PRIMARY KEY)")
        c.exec_driver_sql("INSERT INTO revisions VALUES(1),(2)")
        for table in db.schema.sorted_tables:
            c.exec_driver_sql(
                str(CreateTable(table).compile(engine)).replace(",'test'", "")
            )
            for idx in table.indexes:
                idx.create(c)
        c.execute(
            db.users.insert().values(
                id="owner",
                email="fixture@example.org",
                source="sim",
                password="fixture",
                consented=1,
            )
        )
        c.execute(db.devices.insert().values(owner="owner", id="fixture1", label="sim"))
        c.execute(
            db.samples.insert().values(
                device="fixture1",
                id="0000000000000001",
                source="sim",
                ts=1735689600,
                quality=0.9,
            )
        )
    db.migrate()
    db.migrate()
    with engine.begin() as c:
        assert c.exec_driver_sql("PRAGMA foreign_keys").scalar() == 1
        assert c.scalar(select(db.samples.c.device)) == "fixture1"
        assert c.scalar(select(db.devices.c.owner)) == "owner"
        c.execute(db.users.delete())
        assert c.scalar(select(db.samples.c.device)) is None
    engine.dispose()
