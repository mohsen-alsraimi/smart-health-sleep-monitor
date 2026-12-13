"""Experimental proxies only. Biomedical review required before use."""

import math, os
from sqlalchemy import select, func, case, Integer
from .db import metrics, samples, devices, summaries, health, sleep

DAY = 86400
quality = float(os.getenv("MIN_QUALITY", ".7"))
hours = int(os.getenv("MIN_HOURS", "4"))
threshold = float(os.getenv("MIN_WEIGHT", ".6"))
if not (0 < quality <= 1 and 1 <= hours <= 24 and 0 < threshold <= 1):
    raise ValueError("Invalid scoring gates")


def weights(key, default):
    values = list(map(float, os.getenv(key, default).split(",")))
    if len(values) != len(default.split(",")) or any(
        not math.isfinite(v) or v <= 0 for v in values
    ):
        raise ValueError(key)
    return values


daily_weights = weights("HEALTH_WEIGHTS", "30,25,25,10,10")
night_weights = weights("SLEEP_WEIGHTS", "30,20,25,25")
s = samples.c


def owned(uid, start, end):
    return (devices.c.owner == uid) & (s.ts >= start) & (s.ts < end)


def aggregate(c, uid, start, end, width, night=False):
    bucket = ((s.ts - start).self_group().op("/")(width)).cast(Integer)
    valid = s.quality >= quality
    cols = [
        bucket.label("bucket"),
        func.count().label("total"),
        func.sum(case((valid, 1), else_=0)).label("good"),
    ]
    for m in (*metrics, "rest_hr"):
        value = case((s.movement == 0, s.hr)) if m == "rest_hr" else s[m]
        x = case((valid, value))
        for f in ("min", "max", "avg", "count"):
            cols.append(getattr(func, f)(x).label(m + "_" + f))
    q = select(*cols).select_from(samples.join(devices)).where(owned(uid, start, end))
    if night:
        q = q.where(s.sleep.is_not(None))
    return [dict(r) for r in c.execute(q.group_by(bucket).order_by(bucket)).mappings()]


def summarize(rows):
    out = {
        "total": sum(r["total"] for r in rows),
        "good": sum(r["good"] for r in rows),
        "metrics": {},
    }
    for m in (*metrics, "rest_hr"):
        valid = [r for r in rows if r[m + "_count"]]
        count = sum(r[m + "_count"] for r in valid)
        if count:
            out["metrics"][m] = dict(
                count=count,
                buckets=len(valid),
                min=min(r[m + "_min"] for r in valid),
                max=max(r[m + "_max"] for r in valid),
                avg=sum(r[m + "_avg"] * r[m + "_count"] for r in valid) / count,
            )
    return out


def score(rows, night=False):
    stats = summarize(rows)["metrics"]

    def component(m, target, slope):
        x = stats.get(m)
        if not x or x["buckets"] < hours:
            return None
        return round(max(0, 100 - abs(x["avg"] - target) * slope), 2)

    if night:
        # Session sampling continuity is distinct from movement and sleep stages.
        observed = sum(1 for r in rows if r["good"])
        parts = dict(
            continuity=(
                100 * observed / (rows[-1]["bucket"] - rows[0]["bucket"] + 1)
                if observed >= hours
                else None
            ),
            stillness=component("movement", 0, 100),
            snoring=component("snoring", 0, 100),
            oxygen=component("spo2", 100, 4),
        )
        w = night_weights
    else:
        parts = dict(
            rest_hr=component("rest_hr", 65, 1.5),
            hrv=component("hrv", 60, 1),
            oxygen=component("spo2", 100, 4),
            activity=component("movement", 0.3, 100),
            skin=component("skin", 34, 10),
        )
        w = daily_weights
    usable = [(v, a) for v, a in zip(parts.values(), w) if v is not None]
    mass = sum(a for _, a in usable)
    coverage = mass / sum(w)
    return dict(
        version="experimental-1",
        components=parts,
        weights=w,
        coverage=coverage,
        value=(
            round(sum(a * v for v, a in usable) / mass, 1)
            if coverage >= threshold
            else None
        ),
    )


def refresh(c, uid, day):
    rows = aggregate(c, uid, day, day + DAY, 3600)
    night = aggregate(c, uid, day, day + DAY, 3600, True)
    for table, result in [
        (summaries, summarize(rows)),
        (health, score(rows)),
        (sleep, score(night, True)),
    ]:
        c.execute(table.delete().where(table.c.owner == uid, table.c.day == day))
        c.execute(table.insert().values(owner=uid, day=day, result=result))


def history(c, uid, start, end):
    width = max(3600, math.ceil((end - start) / 3600 / 366) * 3600)
    rows = aggregate(c, uid, start, end, width)
    result = summarize(rows)
    result.update(
        width=width,
        quality=quality,
        expected=math.ceil((end - start) / width),
        points=[
            dict(ts=start + r["bucket"] * width, **{m: r[m + "_avg"] for m in metrics})
            for r in rows
        ],
    )
    for key, t in [("health", health), ("sleep", sleep)]:
        result[key] = [
            dict(day=d, **x)
            for d, x in c.execute(
                select(t.c.day, t.c.result)
                .where(t.c.owner == uid, t.c.day >= start, t.c.day < end)
                .order_by(t.c.day)
            )
        ]
    return result
