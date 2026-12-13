"""Entrypoint for the synthetic Railway deployment."""

import ipaddress
import os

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
    peers = []
    for item in env.get("FORWARDED_ALLOW_IPS", "127.0.0.1,::1").split(","):
        network = ipaddress.ip_network(item.strip())
        if not network.prefixlen:
            raise RuntimeError("Proxy trust cannot cover every address")
        peers.append(str(network))
    return port, peers


def main():
    port, peers = settings(os.environ)
    from . import db
    from .main import app

    db.migrate()
    uvicorn.run(
        app,
        host="0.0.0.0",
        port=port,
        proxy_headers=True,
        forwarded_allow_ips=peers,
        access_log=False,
        server_header=False,
    )


if __name__ == "__main__":
    main()
