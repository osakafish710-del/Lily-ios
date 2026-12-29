#!/usr/bin/env python3
"""Fetch Hibiki binary assets that are not committed to the fork.

The GitHub integration used to push this diff only accepts UTF-8 text files,
so the bundled fonts and the Hibiki alternate icon are produced here instead
of being pushed:

- Fonts are downloaded from the official google/fonts repository (OFL) into
  App/Resources/Fonts/, with each OFL.txt beside them so the license ships
  with the app. A font that cannot be fetched is skipped with a warning and
  the app falls back to the system font for that choice; the build goes on.
- Audiowide is fetched to build/hibiki-assets/ for scripts/hibiki-icon.swift,
  which draws the white "hibiki" on a purple gradient alternate icon.

Run before building: python3 scripts/hibiki-assets.py
"""

from __future__ import annotations

import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FONT_DIR = ROOT / "App/Resources/Fonts"
ASSET_DIR = ROOT / "build/hibiki-assets"
BASE = "https://raw.githubusercontent.com/google/fonts/main/ofl"

# (google/fonts directory, font file, destination file name, license URL or None)
# google/fonts has no OFL.txt for mplusrounded1c, so its license comes from
# the upstream M+ FONTS repository.
FONTS = [
    ("dotgothic16", "DotGothic16-Regular.ttf", "hibiki_dotgothic.ttf", None),
    ("kaiseidecol", "KaiseiDecol-Regular.ttf", "hibiki_kaisei_decol.ttf", None),
    (
        "mplusrounded1c",
        "MPLUSRounded1c-Regular.ttf",
        "hibiki_mplus_rounded.ttf",
        "https://raw.githubusercontent.com/coz-m/MPLUS_FONTS/master/OFL.txt",
    ),
    ("rampartone", "RampartOne-Regular.ttf", "hibiki_rampart.ttf", None),
    ("shipporimincho", "ShipporiMincho-Regular.ttf", "hibiki_shippori_mincho.ttf", None),
    ("yuseimagic", "YuseiMagic-Regular.ttf", "hibiki_yusei_magic.ttf", None),
    ("zendots", "ZenDots-Regular.ttf", "hibiki_zen_dots.ttf", None),
]

ICON_FONT = ("audiowide", "Audiowide-Regular.ttf")


def download(url: str) -> bytes:
    """Download with retries; raise naming the URL and the cause."""
    last_error: Exception | None = None
    for attempt in range(1, 4):
        try:
            request = urllib.request.Request(url, headers={"User-Agent": "hibiki-fetch-assets"})
            with urllib.request.urlopen(request, timeout=120) as response:
                return response.read()
        except urllib.error.HTTPError as error:
            last_error = error
            print(f"download attempt {attempt}/3 failed: HTTP {error.code} {url}")
            if error.code in (403, 404):
                break  # Retrying will not fix a missing/forbidden file.
        except (urllib.error.URLError, TimeoutError, ConnectionError) as error:
            last_error = error
            print(f"download attempt {attempt}/3 failed: {error} ({url})")
        if attempt < 3:
            time.sleep(2 * attempt)
    raise RuntimeError(f"could not download {url}: {last_error}")


def fetch(directory: str, filename: str, destination: Path, license_url: str | None) -> None:
    data = download(f"{BASE}/{directory}/{filename}")
    if not data.startswith(b"\x00\x01\x00\x00"):
        raise RuntimeError(f"downloaded {filename} does not look like a TTF font")
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_bytes(data)
    print(f"font {destination.name}: {len(data)} bytes")
    license_data = download(license_url or f"{BASE}/{directory}/OFL.txt")
    license_data = license_data.replace(b"\r\n", b"\n")
    license_path = FONT_DIR / f"hibiki-{directory}-OFL.txt"
    license_path.parent.mkdir(parents=True, exist_ok=True)
    license_path.write_bytes(b"\n".join(line.rstrip() for line in license_data.split(b"\n")))
    print(f"license {license_path.name}: {len(license_data)} bytes")


def main() -> int:
    sys.stdout.reconfigure(line_buffering=True)  # type: ignore[union-attr]
    missing = []
    for directory, filename, destination, license_url in FONTS:
        try:
            fetch(directory, filename, FONT_DIR / destination, license_url)
        except RuntimeError as error:
            print(f"WARNING: skipping {destination}: {error}")
            missing.append(destination)
    try:
        fetch(ICON_FONT[0], ICON_FONT[1], ASSET_DIR / ICON_FONT[1], None)
    except RuntimeError as error:
        print(f"WARNING: no Audiowide for the icon: {error}")
    if missing:
        print(f"WARNING: {len(missing)} bundled font(s) missing, those choices fall back: {', '.join(missing)}")
    print("hibiki assets ready")
    return 0


if __name__ == "__main__":
    sys.exit(main())
