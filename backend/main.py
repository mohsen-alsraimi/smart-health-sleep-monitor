import hashlib, os, re, secrets, time, json
from datetime import date, timedelta
from typing import Annotated, Literal
from fastapi import FastAPI, Depends, HTTPException, Request, Response, Query
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy import select, func, text
from sqlalchemy.exc import IntegrityError, SQLAlchemyError
from . import db
from .contracts import Login, Registration, Device, Batch
from .analytics import DAY, history, refresh, owned, quality
from .report import render

app = FastAPI(
    title="Team 4 • Monitor",
    version="1.0",
    openapi_url=None if db.production else "/openapi.json",
)
origin = os.getenv("WEB_ORIGIN", "" if db.production else "http://localhost:7357")
if db.production and origin and not origin.startswith("https://"):
    raise RuntimeError("WEB_ORIGIN must be an HTTPS origin")
app.add_middleware(
    CORSMiddleware,
    allow_origins=[origin] if origin else [],
    allow_methods=["GET", "POST", "DELETE"],
    allow_headers=["Authorization", "Content-Type"],
)


def readiness_probe(request: Request):
    hosts = request.headers.getlist("host")
    return (
        request.method == "GET"
        and request.scope["path"] == "/ready"
        and len(hosts) == 1
        and re.fullmatch(r"healthcheck\.railway\.app(?::[0-9]{1,5})?", hosts[0].lower())
        and "authorization" not in request.headers
        and not request.scope["query_string"]
    )


def railway_https(request: Request, domain: str) -> bool:
    # Trust comes from a sealed Railway environment, never from the headers
    # themselves. Public ingress overwrites these two forwarded fields.
    if request.headers.getlist("x-forwarded-proto") != ["https"]:
        return False
    for name in ("host", "x-forwarded-host"):
        values = request.headers.getlist(name)
        if len(values) != 1 or values[0].lower() not in (domain, domain + ":443"):
            return False
    return True


@app.middleware("http")
async def transport(request: Request, call_next):
    if db.production and not readiness_probe(request):
        domain = getattr(request.app.state, "railway_domain", None)
        if domain is not None:
            if not railway_https(request, domain):
                return Response(status_code=400)
            request.scope["scheme"] = "https"
        elif request.scope["scheme"] != "https":
            return Response(status_code=400)
    response = await call_next(request)
    response.headers["Cache-Control"] = "no-store"
    if db.production and request.scope["scheme"] == "https":
        response.headers["Strict-Transport-Security"] = "max-age=31536000"
    return response


@app.exception_handler(RequestValidationError)
async def validation(_, exc):
    return JSONResponse(
        {
            "detail": "Check "
            + ", ".join(".".join(map(str, x["loc"])) for x in exc.errors()[:4])
        },
        422,
    )


@app.exception_handler(SQLAlchemyError)
async def unavailable(_, exc):
    return JSONResponse({"detail": "Storage unavailable. Retry shortly."}, 503)


def now():
    return int(time.time())


def uuid():
    return secrets.token_hex(16)


def digest(token):
    return hashlib.sha256(token.encode()).hexdigest()


def password(value, salt):
    return (
        salt
        + ":"
        + hashlib.scrypt(
            value.encode(), salt=bytes.fromhex(salt), n=2**15, r=8, p=2, maxmem=67108864
        ).hex()
    )


def connection():
    with db.engine.begin() as c:
        yield c


Conn = Annotated[object, Depends(connection, scope="function")]
Auth = Annotated[HTTPAuthorizationCredentials, Depends(HTTPBearer())]


def current(c: Conn, auth: Auth):
    u = (
        c.execute(
            select(db.users)
            .join(db.sessions)
            .where(
                db.sessions.c.id == digest(auth.credentials),
                db.sessions.c.expires > now(),
            )
        )
        .mappings()
        .first()
    )
    if not u:
        raise HTTPException(401, "Sign in again")
    return u


User = Annotated[dict, Depends(current)]


def profile(u):
    return {k: u[k] for k in ("id", "email", "source")}


def issue(c, u):
    token = secrets.token_urlsafe(32)
    c.execute(
        db.sessions.insert().values(
            id=digest(token), owner=u["id"], expires=now() + 7 * DAY
        )
    )
    return dict(token=token, **profile(u))


@app.get("/health")
def live():
    return {"status": "alive"}


@app.get("/ready")
def ready(c: Conn):
    if list(c.scalars(text("SELECT version FROM revisions ORDER BY version"))) != [
        1,
        2,
        3,
    ]:
        raise HTTPException(503)
    return {"status": "ready"}


@app.post("/register", status_code=201)
def register(body: Registration, c: Conn):
    if not body.consent or (
        body.source == "watch" and os.getenv("ALLOW_WATCH") != "true"
    ):
        raise HTTPException(
            403, "Consent required. Watch research must be enabled by the institution."
        )
    u = dict(
        id=uuid(),
        email=body.email.lower(),
        password=password(body.password, uuid()),
        source=body.source,
        consented=now(),
    )
    try:
        c.execute(db.users.insert().values(**u))
    except IntegrityError:
        raise HTTPException(409, "Account unavailable")
    return issue(c, u)


@app.post("/login")
def login(body: Login, c: Conn):
    u = (
        c.execute(select(db.users).where(db.users.c.email == body.email.lower()))
        .mappings()
        .first()
    )
    candidate = password(body.password, u["password"].split(":")[0] if u else uuid())
    if not u or not secrets.compare_digest(candidate, u["password"]):
        raise HTTPException(401, "Check email and password")
    return issue(c, u)


@app.post("/logout")
def logout(c: Conn, auth: Auth):
    c.execute(db.sessions.delete().where(db.sessions.c.id == digest(auth.credentials)))
    return {"signed_out": True}


@app.get("/me")
def me(u: User, c: Conn):
    return dict(
        **profile(u),
        last_sync=c.scalar(
            select(func.max(db.syncs.c.ts)).where(db.syncs.c.owner == u.id)
        ),
        min_quality=quality,
    )


@app.delete("/me")
def delete(u: User, c: Conn):
    c.execute(db.users.delete().where(db.users.c.id == u.id))
    return {"deleted": True}


@app.delete("/data")
def purge(u: User, c: Conn):
    for table in (
        db.devices,
        db.syncs,
        db.reports,
        db.archive,
        db.health,
        db.sleep,
        db.summaries,
    ):
        c.execute(table.delete().where(table.c.owner == u.id))
    return {"deleted": True}


@app.get("/devices")
def list_devices(u: User, c: Conn):
    return [
        dict(r)
        for r in c.execute(
            select(db.devices.c.id, db.devices.c.label).where(
                db.devices.c.owner == u.id
            )
        ).mappings()
    ]


def check(c, u, device):
    if not c.scalar(
        select(db.devices.c.id).where(
            db.devices.c.id == device, db.devices.c.owner == u.id
        )
    ):
        raise HTTPException(404, "Device unavailable")


def authorize_source(u, device):
    if device.startswith("test_") != (u.source == "test"):
        raise HTTPException(403, "Device and account sources differ")
    owners = json.loads(os.getenv("WATCH_OWNERS", "{}"))
    if u.source == "watch" or device in owners:
        if (
            u.source != "watch"
            or os.getenv("ALLOW_WATCH") != "true"
            or owners.get(device) != u.id
        ):
            raise HTTPException(403, "Watch not provisioned for this account")


@app.post("/devices")
def register_device(body: Device, u: User, c: Conn):
    authorize_source(u, body.id)
    if c.scalar(select(db.devices.c.id).where(db.devices.c.id == body.id)):
        check(c, u, body.id)
    else:
        try:
            c.execute(db.devices.insert().values(owner=u.id, **body.model_dump()))
        except IntegrityError:
            raise HTTPException(409, "Device unavailable")
    return body


@app.post("/devices/{device}/sync")
def ingest(device: str, body: Batch, u: User, c: Conn):
    authorize_source(u, device)
    if u.source == "watch" and os.getenv("ALLOW_WATCH") != "true":
        raise HTTPException(403, "Research disabled")
    # Serialize per account so a late packet cannot overwrite a more recent summary.
    c.execute(
        db.users.update()
        .where(db.users.c.id == u.id)
        .values(consented=db.users.c.consented)
    )
    check(c, u, device)
    pending = {}
    for p in body.packets:
        if p.source != u.source:
            raise HTTPException(403, "Wrong data source")
        row = dict(device=device, **p.model_dump(exclude={"v"}))
        if pending.setdefault(p.id, row) != row:
            raise HTTPException(409, "Packet ID conflict")
    s = db.samples.c
    for existing in c.execute(
        select(db.samples).where(s.device == device, s.id.in_(pending.keys()))
    ).mappings():
        if pending.pop(existing.id) != dict(existing):
            raise HTTPException(409, "Packet ID conflict")
    if pending:
        c.execute(db.samples.insert(), list(pending.values()))
        for name in {x["sleep"] for x in pending.values()} - {None}:
            a, b = c.execute(
                select(func.min(s.ts), func.max(s.ts)).where(
                    s.device == device, s.sleep == name
                )
            ).one()
            c.execute(
                db.nights.delete().where(
                    db.nights.c.device == device, db.nights.c.name == name
                )
            )
            c.execute(
                db.nights.insert().values(
                    device=device, name=name, first_ts=a, last_ts=b
                )
            )
        for day in {x["ts"] // DAY * DAY for x in pending.values()}:
            c.execute(
                db.archive.delete().where(
                    db.archive.c.owner == u.id,
                    db.archive.c.start <= day,
                    db.archive.c.stop > day,
                )
            )
            refresh(c, u.id, day)
    ts = now()
    c.execute(
        db.syncs.insert().values(
            id=uuid(), owner=u.id, ts=ts, received=len(body.packets), added=len(pending)
        )
    )
    return dict(added=len(pending), ack=[p.id for p in body.packets], ts=ts)


@app.get("/measurements")
def measurements(
    u: User,
    c: Conn,
    start: int = 0,
    end: int = 2147483647,
    limit: int = Query(100, ge=1, le=1000),
    offset: int = Query(0, ge=0),
    device: str | None = None,
):
    s = db.samples.c
    q = select(db.samples).join(db.devices).where(owned(u.id, start, end))
    if device:
        q = q.where(s.device == device)
    return [
        dict(r)
        for r in c.execute(
            q.order_by(s.ts.desc(), s.device, s.id).limit(limit).offset(offset)
        ).mappings()
    ]


@app.get("/history")
def analytics(start: int, end: int, u: User, c: Conn):
    if (
        not 0 <= start < end <= 2147483647
        or start % DAY
        or end % DAY
        or end - start > 3660 * DAY
    ):
        raise HTTPException(422, "Use UTC days up to ten years")
    return dict(source=u.source, **history(c, u.id, start, end))


def epoch(d):
    return (d - date(1970, 1, 1)).days * DAY


def period_dates(period, anchor):
    if not 2020 <= anchor.year <= 2037:
        raise HTTPException(422, "Choose 2020–2037")
    first = (
        anchor
        if period == "daily"
        else anchor.replace(day=1, month=1 if period == "yearly" else anchor.month)
    )
    stop = {
        "daily": first + timedelta(days=1),
        "monthly": (first + timedelta(days=32)).replace(day=1),
        "yearly": first.replace(year=first.year + 1),
    }[period]
    return first, stop


def make_report(c, u, period, anchor, scheduled=False):
    first, stop = period_dates(period, anchor)
    start, end = epoch(first), epoch(stop)
    a = db.archive.c
    pdf = c.scalar(
        select(a.pdf).where(a.owner == u.id, a.period == period, a.start == start)
    )
    if pdf is None:
        pdf = render(u, period, first, stop, history(c, u.id, start, end))
        if scheduled:
            c.execute(
                db.archive.insert().values(
                    owner=u.id, period=period, start=start, stop=end, pdf=pdf
                )
            )
    elif scheduled:
        return None
    c.execute(
        db.reports.insert().values(
            id=uuid(), owner=u.id, period=period, start=start, stop=end, ts=now()
        )
    )
    return pdf


@app.get("/reports/{period}")
def report(
    period: Literal["daily", "monthly", "yearly"], anchor: date, u: User, c: Conn
):
    first, _ = period_dates(period, anchor)
    return Response(
        make_report(c, u, period, anchor),
        media_type="application/pdf",
        headers={"Content-Disposition": f'inline; filename="{period}-{first}.pdf"'},
    )
