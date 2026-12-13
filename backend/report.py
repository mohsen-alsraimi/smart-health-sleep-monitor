from datetime import timedelta
from io import BytesIO
from statistics import mean
from reportlab.pdfgen.canvas import Canvas
from reportlab.lib.colors import HexColor
from .db import metrics


def render(user, period, first, stop, data):
    output = BytesIO()
    page = Canvas(output, pagesize=(595, 842))
    page.setTitle("Team 4 | " + period.title() + " summary")

    def label(x, y, value, size=10, color="#173848", bold=False):
        page.setFillColor(HexColor(color))
        page.setFont("Helvetica-Bold" if bold else "Helvetica", size)
        page.drawString(x, y, str(value))

    page.setFillColor(HexColor("#12374B"))
    page.rect(0, 682, 595, 160, fill=1, stroke=0)
    origin = {
        "sim": "SIMULATED DATA",
        "test": "BLE TEST / SYNTHETIC DATA",
        "watch": "WATCH DATA",
    }[user["source"]]
    label(38, 805, "TEAM 04    /    " + origin, 11, "#83E9CD", True)
    label(38, 764, period.title() + " wellness report", 25, "#FFFFFF", True)
    label(38, 740, f"{first}   to   {stop-timedelta(days=1)}    UTC", 12, "#FFFFFF")
    for i in range(0, len(user["email"]), 85):
        label(38, 718 - i // 85 * 13, user["email"][i : i + 85], 9, "#FFFFFF")
    for x, k, title in [
        (38, "health", "Daily Health"),
        (300, "sleep", "Sleep Quality"),
    ]:
        scores = [s["value"] for s in data[k] if s["value"] is not None]
        label(x, 650, title + "   /   Experimental mean", 11, bold=True)
        label(
            x,
            616,
            f"{mean(scores):.1f} / 100" if scores else "Unavailable",
            20,
            "#087663",
            True,
        )
        label(x, 597, f"{len(scores)} of {(stop-first).days} days scored")
    label(
        38,
        558,
        f"{data['good']} of {data['total']} packets passed quality >= {data['quality']}   |   {len(data['points'])} of {data['expected']} time bins received",
    )
    for x, t in zip(
        [38, 188, 252, 316, 380, 444],
        ["Measurement", "Min", "Mean", "Max", "Valid", "Trend"],
    ):
        label(x, 520, t, 10, "#087663", True)
    for i, (m, t) in enumerate(
        zip(
            metrics,
            [
                "Heart rate (BPM)",
                "SpO2 (%)",
                "HRV (ms)",
                "Skin (deg C)",
                "Movement (0/1)",
                "Breaths / min",
                "Snoring (0/1)",
            ],
        )
    ):
        y = 486 - i * 44
        label(38, y, t)
        a = data["metrics"].get(m)
        if not a:
            label(188, y, "No reliable readings")
            continue
        for x, key in zip([188, 252, 316, 380], ["min", "avg", "max", "count"]):
            label(x, y, f"{a[key]:.2f}" if key != "count" else a[key])
        page.setStrokeColor(HexColor("#087663"))
        page.setFillColor(HexColor("#087663"))
        previous = None
        for row in data["points"]:
            v = row[m]
            if v is None:
                previous = None
                continue
            pos = (
                row["ts"] // 86400
                - (first - first.replace(year=1970, month=1, day=1)).days
            ) * 86400 + row["ts"] % 86400
            x = 444 + 110 * pos / ((stop - first).days * 86400)
            h = y - 6 + 22 * (v - a["min"]) / (a["max"] - a["min"] or 1)
            if previous and row["ts"] - previous[2] == data["width"]:
                page.line(previous[0], previous[1], x, h)
            page.circle(x, h, 1, fill=1, stroke=0)
            previous = x, h, row["ts"]
    label(
        38,
        178,
        f"Trends show {data['width']//3600} h means across the period. Binary means are fractions of positive readings.",
    )
    label(
        38,
        143,
        "Experimental v1 scores require biomedical approval. Gaps may prevent scoring.",
        10,
        bold=True,
    )
    label(
        38,
        123,
        "Sleep windows are explicitly marked. Rest does not establish sleep stages.",
    )
    label(
        38,
        76,
        "Academic prototype. No clinical validation. Do not use for diagnosis or treatment.",
        11,
        "#99512B",
        True,
    )
    page.save()
    return output.getvalue()
