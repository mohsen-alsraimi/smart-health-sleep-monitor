"""Offline bench utilities. Never send reference data to the API."""

import csv, sys
from statistics import mean


def evaluate(rows):
    results = {}
    for key in ("hr", "spo2", "skin", "movement"):
        pairs = [
            (float(r[key]), float(r[key + "_ref"]))
            for r in rows
            if r.get(key) and r.get(key + "_ref")
        ]
        if pairs:
            results[key] = {
                "pairs": len(pairs),
                "accuracy_pct" if key == "movement" else "mae": mean(
                    100 * (a == b) if key == "movement" else abs(a - b)
                    for a, b in pairs
                ),
            }
    sent = {r["sent"] for r in rows if r.get("sent")}
    received = {r["received"] for r in rows if r.get("received")}
    if sent:
        results["delivery"] = {
            "sent": len(sent),
            "matched": len(sent & received),
            "pct": 100 * len(sent & received) / len(sent),
        }
    tasks = [int(r["completed"]) for r in rows if r.get("completed")]
    if tasks:
        if not set(tasks) <= {0, 1}:
            raise ValueError("Use 0 or 1 per attempted task")
        results["usability"] = {"attempts": len(tasks), "pct": 100 * mean(tasks)}
    return results


if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8-sig", newline="") as f:
        print(evaluate(list(csv.DictReader(f))))
