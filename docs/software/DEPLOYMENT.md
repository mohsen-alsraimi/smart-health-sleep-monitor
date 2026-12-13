# Standalone Android distribution

Use the root README build and sideload steps. Release application ID is com.team04.smart_health_monitor.offline. No backend, domain, ports, API URL, USB forwarding or network is required. The project uses the development signing key for this academic APK. Preserve the same key for test updates and provision a private signing configuration before distribution. Never commit signing secrets. Changing signing keys can require uninstalling and losing records. Verify release permissions with Android SDK aapt dump permissions. Debug builds allow Flutter tooling traffic.

## Optional legacy service operations

# Deployment preparation

As of revision 3, enabling ALLOW_WATCH alone does not authorize a physical study device.

1. Install pinned backend dependencies under Python 3.12. Migrate a staging database and test backup restoration. Supply DATABASE_URL through a secrets manager using postgresql+psycopg with host verification, set ENVIRONMENT=production and WEB_ORIGIN to the exact HTTPS frontend. Keep ALLOW_WATCH=false. No signing secret is needed for random revocable tokens.
2. Run `python -m backend.db` once, then `python -m uvicorn backend.main:app --host 127.0.0.1 --port 8000 --proxy-headers --forwarded-allow-ips 127.0.0.1`. Terminate TLS at the trusted local proxy. Overwrite forwarded headers, limit request sizes and login rates, restrict /docs and redact logs. Check /health and /ready through HTTPS. Use least-privilege database roles and encrypted disks and backups. Review retention, token expiry, recovery and monitoring with the institution.
3. Run `python -m backend.jobs` daily shortly after UTC midnight using one scheduler, e.g. Windows Task Scheduler with repository working directory and the same environment. It stores yesterday’s report, the previous month on day one and the previous year on January 1. Existing periods are skipped. Late data invalidates affected archives. Requests can always regenerate them. No job is registered on the developer computer.

Watch mode needs a separate approved study environment, institutional review, explicit participant consent, tested BLE bonding and authenticated ownership provisioning. ALLOW_WATCH=true enables account creation and ingest on the server. It is not consent or proof of ethical approval. No paid service or public deployment is required.
