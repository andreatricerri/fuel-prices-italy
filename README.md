# Fuel prices in Italy – MIMIT open data (Python, PostgreSQL, Tableau)

**Question:** how much do fuel prices change across Italy, and what makes a station expensive?

**Short answer:** in one year a 50-litre tank became **€22 dearer for petrol and €37 for diesel**. Diesel overtook petrol in January 2026, the week the tax on the two fuels was made equal. After that, what matters most is not the region or the brand but how you fill up: full service costs **€7 more per tank** at the same station, and the motorway more than €4.

**[Interactive dashboard on Tableau Public](https://public.tableau.com/app/profile/andrea.tricerri/viz/FuelPricesinItaly/Overview)**: one page explains the prices, the other finds the cheapest stations near you.

[![Prices, regions and cost of a tank](images/dashboard_overview.png)](https://public.tableau.com/app/profile/andrea.tricerri/viz/FuelPricesinItaly/Overview)

[![Map of every station and the cheapest ones](images/dashboard_stations.png)](https://public.tableau.com/app/profile/andrea.tricerri/viz/FuelPricesinItaly/Overview)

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
psql -d fuel_prices -f sql/03_analysis.sql           # the 7 business questions
mkdir -p data/tableau
psql -d fuel_prices -f sql/04_tableau_export.sql     # CSVs for the dashboard
```

## Key findings

Self-service prices, 6 October 2025 to 28 September 2026: 52 weeks, about 21,500 stations a week, 3.8 million prices.

| # | Question | Result |
| --- | --- | --- |
| 1 | How did prices move? | Petrol from €1.711 to €2.157 a litre (+26%), diesel from €1.640 to €2.375 (+45%) |
| 2 | When did diesel become dearer than petrol? | In one week: it cost more at **0.9% of stations on 29 December and 64% on 5 January**. By the end of September, at 99.9% |
| 3 | Which regions are most expensive? | Trentino-Alto Adige and Basilicata for petrol, about 5 cents a litre above Marche, the cheapest. All 20 regions are within that range |
| 4 | How much more does the motorway cost? | €4.31 per 50-litre tank for petrol and €4.79 for diesel, self-service |
| 5 | What does full service cost at the same station? | 13.9 cents a litre, or **€6.95 per tank** |
| 6 | Are unbranded stations cheaper than those around them? | Yes, but little: 0.5 cents a litre for petrol, 0.8 for diesel. Less than €1 per tank |
| 7 | How much can a driver save by choosing the station? | €4.36 per tank on average between the dearest 10% and the cheapest 10% in the same province |

The jumps match three tax changes: [equal excise duty on both fuels](https://www.gestoricarburanti.it/2025/10/20/carburanti-scatta-lallineamento-definitivo-delle-accise-litalia-al-vertice-ue-per-tassazione-sul-gasolio/) from 1 January 2026, a temporary cut from 19 March, and a [smaller discount on petrol](https://www.pmi.it/economia/mercati/491352/taglio-accise-carburanti-proroga-1-maggio.html) from 2 May.

## What the data taught me

- **Livigno is a duty-free area.** Its 12 stations sell petrol about 50 cents cheaper and made Sondrio look like the province with the largest savings (€28 per tank). They are left out of the comparisons.
- **Some prices are frozen.** A few systems keep sending the same price for months: they topped the list of cheapest stations at €1.56 while the average was €2.16. Petrol and diesel prices unchanged for more than 8 weeks are dropped.
- **One day can mislead.** On 28 September about 800 Eni stations all sold petrol at exactly €1.990. The saving in question 7 is therefore an average over the whole year.

## Cleaning rules

- Only petrol, diesel, LPG and methane: premium fuels have a different name for each brand.
- If a station reports the same price twice, the latest report wins.
- Prices reported more than 30 days earlier are dropped as stale.
- Petrol and diesel prices identical for more than 8 weeks are dropped as frozen.
- Prices more than 40% away from the day's median are dropped as typing errors.
- The list of stations is the current one, so stations that closed during the period have prices but no region: `02_data_checks.sql` counts them.
- Coordinates are optional in the source: they are kept only if they fall inside Italy.

## Limitations

- One day a week: changes within the week are not visible.
- Averages count every station once, because the source has no sales volumes.
- About 4% of prices belong to stations no longer in the list, so they have no region or brand.
