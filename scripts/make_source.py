"""Writes an AltStore-format source (apps.json) and a small index.html for TrollApps / AltStore.

Usage: make_source.py <out_dir> <ipa_path> <version> <build> <base_url> <changelog_file>
"""
import datetime
import html
import json
import os
import sys

out_dir, ipa_path, version, build, base_url, changelog_file = sys.argv[1:7]
base_url = base_url.rstrip("/")
size = os.path.getsize(ipa_path)
date = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
with open(changelog_file, encoding="utf-8") as f:
    changelog = f.read().strip() or f"Build {build}"

download_url = f"{base_url}/GoodbyeDPI.ipa"
description = (
    "A personal GoodbyeDPI for iPhone. Runs byedpi inside an on-device VPN so the first packet of each "
    "connection is split and the filter can't read the site name. Encrypted DNS, optional QUIC blocking. "
    "Unofficial; not affiliated with the GoodbyeDPI project. Needs TrollStore for the VPN entitlement."
)

app = {
    "name": "GoodbyeDPI",
    "bundleIdentifier": "com.huzaifa.goodbyedpi",
    "developerName": "Huzaifa Azhar",
    "subtitle": "Split packets past the filter",
    "localizedDescription": description,
    "iconURL": f"{base_url}/icon.png",
    "tintColor": "#12805C",
    "category": "utilities",
    "screenshotURLs": [],
    "versions": [
        {
            "version": version,
            "buildVersion": build,
            "date": date,
            "localizedDescription": changelog,
            "downloadURL": download_url,
            "size": size,
            "minOSVersion": "17.0",
        }
    ],
    # Legacy single-version fields for older AltStore / TrollApps clients.
    "version": version,
    "versionDate": date,
    "versionDescription": changelog,
    "downloadURL": download_url,
    "size": size,
    "appPermissions": {
        "entitlements": [
            "com.apple.developer.networking.networkextension",
            "com.apple.security.application-groups",
            "platform-application",
            "com.apple.private.security.no-sandbox",
            "com.apple.private.persona-mgmt",
        ],
        "privacy": {},
    },
}

source = {
    "name": "GoodbyeDPI",
    "identifier": "com.huzaifa.goodbyedpi.source",
    "subtitle": "Personal build",
    "description": description,
    "iconURL": f"{base_url}/icon.png",
    "website": base_url,
    "tintColor": "#12805C",
    "apps": [app],
    "news": [],
}

with open(os.path.join(out_dir, "apps.json"), "w", encoding="utf-8") as f:
    json.dump(source, f, indent=2, ensure_ascii=False)

page = f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>GoodbyeDPI</title>
<style>body{{font:17px -apple-system,system-ui,sans-serif;max-width:34rem;margin:3rem auto;padding:0 1.2rem;color:#1d2a33;background:#e9edf0}}
a{{color:#12805c}}code{{word-break:break-all}}</style></head><body>
<img src="icon.png" width="88" height="88" style="border-radius:20px" alt="">
<h1>GoodbyeDPI {html.escape(version)}</h1>
<p><a href="apps://add-repo?url={html.escape(base_url)}/apps.json">Add to TrollApps</a></p>
<p><a href="apple-magnifier://install?url={html.escape(download_url)}">Install with TrollStore</a> or
<a href="GoodbyeDPI.ipa">download the IPA</a>.</p>
<p>Source URL: <code>{html.escape(base_url)}/apps.json</code></p>
</body></html>
"""
with open(os.path.join(out_dir, "index.html"), "w", encoding="utf-8") as f:
    f.write(page)
print(f"apps.json: GoodbyeDPI {version} ({build}), {size} bytes")
