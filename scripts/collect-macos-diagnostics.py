#!/usr/bin/env python3
"""Save local operational logs and a source snapshot; never collect typed text."""
import argparse
import datetime
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--minutes", type=int, default=30)
    parser.add_argument("--source-tool", type=Path, default=Path(__file__).resolve().parent.parent / "build/stage/bin/vninput-input-source")
    args = parser.parse_args()
    if sys.platform != "darwin" or not 1 <= args.minutes <= 1440:
        parser.error("Requires macOS and --minutes between 1 and 1440.")
    root = Path.home() / "Library/Logs/VNInput"
    root.mkdir(parents=True, exist_ok=True)
    os.chmod(root, 0o700)
    destination = root / ("incident-" + datetime.datetime.now().strftime("%Y%m%d-%H%M%S-%f"))
    destination.mkdir(mode=0o700)

    def save(name, content):
        file = destination / name
        with file.open("w", encoding="utf-8") as out:
            os.chmod(file, 0o600)
            out.write(content)

    for name in ("diagnostics.jsonl", "availability.jsonl"):
        for suffix in ("", ".1", ".2"):
            source = root / (name + suffix)
            if source.is_file() and not source.is_symlink():
                try:
                    copied = destination / source.name
                    shutil.copyfile(source, copied)
                    os.chmod(copied, 0o600)
                except FileNotFoundError:
                    pass  # Rotation can replace a file while collecting.
    snapshot = {"collectedAt": datetime.datetime.now(datetime.timezone.utc).isoformat()}
    try:
        status = subprocess.run([str(args.source_tool), "--status"], capture_output=True, text=True, timeout=10)
        snapshot["statusCommandExit"] = status.returncode
        snapshot["inputSource"] = json.loads(status.stdout)
    except (OSError, subprocess.TimeoutExpired, json.JSONDecodeError):
        snapshot["inputSource"] = "Status tool unavailable, timed out, or did not return JSON; operational logs still preserved."
    processes = subprocess.run(["/bin/ps", "-axo", "pid=,stat=,comm="], capture_output=True, text=True)
    snapshot["processes"] = [line.strip() for line in processes.stdout.splitlines()
                             if "/VNInput.app/Contents/MacOS/" in line or line.endswith(("/imklaunchagent", "/TextInputMenuAgent", "/TextInputSwitcher"))]
    save("snapshot.json", json.dumps(snapshot, ensure_ascii=False, indent=2) + "\n")
    logs = subprocess.run(["/usr/bin/log", "show", "--last", f"{args.minutes}m", "--style", "compact",
                           "--predicate", 'process == "VNInput" OR process == "imklaunchagent" OR process == "TextInputMenuAgent" OR process == "TextInputSwitcher"'],
                          capture_output=True, text=True, timeout=60)
    allowed = ("Refusing connection name", "Endpoint Invalid", "invalidated because the client process",
               "VNInput: IMKServer could not initialize", "VNInput: could not append operational diagnostics",
               "Failed create kIsTextInputSwitcherRunningPortName")
    save("system-connections.log", "\n".join(line for line in logs.stdout.splitlines()
                                               if any(marker in line for marker in allowed)) + "\n")
    print("Local diagnostics saved:", destination)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
