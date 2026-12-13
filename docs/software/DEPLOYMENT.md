# Pulse Atlas deployment

## Railway API for synthetic tests

Only the FastAPI service is deployed. The installed Android companion remains offline and will never upload its local database. Use a dedicated project and an empty PostgreSQL database. Do not import a personal database or enable human research. Obtain approval for publication and any Railway charges before provisioning resources.

### Dashboard setup

1. Use an approved isolated environment with no additional charges. Stop if Railway requires payment or billable usage. Use an existing empty test database or **New → Database → PostgreSQL** within the approved allowance. Wait for a healthy database. Keep its private connection. Remove unneeded public TCP access. Record the exact service name, usually `Postgres`.
2. Choose **New → Empty Service**, name it `pulse-atlas-api`, and open **Variables**. Add the values in the table. Use **Add Reference** to select the database service's private `DATABASE_URL`. Never paste the resolved password into source, build arguments, logs or screenshots.
3. In API **Settings → Source → Connect Repo**, select `smart-health-sleep-monitor`. Choose **feature/online-app** as the deployment branch. Disable automatic deployments for manual review. Check the staged source and commit before applying changes. Keep **Root Directory** at the repository root. Both Dockerfile and railway.toml are there.
4. Leave custom build, start and pre-deploy commands blank. Use one replica. Confirm Dockerfile detection and the effective `/ready` healthcheck with a 120-second timeout. Deploy the staged changes. For a manual redeploy use **Ctrl+K → Deploy Latest Commit** after checking the selected branch. Check the build, migration and deployment logs.
5. Under **Settings → Networking → Public Networking**, select **Generate Domain** for the API only, using the automatically detected port. Do not add a raw TCP proxy to the API. Keep this environment isolated from untrusted workloads.
6. After the API has a public domain, verify isolation and enable the Railway ingress mode below. Run the public HTTPS checks after the updated deployment is active. Railway deployment healthchecks run at rollout. Arrange separate monitoring for ongoing uptime.

|API variable|Dashboard value|
|---|---|
|ENVIRONMENT|`production`|
|DATABASE_URL|`${{Postgres.DATABASE_URL}}` with the actual service name. Use the private URL.|
|PGSSLMODE|`require` for encrypted synthetic tests. Use `verify-full` when the server has a matching certificate and you have its trusted CA.|
|ALLOW_WATCH|`false` (the image refuses other values)|
|WATCH_OWNERS|`{}` or leave unset|
|TRUST_RAILWAY_INGRESS|Set to `true` only after completing the isolation checks below. Defaults to `false`.|
|FORWARDED_ALLOW_IPS|Delete this variable on Railway. The launcher rejects combining an IP list or wildcard with Railway mode.|
|RAILWAY_PUBLIC_DOMAIN, RAILWAY_ENVIRONMENT_ID, RAILWAY_SERVICE_ID|Railway-provided runtime metadata. Do not override. The public domain must be the exact API hostname without a scheme, port or path.|
|PORT|Leave unset. Railway injects this at runtime.|
|WEB_ORIGIN|Leave unset for API-only tests. For a browser client supply one exact HTTPS origin, without a trailing slash.|

Keep scoring defaults in [SCORING.md](SCORING.md). Session tokens are generated per login and stored as hashes. No shared signing key or committed .env is required. The root .env.example is for local development only.

### Verify the proxy and access policy

Railway's [HTTP edge](https://docs.railway.com/networking/public-networking/specs-and-limits) terminates TLS and replaces client-supplied forwarded host and protocol headers. [Railway support](https://station.railway.com/questions/railway-http-ingress-and-trusted-client-a25955eb) confirms that the socket IP range is unstable and private services can supply identical headers. There is no signed edge identity. The trust boundary is the project environment.

1. In the API service's **Settings → Networking**, confirm the generated HTTPS domain is the sole public path to the API. **No TCP proxy** may route to the API listener. Check for tunnels or other services forwarding arbitrary traffic to its private address.
2. Audit every service and deployment permission in this environment. Only trusted workloads and maintainers may have access. An internal caller could forge the entire header set. Move untrusted workloads to another environment or use an authenticated gateway before enabling this mode. If isolation cannot be ensured, keep the setting off.
3. For the existing deployment keep the current domain. Check that [Railway's runtime variable](https://docs.railway.com/variables/reference) RAILWAY_PUBLIC_DOMAIN is `smart-health-sleep-monitor-production.up.railway.app`. Only this configured hostname is supported. Leave the Docker start command unchanged. Delete FORWARDED_ALLOW_IPS and set TRUST_RAILWAY_INGRESS=true on the API service. Deploy the reviewed feature/online-app revision containing this change. The old revision lacks this switch.
4. The launcher disables Uvicorn proxy processing in Railway mode. The middleware requires one Host and one X-Forwarded-Host matching the domain (optional :443) plus one X-Forwarded-Proto equal to https. It promotes only the request scheme. It never rewrites the client address from forwarded headers. These checks enforce the expected request shape. They cannot authenticate private callers. All normal token, ownership, TLS and synthetic-data checks remain in force.

If the public endpoints still return 400, verify the active commit, actual public domain, launcher and single-edge routing. Never whitelist observed peers or the entire shared IP range. For rollback remove TRUST_RAILWAY_INGRESS and redeploy to restore default loopback-only forwarding. Explicit peer CIDRs remain available for self-managed proxies outside Railway mode.

The sole direct HTTP exception is an unauthenticated GET /ready with Railway's healthcheck hostname and no query string. It returns only readiness. A green deployment alone cannot verify the public HTTPS route. Run these commands in PowerShell after replacing the hostname.

```powershell
$base = 'https://smart-health-sleep-monitor-production.up.railway.app'
Invoke-RestMethod "$base/health"   # alive
Invoke-RestMethod "$base/ready"    # ready
curl.exe -sS -o NUL -w "%{http_code}" "$base/me"   # 401
curl.exe -sS -o NUL -w "%{http_code}" "$base/docs" # 404
```

Use [API.md](API.md) with a disposable synthetic identity, source `sim`, and consent. Submit the same synthetic packet twice, confirm the second adds zero, retrieve history and a PDF, then delete the test account. Never use a real profile or print bearer tokens. Restrict registration and enforce rate limits at ingress before wider access. No production scheduler or external monitoring is provisioned here.

### Startup, failure handling and rollback

The non-root Python 3.12 image runs `python -m backend.serve`. It validates the environment, normalizes postgres:// and postgresql:// to psycopg 3, runs append-only migrations under PostgreSQL transaction advisory locks and starts Uvicorn on 0.0.0.0 and the supplied PORT. A failed migration prevents binding. GET /health checks the process. GET /ready checks database access and revisions 1 through 3. Missing revisions or storage failures return 503. Re-running startup is safe. No persistent app filesystem is needed.

### Private database and certificate checks

Place the API and Postgres in the same project and environment, preferably the same region. Inspect the database service's variable template without revealing its resolved password. Its host should use the private domain, for example `postgres.railway.internal`. Never select DATABASE_PUBLIC_URL. When Railway supplies RAILWAY_ENVIRONMENT_ID, the production opener rejects external hosts and URL query overrides for host, hostaddr or service. Internal DNS is available at runtime, including IPv6-only legacy environments. Keep the DNS name and run migrations at startup. See [Railway private networking](https://docs.railway.com/networking/private-networking/how-it-works).

Railway's private network uses WireGuard. PostgreSQL TLS is additionally enforced. The default `require` encrypts the connection without guaranteeing hostname verification. The stricter of PGSSLMODE and the URL setting wins. For `verify-full`, provision a trusted CA certificate file readable by UID 10001, set PGSSLROOTCERT to its absolute path inside the running container, and verify that the server certificate covers the exact private DNS name. A public API domain certificate does not authenticate Postgres. Confirm the actual database certificate before relying on this mode. Never disable TLS to work around certificate errors. See [PostgreSQL client certificate verification](https://www.postgresql.org/docs/current/libpq-ssl.html).

Investigate connectivity, database TLS, the reference, DDL privileges and lock contention if startup fails. Keep database backups and test restore before deploying migrations. Roll back to a compatible prior image if needed. Rolling back app code does not undo database migrations.

### Reproduce locally

Use the root README environment and `backend/requirements-test.txt` for development. PyMuPDF, pytest and HTTPX2 stay out of the image. The hash-locked Linux x86-64 runtime uses plain Uvicorn for HTTP. When changing runtime pins regenerate the lock with the command in its header and review the diff.

```powershell
./scripts/backend.ps1 test
./scripts/backend.ps1 live
docker build --pull -t pulse-atlas-api .
```

For a local container test keep TRUST_RAILWAY_INGRESS=false. Provide a private, ignored environment file with ENVIRONMENT=production, ALLOW_WATCH=false, DATABASE_URL and PORT=8000. Use a disposable TLS-enabled database reachable from the container. Bind only to loopback with `docker run --rm --env-file .env.railway-test -p 127.0.0.1:8000:8000 pulse-atlas-api`. Probe readiness with `curl.exe -H "Host: healthcheck.railway.app" http://127.0.0.1:8000/ready`. Use an approved TLS proxy for application requests.

Railway references include [service setup](https://docs.railway.com/services), [GitHub deployments](https://docs.railway.com/deployments/github-autodeploys), [PostgreSQL](https://docs.railway.com/databases/postgresql), [proxy headers](https://docs.railway.com/networking/public-networking/specs-and-limits), [healthchecks](https://docs.railway.com/deployments/healthchecks) and [config as code](https://docs.railway.com/config-as-code/reference).

## Standalone Android distribution

Use the root README build and sideload steps. Release application ID is com.team04.smart_health_monitor.offline. No backend, domain, ports, API URL, USB forwarding or network is required. The project uses the development signing key for this academic APK. Preserve the same key for test updates and provision a private signing configuration before distribution. Never commit signing secrets. Changing signing keys can require uninstalling and losing records. Verify release permissions with Android SDK aapt dump permissions. Debug builds allow Flutter tooling traffic.

## Optional legacy service operations

### Self-managed service only

As of revision 3, enabling ALLOW_WATCH alone does not authorize a physical study device.

1. Install pinned backend dependencies under Python 3.12. Migrate a staging database and test backup restoration. Supply DATABASE_URL through a secrets manager using postgresql+psycopg with host verification, set ENVIRONMENT=production and WEB_ORIGIN to the exact HTTPS frontend. Keep ALLOW_WATCH=false. No signing secret is needed for random revocable tokens.
2. Run `python -m backend.db` once, then `python -m uvicorn backend.main:app --host 127.0.0.1 --port 8000 --proxy-headers --forwarded-allow-ips 127.0.0.1`. Terminate TLS at the trusted local proxy. Overwrite forwarded headers, limit request sizes and login rates, restrict /docs and redact logs. Check /health and /ready through HTTPS. Use least-privilege database roles and encrypted disks and backups. Review retention, token expiry, recovery and monitoring with the institution.
3. Run `python -m backend.jobs` daily shortly after UTC midnight using one scheduler, e.g. Windows Task Scheduler with repository working directory and the same environment. It stores yesterday’s report, the previous month on day one and the previous year on January 1. Existing periods are skipped. Late data invalidates affected archives. Requests can always regenerate them. No job is registered on the developer computer.

Watch mode needs a separate approved study environment, institutional review, explicit participant consent, tested BLE bonding and authenticated ownership provisioning. ALLOW_WATCH=true enables account creation and ingest on the server. It is not consent or proof of ethical approval. No paid service or public deployment is required.
