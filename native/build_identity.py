"""Stamp the R4.3 Info.plist and verify the packaged result."""
import argparse
from datetime import datetime, timezone
import os
from pathlib import Path
import plistlib
import re
import subprocess

SOURCE = Path(__file__).with_name("Info.plist")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verify", type=Path, metavar="APP_INFO_PLIST")
    args = parser.parse_args()

    commit = subprocess.check_output(
        ["git", "-C", str(SOURCE.parent), "rev-parse", "HEAD"], text=True
    ).strip()
    if commit != os.environ["GITHUB_SHA"] or not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise SystemExit("Checkout SHA does not match the GitHub Actions build.")
    build = os.environ["GITHUB_RUN_ID"]
    if not re.fullmatch(r"[1-9][0-9]*", build):
        raise SystemExit("Invalid GitHub Actions build number.")

    source = plistlib.loads(SOURCE.read_bytes())
    expected = {
        "CFBundleShortVersionString": source["CFBundleShortVersionString"],
        "CFBundleVersion": build,
        "MWRelease": "R4.3",
        "MWGitCommit": commit,
    }
    if args.verify is None:
        source.update(expected)
        source["MWBuildTime"] = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        SOURCE.write_bytes(plistlib.dumps(source, sort_keys=False))
        return

    build_time = source["MWBuildTime"]
    datetime.strptime(build_time, "%Y-%m-%dT%H:%M:%SZ")
    expected["MWBuildTime"] = build_time
    bundle = plistlib.loads(args.verify.read_bytes())
    for key, value in expected.items():
        if bundle.get(key) != value:
            raise SystemExit(f"{key}: expected {value!r}, found {bundle.get(key)!r}")
        print(f"{key}={value}")


if __name__ == "__main__":
    main()
