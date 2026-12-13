"""Generate just-completed UTC periods. Run once daily."""

from datetime import datetime, timezone, timedelta
from sqlalchemy import select
from . import db
from .main import make_report


def run(today):
    periods = ["daily"]
    if today.day == 1:
        periods.append("monthly")
        if today.month == 1:
            periods.append("yearly")
    added = 0
    with db.engine.connect() as c:
        ids = c.scalars(select(db.users.c.id)).all()
    for uid in ids:
        with db.engine.begin() as c:
            u = (
                c.execute(
                    select(db.users).where(db.users.c.id == uid).with_for_update()
                )
                .mappings()
                .first()
            )
            if u:
                for period in periods:
                    if make_report(
                        c, u, period, today - timedelta(days=1), scheduled=True
                    ):
                        added += 1
    return added


if __name__ == "__main__":
    print("Generated", run(datetime.now(timezone.utc).date()))
