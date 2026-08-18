#!/usr/bin/env python3
"""Fetch an official source and store an immutable snapshot with metadata.

Usage:
    extractor/snapshot.py <source-id> <url> [--out fixtures/sources] [--note TEXT]

Writes:
    <out>/<source-id>/snapshot.<ext>   raw bytes exactly as received
    <out>/<source-id>/snapshot.txt     derived plain text (HTML tags stripped) — for review only
    <out>/<source-id>/metadata.json    url, fetched_at (UTC), sha256, content type, size, note

The engine never fetches anything; this script is the only place network I/O
happens for card sources (ARCHITECTURE.md §25, §51). Fetched text is untrusted
input: it is stored and displayed, never executed.
"""
import argparse
import datetime as dt
import hashlib
import html
import json
import os
import re
import sys
import urllib.request

UA = "card-benefits-snapshot/0.1 (+https://github.com/moreal/card-benefits)"


def strip_html(raw: str) -> str:
    s = re.sub(r"<script.*?</script>", "", raw, flags=re.S)
    s = re.sub(r"<style.*?</style>", "", s, flags=re.S)
    s = re.sub(r"<br\s*/?>", "\n", s)
    s = re.sub(r"</(p|li|div|tr|h\d|dt|dd|th|td|section|article)>", "\n", s)
    s = re.sub(r"<[^>]+>", "", s)
    s = html.unescape(s)
    s = re.sub(r"[ \t\r ]+", " ", s)
    s = re.sub(r"\n\s*\n+", "\n", s)
    return s.strip() + "\n"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("source_id")
    ap.add_argument("url")
    ap.add_argument("--out", default="fixtures/sources")
    ap.add_argument("--note", default="")
    args = ap.parse_args()

    req = urllib.request.Request(args.url, headers={"User-Agent": UA, "Referer": "https://www.shinhancard.com/"})
    with urllib.request.urlopen(req, timeout=60) as resp:
        body = resp.read()
        ctype = resp.headers.get("Content-Type", "")
        status = resp.status
    fetched_at = dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
    digest = hashlib.sha256(body).hexdigest()

    ext = "json" if "json" in ctype or args.url.endswith(".json") else "html" if "html" in ctype else "bin"
    outdir = os.path.join(args.out, args.source_id)
    os.makedirs(outdir, exist_ok=True)
    raw_path = os.path.join(outdir, f"snapshot.{ext}")
    with open(raw_path, "wb") as f:
        f.write(body)
    if ext == "html":
        text = strip_html(body.decode("utf-8-sig", errors="replace"))
        with open(os.path.join(outdir, "snapshot.txt"), "w", encoding="utf-8") as f:
            f.write(text)
    elif ext == "json":
        try:
            parsed = json.loads(body.decode("utf-8"))
            with open(os.path.join(outdir, "snapshot.txt"), "w", encoding="utf-8") as f:
                json.dump(parsed, f, ensure_ascii=False, indent=2)
        except ValueError:
            pass
    meta = {
        "source_id": args.source_id,
        "url": args.url,
        "fetched_at": fetched_at,
        "http_status": status,
        "content_type": ctype,
        "content_hash": f"sha256:{digest}",
        "bytes": len(body),
        "snapshot_path": os.path.relpath(raw_path),
        "user_agent": UA,
        "note": args.note,
    }
    with open(os.path.join(outdir, "metadata.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, indent=2)
        f.write("\n")
    print(json.dumps(meta, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
