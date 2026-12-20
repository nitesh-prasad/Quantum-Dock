"""Count downloads of the Quantum Dock 2 Extra on Buy Me a Coffee and write a
shields.io endpoint badge (JSON). Run by .github/workflows/download-count.yml.

    BMC_TOKEN=... python tools/bmc-downloads.py out.json

Counts every purchase of the Extra that isn't revoked, $0 ones included if the
API lists them. The Extra is matched by its id (EXTRA_ID) or, failing that, by a
title containing EXTRA_TITLE. Every Extra the API returns is printed, so a wrong
id shows up in the workflow log.
"""
import json
import os
import sys
import urllib.error
import urllib.request

API = "https://developers.buymeacoffee.com/api/v1/extras"
EXTRA_ID = os.environ.get("EXTRA_ID", "612849")
EXTRA_TITLE = os.environ.get("EXTRA_TITLE", "Quantum Dock 2").lower()


def get(url, token):
    req = urllib.request.Request(url, headers={
        "Authorization": "Bearer " + token,
        "Accept": "application/json",
        "User-Agent": "quantum-dock-download-badge",
    })
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def short(n):
    if n >= 1_000_000:
        return f"{n / 1_000_000:.1f}".rstrip("0").rstrip(".") + "M"
    if n >= 1_000:
        return f"{n / 1_000:.1f}".rstrip("0").rstrip(".") + "k"
    return str(n)


def main():
    token = os.environ.get("BMC_TOKEN", "").strip()
    if not token:
        sys.exit("BMC_TOKEN is not set: add it as a repository secret.")
    out = sys.argv[1] if len(sys.argv) > 1 else "downloads.json"

    count, extras, url, pages = 0, {}, API, 0
    while url and pages < 1000:
        pages += 1
        try:
            page = get(url, token)
        except urllib.error.HTTPError as e:
            body = e.read().decode("utf-8", "replace")[:300]
            if e.code == 404 and pages == 1:
                print("No Extra purchases yet:", body)
                break
            sys.exit(f"Buy Me a Coffee API error {e.code}: {body}")
        for p in page.get("data") or []:
            extra = p.get("extra") or {}
            rid, title = str(extra.get("reward_id")), extra.get("reward_title") or ""
            extras[rid] = title
            if p.get("purchase_is_revoked"):
                continue
            if rid == EXTRA_ID or (EXTRA_TITLE and EXTRA_TITLE in title.lower()):
                count += 1
        url = page.get("next_page_url")

    print("Extras seen (id: title):", json.dumps(extras, ensure_ascii=False))
    print("Downloads counted:", count)
    badge = {
        "schemaVersion": 1,
        "label": "downloads",
        "message": short(count),
        "color": "7C5CFF",
        "namedLogo": "buymeacoffee",
        "logoColor": "white",
    }
    with open(out, "w", encoding="utf-8") as f:
        json.dump(badge, f)


if __name__ == "__main__":
    main()
