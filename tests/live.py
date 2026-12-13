"""Start a disposable loopback server and exercise the actual Flutter transport."""

import os, subprocess, tempfile, threading, time, shutil, socket
from pathlib import Path
import uvicorn


def run():
    with tempfile.TemporaryDirectory() as tmp, socket.socket() as sock:
        os.environ.update(
            DATABASE_URL="sqlite:///" + str(Path(tmp) / "live.db"),
            ENVIRONMENT="development",
            ALLOW_WATCH="false",
        )
        from backend import db
        from backend.main import app

        db.migrate()
        sock.bind(("127.0.0.1", 0))
        url = "http://127.0.0.1:" + str(sock.getsockname()[1])
        server = uvicorn.Server(uvicorn.Config(app, log_level="warning"))
        thread = threading.Thread(
            target=server.run, kwargs={"sockets": [sock]}, daemon=True
        )
        thread.start()
        try:
            for _ in range(100):
                if server.started:
                    break
                time.sleep(0.1)
            assert server.started
            subprocess.run(
                [
                    shutil.which("flutter"),
                    "test",
                    "--no-pub",
                    "--dart-define=API_URL=" + url,
                    "tool/live_test.dart",
                    "-r",
                    "expanded",
                ],
                cwd="mobile",
                check=True,
                timeout=240,
            )
        finally:
            server.should_exit = True
            thread.join(10)
            db.engine.dispose()


if __name__ == "__main__":
    run()
