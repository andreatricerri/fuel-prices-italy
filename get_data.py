"""
get_data.py - Download fuel prices and the list of stations from the Italian
Ministry of Enterprises (MIMIT) and save clean CSVs ready for PostgreSQL.

Usage (from the project folder):
    python3 get_data.py                       # default quarters (see QUARTERS)
    python3 get_data.py 2026_1 2026_2         # only these quarters

Output:
    data/raw/*.tar.gz     -> quarterly archives exactly as published
    data/prices.csv       -> one row per station / fuel / service / Monday
    data/stations.csv     -> one row per station

The archives hold one file per day, about 100,000 rows each. One day a week
(Monday) is enough to follow prices over a year and keeps the table small.

Only the Python standard library is used: nothing to install.
"""

import csv
import datetime as dt
import io
import os
import re
import sys
import tarfile
import urllib.request

BASE = "https://opendatacarburanti.mise.gov.it/categorized/"
QUARTERS = ["2025_4", "2026_1", "2026_2", "2026_3"]
WEEKDAY = 0  # Monday
RAW = os.path.join("data", "raw")


def download(dataset, quarter):
    """Download one quarterly archive, unless it is already on disk."""
    path = os.path.join(RAW, f"{dataset}_{quarter}.tar.gz")
    if os.path.exists(path):
        print(f"  already here: {path}")
        return path
    url = f"{BASE}{dataset}/{quarter[:4]}/{quarter}_tr.tar.gz"
    print(f"  downloading {url}")
    request = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(request, timeout=120) as reply, open(path + ".part", "wb") as out:
        while chunk := reply.read(1 << 20):
            out.write(chunk)
    os.replace(path + ".part", path)
    return path


def daily_files(path):
    """Yield (date, header, rows) for each daily CSV in an archive."""
    with tarfile.open(path, "r:gz") as archive:
        for member in archive:
            if not member.isfile():
                continue
            text = io.TextIOWrapper(archive.extractfile(member), encoding="utf-8", errors="replace")
            found = re.search(r"(\d{4})-(\d\d)-(\d\d)", text.readline())  # "Estrazione del 2026-01-05"
            if not found:
                print(f"  skipped {member.name}: no extraction date")
                continue
            header = text.readline().rstrip("\r\n")
            # The separator changed from ';' to '|' on 10 February 2026
            separator = "|" if "|" in header else ";"
            yield dt.date(*map(int, found.groups())), separator, text


def main():
    quarters = sys.argv[1:] or QUARTERS
    if not all(re.fullmatch(r"\d{4}_[1-4]", q) for q in quarters):
        sys.exit("Quarters must look like 2026_1")
    os.makedirs(RAW, exist_ok=True)

    print("Prices")
    kept = broken = 0
    with open(os.path.join("data", "prices.csv"), "w", newline="", encoding="utf-8") as out:
        writer = csv.writer(out)
        writer.writerow(["price_date", "station_id", "fuel", "price", "is_self", "reported_at"])
        for quarter in quarters:
            for day, separator, lines in daily_files(download("prezzo_alle_8", quarter)):
                if day.weekday() != WEEKDAY:
                    continue
                for line in lines:
                    fields = line.rstrip("\r\n").split(separator)
                    if len(fields) != 5:
                        broken += 1
                        continue
                    writer.writerow([day, *fields])
                    kept += 1
    print(f"  {kept:,} rows kept, {broken:,} broken rows skipped")

    print("Stations")
    # First and last quarter: this also covers stations that closed during the period
    stations, broken = {}, 0
    for quarter in sorted({quarters[0], quarters[-1]}):
        for day, separator, lines in daily_files(download("anagrafica_impianti_attivi", quarter)):
            if day.weekday() != WEEKDAY:
                continue
            for line in lines:
                fields = line.rstrip("\r\n").split(separator)
                if len(fields) != 10:  # a separator inside a name or an address
                    broken += 1
                    continue
                known = stations.get(fields[0])
                if known is None or known[0] <= day:
                    stations[fields[0]] = (day, fields)
    with open(os.path.join("data", "stations.csv"), "w", newline="", encoding="utf-8") as out:
        writer = csv.writer(out)
        writer.writerow(["station_id", "operator", "brand", "road_type", "name", "address",
                         "municipality", "province", "latitude", "longitude"])
        writer.writerows(fields for _, fields in stations.values())
    print(f"  {len(stations):,} stations, {broken:,} broken rows skipped")


if __name__ == "__main__":
    main()
