#!/usr/bin/env python3
"""Run the Windows selfhost bundle itself on the local Windows VM: e#### diagnostics and the project tools."""
import argparse
import base64
import fcntl
from pathlib import Path
import re
import shutil
import signal
import subprocess
import time
import urllib.request
import uuid
import zipfile

from windows_bundle import ROOT
from windows_vm_corpus import shutdown, stop, submit


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path, help="output of tools/build_windows_selfhost.sh")
    parser.add_argument("--vm", type=Path, default=Path.home() / "vm-windows")
    parser.add_argument("--deadline", type=int, default=1800)
    args = parser.parse_args()
    vm = args.vm.resolve()
    job = "yerux-host-" + uuid.uuid4().hex
    signal.signal(signal.SIGTERM, stop)
    with (vm / "corpus.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        out = vm / "serve" / job
        out.mkdir()
        host = guest = None
        try:
            with zipfile.ZipFile(out / "host.zip", "w", zipfile.ZIP_DEFLATED) as archive:
                for file in args.bundle.rglob("*"):
                    if file.is_file():
                        archive.write(file, Path("bundle") / file.relative_to(args.bundle))
                tracked = subprocess.run(["git", "ls-files", "-z", "tests"], cwd=ROOT, check=True,
                                         capture_output=True).stdout.decode().split("\0")
                for name in filter(None, tracked):
                    archive.write(ROOT / name, name)
            try:
                urllib.request.urlopen("http://127.0.0.1:8000/agent.ps1", timeout=2).close()
            except OSError:
                with (vm / "host.out").open("ab") as log:
                    host = subprocess.Popen(["python3", "host.py"], cwd=vm, stdout=log, stderr=subprocess.STDOUT)
            with (vm / "vm.out").open("ab") as log:
                guest = subprocess.Popen([vm / "run-vm.sh"], cwd=vm, stdout=log, stderr=subprocess.STDOUT)
            print(f"Job {job}", flush=True)
            script = f"$Archive = 'http://10.0.2.2:8000/files/{job}/host.zip'\n"
            result = submit(vm, job, script + Path(__file__).with_suffix(".ps1").read_text())
            stop_at = time.monotonic() + args.deadline
            while time.monotonic() < stop_at:
                if guest.poll() is not None:
                    raise RuntimeError(f"QEMU exited early ({guest.returncode})")
                if result.exists():
                    output = result.read_text(errors="replace")
                    if re.search(r"^\[exit code: -?\d+\]", output, re.MULTILINE):
                        for line in output.splitlines():
                            found = re.match(r"(FAIL \S+ exit=\S+) stderr=(\S*)", line)
                            if found:
                                text = base64.b64decode(found[2]).decode(errors="replace")
                                print(found[1])
                                print("\n".join("    " + row for row in text.splitlines()[:12]))
                            else:
                                print(line)
                        complete = "windows_vm_host: complete" in output
                        failed = re.search(r"^(FAIL |STEP \S+ exit=(?!0\b))", output, re.MULTILINE)
                        return 0 if complete and not failed else 1
                time.sleep(2)
            raise TimeoutError("Windows VM did not finish")
        finally:
            try:
                if guest is not None:
                    shutdown(vm, guest, job)
            finally:
                if host is not None and host.poll() is None:
                    host.terminate()
                    host.wait()
                shutil.rmtree(out)
                for name in (job, job + "-shutdown"):
                    for suffix in (".ps1", ".ps1.taken", ".tmp"):
                        (vm / "jobs" / (name + suffix)).unlink(missing_ok=True)


if __name__ == "__main__":
    raise SystemExit(main())
