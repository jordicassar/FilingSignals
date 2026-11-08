import json
import os
import sys
import urllib.request
import zipfile
import shutil
from datetime import datetime, timezone
from pathlib import Path

# Project Root
ROOT = Path(__file__).resolve().parent.parent

# Raw root
RAW = ROOT / "data" / "raw"

# List of eight quarters spanning from 2023 -> 2024
QUARTERS = ["2023q1", "2023q2", "2023q3", "2023q4", "2024q1", "2024q2", "2024q3", "2024q4"]

# Manifest root
MANIFEST = RAW / "manifest.json"

# SEC ZIP URL
SEC_ZIP_URL = "https://www.sec.gov/files/dera/data/financial-statement-data-sets/{quarter}.zip"
# SEC FILES
SEC_FILES = ("sub.txt", "num.txt", "pre.txt", "tag.txt")
# TICKERS URL
TICKER_URL = "https://www.sec.gov/files/company_tickers_exchange.json"
# STOOQ ZIP -> stores the stooq price file
STOOQ_ZIP = RAW / "stooq" / "d_us_txt.zip"


def fetch(url, dest, user_agent):

    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".part")
    request = urllib.request.Request(url, headers={"User-Agent": user_agent})
    with urllib.request.urlopen(request, timeout=120) as response, open(tmp, "wb") as out:
        while True:
            chunk = response.read(1024 * 1024)
            if chunk == b"":
                break
            out.write(chunk)
    tmp.replace(dest)

def unzip(zip_path, dest):
    tmp = dest.with_name(dest.name + ".tmp")
    shutil.rmtree(tmp, ignore_errors=True)
    tmp.mkdir(parents=True, exist_ok=True)

    with zipfile.ZipFile(zip_path) as zf:
        zf.extractall(tmp)
        shutil.rmtree(dest, ignore_errors=True)
        tmp.rename(dest)

def record(manifest, key, url):
    manifest[key] = {
        "url": url,
        "downloaded_at": datetime.now(timezone.utc).isoformat(),
    }

def get_sec_quarter(quarter, manifest, user_agent):
    dest = RAW / "sec" / quarter
    url = SEC_ZIP_URL.format(quarter=quarter)
    if all((dest / name).exists() for name in SEC_FILES):
        print(f"{quarter}: already present")
        return
    zip_path = RAW / "sec" / f"{quarter}.zip"
    print(f"{quarter}: downloading {url}")
    fetch(url, zip_path, user_agent)
    unzip(zip_path, dest)
    zip_path.unlink()
    record(manifest, quarter, url)

def get_tickers(manifest, user_agent):
    dest = RAW / "tickers" / "company_tickers_exchange.json"

    if dest.exists():
        print("tickers: already present")
        return
    print(f"tickers: downloading {TICKER_URL}")
    fetch(TICKER_URL, dest, user_agent)

    try:
        data = json.loads(dest.read_text(encoding="utf-8"))
    except json.JSONDecodeError:
        dest.unlink()
        sys.exit("tickers: response was not JSON, check SEC_USER_AGENT")

    if "fields" not in data or "data" not in data:
        dest.unlink()
        sys.exit("tickers: unexpected response, check SEC_USER_AGENT")
    record(manifest, "tickers", TICKER_URL)

def get_stooq():
    dest = RAW / "stooq" / "d_us_txt"

    if not STOOQ_ZIP.exists():
        print("stooq: d_us_txt.zip not found. Download it by hand")
        print(" https://stooq.com/db/h -> Daily -> U.S -> ASCII")
        print(f" save it as {STOOQ_ZIP}")
        return
    if dest.exists():
        print("stooq: already present")
        return
    print("stooq: unzipping")
    unzip(STOOQ_ZIP, dest)

def main():
    user_agent = os.environ.get("SEC_USER_AGENT")
    if not user_agent:
        sys.exit('Set SEC_USER_AGENT, e.g. export SEC_USER_AGENT="Your Name you@example.com"')
    if MANIFEST.exists():
        manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
    else: 
        manifest = {}
    try:
        for quarter in QUARTERS:
            get_sec_quarter(quarter, manifest, user_agent)
        get_tickers(manifest, user_agent)
        get_stooq()
    finally:
        MANIFEST.parent.mkdir(parents=True, exist_ok=True)
        MANIFEST.write_text(json.dumps(manifest, indent=2), encoding="utf-8")

if __name__ == "__main__":
    main()