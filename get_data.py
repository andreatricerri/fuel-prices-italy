"""
get_data.py - Get fuel prices and the list of stations from the Italian
Ministry of Enterprises (MIMIT) and save clean CSVs ready for PostgreSQL.

Usage (from the project folder):
    python3 get_data.py                       # default quarters (see QUARTERS)
    python3 get_data.py 2026_1 2026_2         # only these quarters
    python3 get_data.py --local               # no download: use the files that
                                              # you put in data/raw by hand

Output:
    data/raw/             -> files exactly as published
    data/prices.csv       -> one row per station / fuel / service / Monday
    data/stations.csv     -> one row per station

The price archives hold one file per day, about 100,000 rows each. One day a
week (Monday) is enough to follow prices over a year and keeps the table small.
The Ministry's server is slow: an interrupted download resumes where it stopped.

Only the Python standard library is used: nothing to install.
"""

import csv
import datetime as dt
import glob
import io
import os
import re
import sys
import tarfile
import time
import urllib.request

PRICES_URL = "https://opendatacarburanti.mise.gov.it/categorized/prezzo_alle_8/{year}/{quarter}_tr.tar.gz"
STATIONS_URL = "https://www.mimit.gov.it/images/exportCSV/anagrafica_impianti_attivi.csv"
QUARTERS = ["2025_4", "2026_1", "2026_2", "2026_3"]
WEEKDAY = 0  # Monday
RAW = os.path.join("data", "raw")


def download(url, name):
    """Download one file, unless it is already on disk. Retry and resume."""
    path = os.path.join(RAW, name)
    if os.path.exists(path):
        print(f"  already here: {name}")
        return
    print(f"  downloading {url}")
    part = path + ".part"
    for attempt in range(1, 21):
        done = os.path.getsize(part) if os.path.exists(part) else 0
        request = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0", "Range": f"bytes={done}-"})
        try:
            with urllib.request.urlopen(request, timeout=60) as reply:
                if reply.status != 206:  # the server ignored the resume request
                    done = 0
                total = done + int(reply.headers.get("Content-Length") or 0)
                with open(part, "ab" if done else "wb") as out:
                    while chunk := reply.read(1 << 18):
                        out.write(chunk)
                        done += len(chunk)
                        print(f"\r  {done / 1e6:6.1f} of {total / 1e6:.1f} MB", end="", flush=True)
            if done >= total:
                print()
                os.replace(part, path)
                return
        except OSError as error:
            print(f"\n  attempt {attempt}: {error}, trying again")
            time.sleep(5)
    sys.exit(f"Could not download {url}")


def read_file(text):
    """Return (date, separator, header) and leave the file at the first data row."""
    found = re.search(r"(\d{4})-(\d\d)-(\d\d)", text.readline())  # "Estrazione del 2026-01-05"
    header = text.readline().rstrip("\r\n")
    # The separator changed from ';' to '|' on 10 February 2026
    separator = "|" if "|" in header else ";"
    day = dt.date(*map(int, found.groups())) if found else None
    return day, separator, header.lower()


def rows(text, separator, columns):
    """Yield the rows with the right number of columns, and None for the others."""
    for line in text:
        fields = line.rstrip("\r\n").split(separator)
        yield fields if len(fields) == columns else None


def main():
    arguments = sys.argv[1:]
    os.makedirs(RAW, exist_ok=True)
    if arguments != ["--local"]:
        quarters = arguments or QUARTERS
        if not all(re.fullmatch(r"\d{4}_[1-4]", q) for q in quarters):
            sys.exit("Quarters must look like 2026_1")
        download(STATIONS_URL, "anagrafica_impianti_attivi.csv")
        for quarter in quarters:
            download(PRICES_URL.format(year=quarter[:4], quarter=quarter), f"prezzo_alle_8_{quarter}.tar.gz")

    # File names do not matter: the header says what each file holds
    archives = sorted(glob.glob(os.path.join(RAW, "*.gz")) + glob.glob(os.path.join(RAW, "*.tar")))
    lists = glob.glob(os.path.join(RAW, "*.csv"))
    if not archives or not lists:
        sys.exit("data/raw needs at least one price archive (.tar.gz) and the list of stations (.csv)")

    print("Prices")
    kept = broken = 0
    seen = set()  # the same week may be in two files
    with open(os.path.join("data", "prices.csv"), "w", newline="", encoding="utf-8") as out:
        writer = csv.writer(out)
        writer.writerow(["price_date", "station_id", "fuel", "price", "is_self", "reported_at"])
        for path in archives:
            with tarfile.open(path, "r:*") as archive:
                for member in archive:
                    if not member.isfile():
                        continue
                    text = io.TextIOWrapper(archive.extractfile(member), encoding="utf-8", errors="replace")
                    day, separator, header = read_file(text)
                    if day is None or "desccarburante" not in header:
                        continue
                    if day.weekday() != WEEKDAY or day in seen:
                        continue
                    seen.add(day)
                    for fields in rows(text, separator, 5):
                        if fields is None:
                            broken += 1
                            continue
                        writer.writerow([day, *fields])
                        kept += 1
            print(f"  {os.path.basename(path)}: {len(seen)} weeks so far")
    print(f"  {kept:,} rows kept, {broken:,} broken rows skipped")

    print("Stations")
    stations, broken = {}, 0
    for path in lists:
        with open(path, encoding="utf-8", errors="replace") as text:
            _, separator, header = read_file(text)
            if "bandiera" not in header:
                continue
            for fields in rows(text, separator, 10):
                if fields is None:  # a separator inside a name or an address
                    broken += 1
                else:
                    stations[fields[0]] = fields
    with open(os.path.join("data", "stations.csv"), "w", newline="", encoding="utf-8") as out:
        writer = csv.writer(out)
        writer.writerow(["station_id", "operator", "brand", "road_type", "name", "address",
                         "municipality", "province", "latitude", "longitude"])
        writer.writerows(stations.values())
    print(f"  {len(stations):,} stations, {broken:,} broken rows skipped")


if __name__ == "__main__":
    main()
