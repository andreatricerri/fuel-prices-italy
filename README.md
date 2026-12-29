# Fuel prices in Italy – MIMIT open data (Python, PostgreSQL, Tableau)

**Status: in progress, due January 2027.** The pipeline and the queries are written. The results and the Tableau dashboard come next, so there are no findings here yet.

**Question:** how much do fuel prices change across Italy, and what makes a station expensive?

## Data

[Fuel prices and list of stations](https://www.mimit.gov.it/it/open-data/elenco-dataset/carburanti-prezzi-praticati-e-anagrafica-degli-impianti), published as open data by the Italian Ministry of Enterprises (MIMIT, licence IODL 2.0). Station managers must report their prices, and the Ministry publishes the ones in force at 8 a.m. every day.

`get_data.py` downloads the quarterly price archives and the current list of stations with the Python standard library and keeps one day a week. The data files are not in this repository: run the script to recreate them.

## Tools

Python (download and first cleaning), PostgreSQL, Tableau Public.

## How to run

```bash
python3 get_data.py                                  # about 200 MB of downloads -> two CSVs
createdb fuel_prices
psql -d fuel_prices -f sql/01_create_and_load.sql    # star schema and cleaning
psql -d fuel_prices -f sql/02_data_checks.sql        # what was loaded and what was removed
psql -d fuel_prices -f sql/03_analysis.sql           # the 6 business questions
mkdir -p data/tableau
psql -d fuel_prices -f sql/04_tableau_export.sql     # CSVs for the dashboard
```

## Questions

1. How did prices move, week by week?
2. Which regions are most expensive, leaving motorways out?
3. How much more does a tank cost on the motorway?
4. What does full service cost at the same station, on the same day?
5. Are unbranded stations cheaper than the brands around them?
6. How much can a driver save by choosing the station?

## Cleaning rules

- Only petrol, diesel, LPG and methane: premium fuels have a different name for each brand.
- If a station reports the same price twice, the latest report wins.
- Prices reported more than 30 days earlier are dropped as stale.
- Prices more than 40% away from the day's median are dropped as typing errors.
- The list of stations is the current one, so stations that closed during the period have prices but no region: `02_data_checks.sql` counts them.
- Coordinates are optional in the source: they are kept only if they fall inside Italy.
