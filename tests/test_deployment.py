"""Deployment policy tests. No external database or real credentials required."""

from pathlib import Path
import tomllib

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import text
from uvicorn.middleware.proxy_headers import ProxyHeadersMiddleware

from backend import db, serve
from backend.main import app
from tests.test_api import client

DOMAIN = "atlas-test.up.railway.app"
RAILWAY = {
    "ENVIRONMENT": "production",
    "TRUST_RAILWAY_INGRESS": "true",
    "RAILWAY_ENVIRONMENT_ID": "fixture-environment",
    "RAILWAY_SERVICE_ID": "fixture-service",
    "RAILWAY_PUBLIC_DOMAIN": DOMAIN,
}
EDGE = {"x-forwarded-proto": "https", "x-forwarded-host": DOMAIN}


@pytest.mark.parametrize(
    "key,value",
    [
        ("TRUST_RAILWAY_INGRESS", "yes"),
        ("RAILWAY_SERVICE_ID", ""),
        ("RAILWAY_ENVIRONMENT_ID", ""),
        ("RAILWAY_PUBLIC_DOMAIN", ""),
        ("RAILWAY_PUBLIC_DOMAIN", "https://example.org"),
        ("RAILWAY_PUBLIC_DOMAIN", "*.example.org"),
        ("RAILWAY_PUBLIC_DOMAIN", "api.railway.internal"),
        ("RAILWAY_PUBLIC_DOMAIN", "healthcheck.railway.app"),
        ("FORWARDED_ALLOW_IPS", "*"),
        ("FORWARDED_ALLOW_IPS", "127.0.0.1"),
        ("ALLOW_WATCH", "true"),
    ],
)
def test_railway_invalid_config(key, value):
    with pytest.raises(RuntimeError):
        serve.settings({**RAILWAY, key: value})


def test_railway_launcher_disables_uvicorn_proxy_handling(monkeypatch):
    monkeypatch.delenv("FORWARDED_ALLOW_IPS", raising=False)
    for k, v in RAILWAY.items():
        monkeypatch.setenv(k, v)
    monkeypatch.setenv("ALLOW_WATCH", "false")
    monkeypatch.setattr(app.state, "railway_domain", None, raising=False)
    monkeypatch.setattr(db, "migrate", lambda: None)
    options = {}
    monkeypatch.setattr(serve.uvicorn, "run", lambda app, **kw: options.update(kw))
    serve.main()
    assert app.state.railway_domain == DOMAIN
    assert options["proxy_headers"] is False
    assert options["forwarded_allow_ips"] == []


def test_railway_edge_contract(client, monkeypatch):
    monkeypatch.setattr(db, "production", True)
    base = "http://" + DOMAIN
    # Default mode does not infer trust from headers or platform-like names.
    assert client.get(base + "/health", headers=EDGE).status_code == 400
    monkeypatch.setattr(app.state, "railway_domain", DOMAIN, raising=False)
    for peer in ("192.0.2.9", "198.51.100.17", "2001:db8::4"):
        with TestClient(app, base_url=base, client=(peer, 35189)) as edge:
            for endpoint in ("/health", "/ready"):
                response = edge.get(endpoint, headers=EDGE)
                assert response.status_code == 200
                assert "strict-transport-security" in response.headers
                assert response.headers["cache-control"] == "no-store"
            assert edge.get("/me", headers=EDGE).status_code == 401
            assert edge.get("http://healthcheck.railway.app/ready").status_code == 200
            assert edge.get("http://healthcheck.railway.app/me").status_code == 400
    assert client.get(base + "/me", headers=EDGE).status_code == 200
    redirect = client.get(
        base + "/health/",
        headers={
            **EDGE,
            "forwarded": "host=attacker.invalid;proto=http",
            "x-forwarded-for": "203.0.113.3",
        },
        follow_redirects=False,
    )
    assert redirect.headers["location"] == f"https://{DOMAIN}/health"
    for headers in (
        {},
        {"x-forwarded-proto": "https"},
        {"x-forwarded-host": DOMAIN},
        {**EDGE, "x-forwarded-proto": "http"},
        {**EDGE, "x-forwarded-proto": "http, https"},
        {**EDGE, "host": "api.railway.internal"},
        {**EDGE, "x-forwarded-host": DOMAIN + ".example.org"},
        {**EDGE, "x-forwarded-host": DOMAIN + ":8080"},
        {**EDGE, "x-forwarded-host": DOMAIN + ",other.example.org"},
        [*EDGE.items(), ("x-forwarded-proto", "https")],
        [*EDGE.items(), ("x-forwarded-host", DOMAIN)],
    ):
        assert client.get(base + "/me", headers=headers).status_code == 400


@pytest.mark.parametrize("scheme", ["postgres", "postgresql", "postgresql+psycopg"])
def test_railway_postgres_url(scheme):
    url = db.database_url(
        f"{scheme}://demo:a%40b%3Ac%2Fd@[::1]:5432/lab?application_name=atlas", True
    )
    assert url.drivername == "postgresql+psycopg"
    assert url.password == "a@b:c/d"
    assert url.host == "::1" and url.database == "lab"
    assert url.query == {"application_name": "atlas", "sslmode": "require"}
    assert (
        db.database_url("postgresql://host/db?sslmode=verify-full", True).query[
            "sslmode"
        ]
        == "verify-full"
    )


@pytest.mark.parametrize(
    "url",
    [
        "sqlite:///data.db",
        "postgresql://host/db?sslmode=disable",
        "postgresql://host/db?sslmode=prefer",
        "postgresql:///db",
        "",
    ],
)
def test_production_database_fails_closed(url):
    with pytest.raises(RuntimeError):
        db.database_url(url, True)


def test_private_dns_and_strict_tls_policy():
    internal = "postgresql://postgres.railway.internal:5432/railway"
    for suffix in ("", "?sslmode=require", "?sslmode=verify-ca"):
        url = db.database_url(
            internal + suffix, True, railway=True, sslmode="verify-full"
        )
        assert url.query["sslmode"] == "verify-full"
    for invalid in (
        "postgresql://public.example.org/db",
        internal + "?host=public.example.org",
        internal + "?hostaddr=192.0.2.3",
    ):
        with pytest.raises(RuntimeError):
            db.database_url(invalid, True, railway=True)
    with pytest.raises(RuntimeError):
        db.database_url(internal, True, sslmode="disable")


def test_railway_probe_and_proxy_trust(client, monkeypatch):
    monkeypatch.setattr(db, "production", True)
    probe = "http://healthcheck.railway.app"
    assert client.get(probe + "/ready").status_code == 400
    client.headers.pop("authorization")
    assert client.get(probe + "/ready").status_code == 200
    assert client.get(probe + ":45321/ready").status_code == 200
    assert client.get(probe + "/ready?extra=1").status_code == 400
    assert client.get(probe + ".example.org/ready").status_code == 400
    assert client.get(probe + "/health").status_code == 400
    assert client.get(probe + "/me").status_code == 400
    assert client.post(probe + "/ready").status_code == 400
    assert client.get("/ready").status_code == 400
    headers = {"x-forwarded-proto": "https"}
    wrapped = ProxyHeadersMiddleware(app, trusted_hosts=["192.0.2.3/32"])
    with TestClient(wrapped, client=("192.0.2.4", 8000)) as direct:
        assert direct.get("/health", headers=headers).status_code == 400
    with TestClient(wrapped, client=("192.0.2.3", 8000)) as proxy:
        assert proxy.get("/health").status_code == 400
        assert proxy.get("/me", headers=headers).status_code == 401
        ready = proxy.get("/ready", headers=headers)
        assert ready.status_code == 200
        assert ready.headers["cache-control"] == "no-store"
    with db.engine.begin() as c:
        c.execute(text("DELETE FROM revisions WHERE version=2"))
    assert client.get(probe + "/ready").status_code == 503
    assert client.get("https://testserver/health").status_code == 200


@pytest.mark.parametrize(
    "setting,value",
    [
        ("ENVIRONMENT", "development"),
        ("ALLOW_WATCH", "true"),
        ("PORT", "65536"),
        ("PORT", "0"),
        ("FORWARDED_ALLOW_IPS", "*"),
        ("FORWARDED_ALLOW_IPS", "::/0"),
    ],
)
def test_unsafe_startup_settings(setting, value):
    with pytest.raises((RuntimeError, ValueError)):
        serve.settings({"ENVIRONMENT": "production", setting: value})


def test_migrate_before_bind(monkeypatch):
    monkeypatch.delenv("TRUST_RAILWAY_INGRESS", raising=False)
    monkeypatch.setenv("ENVIRONMENT", "production")
    monkeypatch.setenv("ALLOW_WATCH", "false")
    monkeypatch.setenv("PORT", "45321")
    monkeypatch.setenv("FORWARDED_ALLOW_IPS", "192.0.2.3")
    calls = []
    monkeypatch.setattr(db, "migrate", lambda: calls.append("migrate"))
    monkeypatch.setattr(serve.uvicorn, "run", lambda app, **kw: calls.append(kw))
    serve.main()
    assert calls[0] == "migrate"
    assert calls[1]["host"] == "0.0.0.0" and calls[1]["port"] == 45321
    assert calls[1]["forwarded_allow_ips"] == ["192.0.2.3/32"]

    def fail():
        raise RuntimeError("migration failed")

    monkeypatch.setattr(db, "migrate", fail)
    with pytest.raises(RuntimeError, match="migration failed"):
        serve.main()
    assert len(calls) == 2


def test_railway_config():
    root = Path(__file__).resolve().parents[1]
    config = tomllib.loads((root / "railway.toml").read_text())
    assert config["deploy"]["healthcheckPath"] == "/ready"
    assert config["build"]["builder"] == "DOCKERFILE"
    dockerfile = (root / config["build"]["dockerfilePath"]).read_text()
    assert "FROM python:3.12-" in dockerfile
    assert 'CMD ["python", "-m", "backend.serve"]' in dockerfile
    assert "USER 10001:10001" in dockerfile
    assert "ALLOW_WATCH=false" in dockerfile
