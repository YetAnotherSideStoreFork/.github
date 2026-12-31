#!/usr/bin/env python3
"""Usage: source.py <dist dir> <repo URL> <release notes>"""
import datetime
import json
import plistlib
import subprocess
import sys
import tempfile
import urllib.parse
import zipfile
from pathlib import Path

dist, repo, notes = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
source = json.loads(Path(__file__).with_name("source.json").read_text())
source["website"] = repo
date = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

for app in source["apps"]:
    name = app.pop("ipa")
    ipa = dist / name
    privacy, entitlements = {}, set()
    with tempfile.TemporaryDirectory() as tmp:
        with zipfile.ZipFile(ipa) as z:
            z.extractall(tmp)
        main = next(Path(tmp, "Payload").glob("*.app"))
        for bundle in [main, *main.glob("PlugIns/*.appex")]:
            info = plistlib.loads((bundle / "Info.plist").read_bytes())
            if bundle == main:
                version, build = info["CFBundleShortVersionString"], info["CFBundleVersion"]
            privacy.update({k: v for k, v in info.items() if k.endswith("UsageDescription")})
            signed = subprocess.check_output(["ldid", "-e", bundle / info["CFBundleExecutable"]])
            if signed.strip():
                entitlements.update(plistlib.loads(signed))

    url = f"{repo}/releases/download/latest/{urllib.parse.quote(name)}"
    size = ipa.stat().st_size
    app.update(
        version=version, buildVersion=build, versionDate=date, versionDescription=notes,
        downloadURL=url, size=size,
        appPermissions={"entitlements": sorted(entitlements), "privacy": privacy},
        versions=[{"version": version, "buildVersion": build, "date": date,
                   "localizedDescription": notes, "downloadURL": url, "size": size}],
    )

(dist / "apps.json").write_text(json.dumps(source, indent=2) + "\n")
