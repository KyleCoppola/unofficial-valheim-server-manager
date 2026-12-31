#!/usr/bin/env python3
"""Verify only disposable CPU fixtures. Run package-app.sh first; no game/agent calls."""
from pathlib import Path
import os
import signal
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / "dist/Unofficial Valheim Server Manager.app/Contents/MacOS/ValheimCPUThrottle"


def main():
    if not HELPER.is_file():
        raise SystemExit("Build the app with scripts/package-app.sh first.")
    build = Path(subprocess.check_output(
        ["swift", "build", "--build-system", "native", "-c", "release", "--show-bin-path",
         *(["--disable-sandbox"] if os.environ.get("UVSM_ISOLATED_BUILD") == "1" else [])],
        cwd=ROOT, text=True).strip())
    with tempfile.TemporaryDirectory(prefix="vsm-throttle-fixtures-") as folder:
        folder = Path(folder)
        fixture = folder / "cpu fixture"
        probe = folder / "owner probe"
        subprocess.run(["clang", str(ROOT / "scripts/tests/idle_cpu_target.c"), "-o", str(fixture)], check=True)
        objects = sorted((build / "ValheimServerCore.build").glob("*.o"))
        subprocess.run(["swiftc", "-I", str(build / "Modules"),
                        str(ROOT / "scripts/tests/IdleThrottleProbe.swift"),
                        *map(str, objects), "-o", str(probe)], check=True)
        subprocess.run([str(probe), str(fixture), str(HELPER)], check=True, timeout=45)
        target = subprocess.Popen([str(fixture)], stdin=subprocess.DEVNULL)
        helper = None

        def cpu():
            return float(subprocess.check_output([str(fixture), "stat", str(target.pid)], text=True))

        def resumed():
            before = cpu()
            time.sleep(0.3)
            assert target.poll() is None and cpu()-before > 0.02, "fixture did not resume"

        def launch():
            return subprocess.Popen([str(HELPER), str(target.pid), str(fixture), "5"], stdin=subprocess.PIPE)

        try:
            rejected = subprocess.run([str(HELPER), str(target.pid), "/bin/sleep", "5"],
                                      input=b"h", timeout=3)
            assert rejected.returncode != 0, "accepted mismatched target executable"
            resumed()
            helper = launch()
            helper.stdin.write(b"h"); helper.stdin.flush()
            # Keep stdin open but stop heartbeats: the three-second lease must expire.
            assert helper.wait(timeout=5) == 0, "lease did not expire"
            helper.stdin.close()
            resumed()
            helper = launch()
            helper.stdin.write(b"h"); helper.stdin.flush(); time.sleep(0.2)
            helper.stdin.close()
            assert helper.wait(timeout=3) == 0, "stdin EOF did not release cap"
            resumed()
            owner_script = (
                "import subprocess,sys,time,os; "
                "p=subprocess.Popen(sys.argv[1:],stdin=subprocess.PIPE,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL); "
                "p.stdin.write(b'h');p.stdin.flush();time.sleep(.3);os._exit(0)"
            )
            subprocess.run([sys.executable, "-c", owner_script, str(HELPER),
                            str(target.pid), str(fixture), "5"], check=True, timeout=3)
            time.sleep(0.3)
            resumed()
            print("Passed helper target validation, expired lease, closed control channel, and owner-exit fail-open checks.")
        finally:
            if helper and helper.poll() is None:
                helper.terminate(); helper.wait(timeout=3)
            if target.poll() is None:
                os.kill(target.pid, signal.SIGCONT)
                target.terminate(); target.wait(timeout=3)


if __name__ == "__main__":
    main()
