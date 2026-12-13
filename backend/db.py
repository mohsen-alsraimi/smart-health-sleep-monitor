"""Append-only migrations. Run once before starting workers."""

import os
from dotenv import load_dotenv
from sqlalchemy.engine import make_url
from sqlalchemy.exc import ArgumentError
from sqlalchemy import (
    MetaData,
    Table,
    Column as C,
    String,
    Integer,
    LargeBinary,
    Float,
    JSON,
    ForeignKey,
    Index,
    CheckConstraint,
    create_engine,
    event,
    text,
)


def database_url(value, production, *, sslmode="require", railway=False):
    # Change only the driver. Preserve escaped credentials, IPv6 and query options.
    try:
        url = make_url(value)
    except (ArgumentError, ValueError):
        raise RuntimeError("Invalid DATABASE_URL") from None
    if url.drivername in ("postgres", "postgresql"):
        url = url.set(drivername="postgresql+psycopg")
    if production:
        if url.drivername != "postgresql+psycopg" or not url.host or not url.database:
            raise RuntimeError("Production requires a PostgreSQL host and database")
        if railway and (
            not url.host.lower().endswith(".railway.internal")
            or any(k in url.query for k in ("host", "hostaddr", "service"))
        ):
            raise RuntimeError("Use the private Railway PostgreSQL URL")
        levels = ("require", "verify-ca", "verify-full")
        mode = url.query.get("sslmode", "require")
        if mode not in levels or sslmode not in levels:
            raise RuntimeError("PostgreSQL TLS is required")
        # A URL default must never weaken an operator's libpq policy.
        url = url.update_query_dict({"sslmode": max(mode, sslmode, key=levels.index)})
    return url


load_dotenv()
production = os.getenv("ENVIRONMENT") == "production"
url = database_url(
    os.getenv("DATABASE_URL", "sqlite:///data/monitor.db"),
    production,
    sslmode=os.getenv("PGSSLMODE", "require"),
    railway=bool(os.getenv("RAILWAY_ENVIRONMENT_ID")),
)
engine = create_engine(
    url,
    pool_pre_ping=True,
    hide_parameters=True,
    connect_args={"connect_timeout": 10} if production else {},
)
if engine.dialect.name == "sqlite":

    @event.listens_for(engine, "connect")
    def foreign_keys(conn, _):
        conn.execute("PRAGMA foreign_keys=ON")


schema = MetaData()


def key():
    return C("id", String(64), primary_key=True)


def owner(pk=False):
    return C(
        "owner",
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        primary_key=pk,
        index=True,
    )


users = Table(
    "users",
    schema,
    key(),
    C("email", String(254), unique=True, nullable=False),
    C("password", String, nullable=False),
    C("source", String, nullable=False),
    C("consented", Integer, nullable=False),
    CheckConstraint("source IN ('sim','watch','test')"),
)
sessions = Table(
    "sessions", schema, key(), owner(), C("expires", Integer, nullable=False)
)
devices = Table("devices", schema, key(), owner(), C("label", String, nullable=False))
metrics = ("hr", "spo2", "hrv", "skin", "movement", "breathing", "snoring")
samples = Table(
    "measurements",
    schema,
    C("device", ForeignKey("devices.id", ondelete="CASCADE"), primary_key=True),
    C("id", String(32), primary_key=True),
    C("ts", Integer, nullable=False),
    C("source", String, nullable=False),
    C("quality", Float, nullable=False),
    C("sleep", String),
    *(C(m, Float) for m in metrics),
    CheckConstraint("quality BETWEEN 0 AND 1"),
    CheckConstraint("source IN ('sim','watch','test')"),
)
Index("device_time", samples.c.device, samples.c.ts, samples.c.id)


def daily(name):
    return Table(
        name,
        schema,
        owner(True),
        C("day", Integer, primary_key=True),
        C("result", JSON, nullable=False),
    )


summaries = daily("daily_summaries")
health = daily("health_scores")
sleep = daily("sleep_scores")
nights = Table(
    "sleep_sessions",
    schema,
    C("device", ForeignKey("devices.id", ondelete="CASCADE"), primary_key=True),
    C("name", String, primary_key=True),
    C("first_ts", Integer),
    C("last_ts", Integer),
)
syncs = Table(
    "syncs",
    schema,
    key(),
    owner(),
    C("ts", Integer),
    C("received", Integer),
    C("added", Integer),
)
reports = Table(
    "reports",
    schema,
    key(),
    owner(),
    C("ts", Integer),
    C("period", String),
    C("start", Integer),
    C("stop", Integer),
)


archive = Table(
    "scheduled_reports",
    schema,
    owner(True),
    C("period", String, primary_key=True),
    C("start", Integer, primary_key=True),
    C("stop", Integer, nullable=False),
    C("pdf", LargeBinary, nullable=False),
)


def allow_test_source(c):
    # SQLite cannot alter a CHECK in place. Keep all data and indexes under
    # an explicit transaction, then verify the complete FK graph before commit.
    for table in ("users", "measurements"):
        if c.dialect.name == "sqlite":
            ddl = c.scalar(
                text("SELECT sql FROM sqlite_master WHERE type='table' AND name=:name"),
                {"name": table},
            )
            if "'test'" in ddl:
                continue
            if "source IN ('sim','watch')" not in ddl:
                raise RuntimeError("Unrecognized v2 schema")
            indexes = c.scalars(
                text(
                    "SELECT sql FROM sqlite_master WHERE type='index' AND tbl_name=:name AND sql IS NOT NULL"
                ),
                {"name": table},
            ).all()
            new = ddl.replace(
                "source IN ('sim','watch')", "source IN ('sim','watch','test')"
            )
            c.exec_driver_sql(f"CREATE TABLE {table}_v3 " + new[new.index("(") :])
            c.exec_driver_sql(f"INSERT INTO {table}_v3 SELECT * FROM {table}")
            c.exec_driver_sql(f"DROP TABLE {table}")
            c.exec_driver_sql(f"ALTER TABLE {table}_v3 RENAME TO {table}")
            for index in indexes:
                c.exec_driver_sql(index)
        else:
            c.exec_driver_sql(
                f"ALTER TABLE {table} DROP CONSTRAINT IF EXISTS {table}_source_check"
            )
            c.exec_driver_sql(
                f"ALTER TABLE {table} ADD CONSTRAINT {table}_source_check CHECK (source IN ('sim','watch','test'))"
            )


def migration_lock(c):
    # Serialize overlapping deploys on the same database, released at commit.
    if c.dialect.name == "postgresql":
        c.execute(text("SELECT pg_advisory_xact_lock(70404103)"))


def migrate():
    with engine.begin() as c:
        migration_lock(c)
        c.execute(
            text("CREATE TABLE IF NOT EXISTS revisions (version INTEGER PRIMARY KEY)")
        )
        if not c.scalar(text("SELECT count(*) FROM revisions WHERE version=1")):
            schema.create_all(
                c, tables=[t for t in schema.sorted_tables if t is not archive]
            )
            c.execute(text("INSERT INTO revisions VALUES (1)"))
        if not c.scalar(text("SELECT count(*) FROM revisions WHERE version=2")):
            archive.create(c, checkfirst=True)
            c.execute(text("INSERT INTO revisions VALUES (2)"))
    with engine.connect() as c:
        sqlite = c.dialect.name == "sqlite"
        try:
            migration_lock(c)
            if sqlite:
                c.exec_driver_sql("PRAGMA foreign_keys=OFF")
                c.exec_driver_sql("BEGIN IMMEDIATE")
            if not c.scalar(text("SELECT count(*) FROM revisions WHERE version=3")):
                allow_test_source(c)
                if sqlite and c.exec_driver_sql("PRAGMA foreign_key_check").first():
                    raise RuntimeError("Foreign key check failed")
                c.execute(text("INSERT INTO revisions VALUES (3)"))
            c.commit()
        finally:
            c.rollback()
            if sqlite:
                c.exec_driver_sql("PRAGMA foreign_keys=ON")


if __name__ == "__main__":
    migrate()
