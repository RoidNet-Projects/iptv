#!/usr/bin/env python3
"""Rehost all channel logos on your own hosting and rewrite the lists.

Why: most logos in the list live on i.imgur.com, which is blocked or throttled
in some countries — the app then shows no logos at all. This downloads every
logo once (from wherever it works) and republishes them under your host, next
to channels.json.

Usage:  python3 scripts/fetch_logos.py [--base https://wh736718.ispot.cc]

Outputs (upload the CONTENTS of public/ to the same web root as channels.json):
  public/channels.json   rewritten list (also carries the "mpv" flags)
  public/logos/<slug>.<ext>
  assets/channels.json   built-in fallback list, rewritten the same way

Logos that fail to download keep their original URL; the app shows the
channel initial for those. SVG logos are skipped (unsupported by the app).
"""
import concurrent.futures as cf
import hashlib
import json
import sys
from io import BytesIO
from pathlib import Path
from urllib.request import Request, urlopen

try:
    from PIL import Image
except ImportError:
    Image = None  # logos stored as-is; install Pillow for the small 96px versions

ROOT = Path(__file__).resolve().parent.parent
BASE = "https://wh736718.ispot.cc"
UA = "Mozilla/5.0"
CT_EXT = {
    "image/png": "png",
    "image/jpeg": "jpg",
    "image/jpg": "jpg",
    "image/webp": "webp",
    "image/gif": "gif",
}


def slug(url: str, ext: str) -> str:
    return f"{hashlib.md5(url.encode()).hexdigest()[:12]}.{ext}"


LOGO_PX = 96  # rendered at 46dp: 96px covers 2x density, keeps the list light


def optimize(data: bytes) -> bytes:
    """Downscale to 96px PNG (~5 KB instead of ~50 KB): faster on weak boxes."""
    if Image is None:
        return data
    try:
        im = Image.open(BytesIO(data))
        im.thumbnail((LOGO_PX, LOGO_PX))
        out = BytesIO()
        im.save(out, "PNG", optimize=True)
        return out.getvalue()
    except Exception:
        return data


def fetch(url: str):
    try:
        r = urlopen(Request(url, headers={"User-Agent": UA}), timeout=12)
        ct = (r.headers.get("Content-Type") or "").split(";")[0].strip().lower()
        if "svg" in ct:
            return None  # unsupported by the app
        data = r.read(2 * 1024 * 1024)
        ext = CT_EXT.get(ct)
        if ext is None:
            tail = url.split("/")[-1].split("?")[0]
            ext = tail.rsplit(".", 1)[-1].lower() if "." in tail else ""
            if ext not in ("png", "jpg", "jpeg", "webp", "gif"):
                return None
        if len(data) < 100:
            return None
        data = optimize(data)
        ext = "png" if Image is not None else ext
        return ext, data
    except Exception:
        return None


def main() -> None:
    base = BASE
    for i, a in enumerate(sys.argv):
        if a == "--base" and i + 1 < len(sys.argv):
            base = sys.argv[i + 1].rstrip("/")

    src = json.load(open(ROOT / "assets" / "channels.json", encoding="utf-8"))
    urls = sorted({c["logo"] for c in src if c.get("logo")})
    print(f"{len(urls)} distinct logos to rehost on {base}")

    out_dir = ROOT / "public" / "logos"
    out_dir.mkdir(parents=True, exist_ok=True)
    mapping, failed, total = {}, [], 0
    with cf.ThreadPoolExecutor(16) as ex:
        for url, res in zip(urls, ex.map(fetch, urls)):
            if res is None:
                failed.append(url)
                continue
            ext, data = res
            name = slug(url, ext)
            (out_dir / name).write_bytes(data)
            mapping[url] = f"{base}/logos/{name}"
            total += len(data)

    for c in src:
        u = c.get("logo") or ""
        if u in mapping:
            c["logo"] = mapping[u]

    json.dump(src, open(ROOT / "public" / "channels.json", "w", encoding="utf-8"),
              ensure_ascii=False, indent=1)
    json.dump(src, open(ROOT / "assets" / "channels.json", "w", encoding="utf-8"),
              ensure_ascii=False, indent=1)
    print(f"rehosted {len(mapping)}/{len(urls)} logos (~{total / 1024:.0f} KB), "
          f"failed/skipped {len(failed)}")
    for u in failed:
        print(f"  kept original URL: {u[:95]}")


if __name__ == "__main__":
    main()
