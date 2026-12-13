"""Entrypoint for the synthetic Railway deployment."""

import ipaddress
import os
import re

import uvicorn


def settings(env):
    if (
        env.get("ENVIRONMENT") != "production"
        or env.get("ALLOW_WATCH", "false") != "false"
    ):
        raise RuntimeError(
            "This image requires ENVIRONMENT=production and ALLOW_WATCH=false"
        )
    port = int(env.get("PORT", "8000"))
    if not 1 <= port <= 65535:
        raise RuntimeError("Invalid PORT")
    trust = env.get("TRUST_RAILWAY_INGRESS", "false")
    if trust not in ("true", "false"):
        raise RuntimeError("TRUST_RAILWAY_INGRESS must be true or false")
    if trust == "true":
        if env.get("FORWARDED_ALLOW_IPS"):
            raise RuntimeError("Remove FORWARDED_ALLOW_IPS for Railway ingress")
        if not env.get("RAILWAY_ENVIRONMENT_ID") or not env.get("RAILWAY_SERVICE_ID"):
            raise RuntimeError("Railway ingress requires Railway runtime metadata")
        domain = env.get("RAILWAY_PUBLIC_DOMAIN", "").lower()
        label = r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"
        if (
            len(domain) > 253
            or not re.fullmatch(rf"(?:{label}\.)+[a-z]{{2,63}}", domain)
            or domain.endswith(".internal")
            or domain == "healthcheck.railway.app"
        ):
            raise RuntimeError("Configure a valid public Railway domain")
        return port, [], domain
    peers = []
    for item in env.get("FORWARDED_ALLOW_IPS", "127.0.0.1,::1").split(","):
        network = ipaddress.ip_network(item.strip())
        if not network.prefixlen:
            raise RuntimeError("Proxy trust cannot cover every address")
        peers.append(str(network))
    return port, peers, None


def main():
    port, peers, domain = settings(os.environ)
    from . import db
    from .main import app

    # Keep the original socket peer. Never let Uvicorn process arbitrary XFF
    # or change the scheme before the Railway-specific checks run.
    app.state.railway_domain = domain
    db.migrate()
    uvicorn.run(
        app,
        host="0.0.0.0",
        port=port,
        proxy_headers=domain is None,
        forwarded_allow_ips=peers,
        access_log=False,
        server_header=False,
    )


if __name__ == "__main__":
    main()
