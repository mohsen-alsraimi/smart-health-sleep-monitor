"""Interactive Windows peripheral. Run via scripts/virtual-esp32.ps1."""

import argparse
import asyncio
import msvcrt
from pathlib import Path
import sqlite3
import sys
from .protocol import Transmitter
from .windows import Peripheral

HELP = "S start/resume | P pause | M missing oxygen | R repeat next ID | I interrupt frame | D drop server | Q stop"


def control(tx, key):
    if key in ("p", "s"):
        tx.running = key == "s"
        print("Running" if tx.running else "Paused: sampling and new sends suspended")
    elif key == "m":
        tx.missing = not tx.missing
        print(
            "Oxygen missing:", "every packet" if tx.missing else "every seventh packet"
        )
    elif key == "r":
        tx.duplicate = True
        print("Ignoring next matching ACK once to trigger identical replay.")
    elif key == "i":
        tx.cut = True
        print("Next TX will stop after fragment zero.")
    elif key == "d":
        print("Withdrawing this GATT service for 10 seconds.")
        return 42
    elif key == "q":
        return 0
    else:
        print(HELP)
    return None


async def run(check):
    path = Path(__file__).resolve().parents[1] / "data" / "virtual-esp32.sqlite"
    path.parent.mkdir(exist_ok=True)
    tx = None if check else Transmitter(path)
    server = Peripheral(tx, check)
    try:
        await server.start()
        if check:
            await asyncio.sleep(3)
            if server.provider.advertisement_status.name != "STARTED":
                raise RuntimeError("Windows did not sustain full service advertising")
            print("Check complete. No BLE measurements sent.")
            return 0
        print("Pulse Atlas BLE TEST", tx.serial, "· synthetic data only")
        print("Waiting for a bonded phone, UTC write and notifications.")
        print(HELP)
        while True:
            if msvcrt.kbhit():
                code = control(tx, msvcrt.getwch().lower())
                if code is not None:
                    return code
            await server.step()
            await asyncio.sleep(0.05)
    finally:
        server.close()
        if tx:
            tx.db.close()
        print("BLE TEST stopped.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    try:
        sys.exit(asyncio.run(run(parser.parse_args().check)))
    except KeyboardInterrupt:
        pass
    except (OSError, RuntimeError, sqlite3.Error) as e:
        sys.exit(
            f"Transmitter stopped: {e}. Check Bluetooth and close other transmitter instances."
        )
