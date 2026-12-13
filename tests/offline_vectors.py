"""Refresh synthetic standalone fixtures from the optional reference implementation."""
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import pytest
from .test_api import client, packets, SYNC, HISTORY, DAY
from virtual_esp32.protocol import frames, sample


def generate():
    base = packets()
    results = {}
    for case, data in {
        "full": base,
        "sparse": base[:3],
        "awake": [dict(p, sleep=None) for p in base],
        "low": [dict(p, quality=.1) for p in base],
        "missing": [dict(p, hr=None, spo2=None, snoring=None, hrv=None) for p in base],
        "mixed": [dict(p, quality=.7, hr=69+i, movement=int(i==1), snoring=i%2,
                       ts=p["ts"]+3600*(i>2)) for i,p in enumerate(base)],
    }.items():
        with TemporaryDirectory() as tmp, pytest.MonkeyPatch.context() as patch:
            fixture = client.__wrapped__(Path(tmp), patch)
            api = next(fixture)
            try:
                api.post(SYNC, json=dict(packets=data)).raise_for_status()
                results[case] = dict(packets=data, history=api.get(HISTORY).json())
            finally:
                next(fixture, None)
    output = Path("mobile/test/fixtures")
    output.mkdir(exist_ok=True)
    (output/"vectors.json").write_text(json.dumps(results, indent=2)+"\n")
    (output/"windows.json").write_text(json.dumps([list(b) for b in frames(sample(1,DAY,True))])+"\n")


if __name__ == "__main__":
    generate()
