-- =====================================================================
-- 01_create_and_load.sql
-- Loads the CSVs produced by get_data.py and builds a small star schema:
--   dim_region, dim_station (dimensions) and fact_price (facts).
-- Run it from the project folder with:
--     psql -d fuel_prices -f sql/01_create_and_load.sql
-- (\copy is a psql command: it does not work inside DBeaver)
-- =====================================================================
\set ON_ERROR_STOP on

DROP TABLE IF EXISTS fact_price, dim_station, dim_region, prices_raw, stations_raw CASCADE;

-- Raw tables: everything as text, so a dirty value never stops the load
CREATE TABLE prices_raw (
    price_date TEXT, station_id TEXT, fuel TEXT, price TEXT, is_self TEXT, reported_at TEXT
);
CREATE TABLE stations_raw (
    station_id TEXT, operator TEXT, brand TEXT, road_type TEXT, name TEXT, address TEXT,
    municipality TEXT, province TEXT, latitude TEXT, longitude TEXT
);

\copy prices_raw   FROM 'data/prices.csv'   WITH (FORMAT csv, HEADER true)
\copy stations_raw FROM 'data/stations.csv' WITH (FORMAT csv, HEADER true)

-- ---------------------------------------------------------------------
-- Province -> region. The source only has the province code.
-- ---------------------------------------------------------------------
CREATE TABLE dim_region (
    province VARCHAR(2)  PRIMARY KEY,
    region   VARCHAR(25) NOT NULL,
    area     VARCHAR(10) NOT NULL       -- North, Centre, South, Islands
);
INSERT INTO dim_region
SELECT UNNEST(STRING_TO_ARRAY(codes, ' ')), region, area
FROM (VALUES
    ('AO',                                  'Valle d''Aosta',        'North'),
    ('AL AT BI CN NO TO VB VC',             'Piemonte',              'North'),
    ('GE IM SP SV',                         'Liguria',               'North'),
    ('BG BS CO CR LC LO MB MI MN PV SO VA', 'Lombardia',             'North'),
    ('BZ TN',                               'Trentino-Alto Adige',   'North'),
    ('BL PD RO TV VE VI VR',                'Veneto',                'North'),
    ('GO PN TS UD',                         'Friuli-Venezia Giulia', 'North'),
    ('BO FC FE MO PC PR RA RE RN',          'Emilia-Romagna',        'North'),
    ('AR FI GR LI LU MS PI PO PT SI',       'Toscana',               'Centre'),
    ('PG TR',                               'Umbria',                'Centre'),
    ('AN AP FM MC PU',                      'Marche',                'Centre'),
    ('FR LT RI RM VT',                      'Lazio',                 'Centre'),
    ('AQ CH PE TE',                         'Abruzzo',               'South'),
    ('CB IS',                               'Molise',                'South'),
    ('AV BN CE NA SA',                      'Campania',              'South'),
    ('BA BR BT FG LE TA',                   'Puglia',                'South'),
    ('MT PZ',                               'Basilicata',            'South'),
    ('CS CZ KR RC VV',                      'Calabria',              'South'),
    ('AG CL CT EN ME PA RG SR TP',          'Sicilia',               'Islands'),
    ('CA CI NU OG OR OT SS SU VS',          'Sardegna',              'Islands')
) AS r(codes, region, area);

-- ---------------------------------------------------------------------
-- Stations: trimmed text, unbranded stations under one name, coordinates
-- kept only when they fall inside Italy (they are optional in the source)
-- ---------------------------------------------------------------------
CREATE TABLE dim_station AS
WITH typed AS (
    SELECT station_id::INT                                           AS station_id,
           COALESCE(NULLIF(TRIM(brand), ''), 'Unknown')              AS brand,
           CASE WHEN road_type ILIKE 'autostrad%' THEN 'Motorway' ELSE 'Road' END AS road_type,
           TRIM(REGEXP_REPLACE(name, '\s+', ' ', 'g'))               AS name,
           INITCAP(TRIM(REGEXP_REPLACE(address, '\s+', ' ', 'g')))   AS address,
           INITCAP(TRIM(municipality))                               AS municipality,
           UPPER(TRIM(province))                                     AS province,
           CASE WHEN latitude  ~ '^\d+(\.\d+)?$' THEN latitude::NUMERIC  END AS lat,
           CASE WHEN longitude ~ '^\d+(\.\d+)?$' THEN longitude::NUMERIC END AS lon
    FROM stations_raw
    WHERE station_id ~ '^\d+$'
)
SELECT station_id, brand, brand ILIKE 'pompe bianche%' AS is_unbranded,
       -- Livigno is a duty-free area: its prices carry no excise duty
       municipality = 'Livigno' AS is_duty_free,
       road_type, name, address, municipality, province,
       CASE WHEN lat BETWEEN 35 AND 47.5 AND lon BETWEEN 6 AND 19 THEN lat END AS latitude,
       CASE WHEN lat BETWEEN 35 AND 47.5 AND lon BETWEEN 6 AND 19 THEN lon END AS longitude
FROM typed;
ALTER TABLE dim_station ADD PRIMARY KEY (station_id);

-- ---------------------------------------------------------------------
-- Prices. Five cleaning rules:
--   1. only the four standard fuels (premium fuels have brand names)
--   2. duplicates: the last price reported wins
--   3. stale prices: reported more than 30 days earlier are dropped
--   4. outliers: more than 40% away from the day's median for that fuel
--      and service are typing errors (0.001, 9.999, a missing digit)
--   5. frozen prices: petrol and diesel that stay identical for more than
--      8 weeks are dropped from then on. Some systems keep sending an old
--      price every few days, so rule 3 does not catch them.
-- ---------------------------------------------------------------------
CREATE TABLE fact_price AS
WITH typed AS (
    SELECT price_date::DATE                                AS price_date,
           station_id::INT                                 AS station_id,
           CASE LOWER(TRIM(fuel)) WHEN 'benzina' THEN 'Petrol'
                                  WHEN 'gasolio' THEN 'Diesel'
                                  WHEN 'gpl'     THEN 'LPG'
                                  WHEN 'metano'  THEN 'Methane' END AS fuel,
           is_self = '1'                                   AS is_self,
           price::NUMERIC(6,3)                             AS price,
           TO_TIMESTAMP(reported_at, 'DD/MM/YYYY HH24:MI:SS') AS reported_at
    FROM prices_raw
    WHERE LOWER(TRIM(fuel)) IN ('benzina', 'gasolio', 'gpl', 'metano')
      AND station_id ~ '^\d+$'
      AND price ~ '^\d{1,3}(\.\d+)?$'
), latest AS (
    SELECT *, ROW_NUMBER() OVER (PARTITION BY price_date, station_id, fuel, is_self
                                 ORDER BY reported_at DESC, price) AS rn
    FROM typed
), fresh AS (
    SELECT * FROM latest
    WHERE rn = 1 AND reported_at >= price_date - INTERVAL '30 days'
), medians AS (
    SELECT price_date, fuel, is_self,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY price) AS median_price
    FROM fresh
    GROUP BY price_date, fuel, is_self
), plausible AS (
    SELECT f.price_date, f.station_id, f.fuel, f.is_self, f.price,
           (f.price IS DISTINCT FROM LAG(f.price) OVER w)::INT AS is_new_price
    FROM fresh f
    JOIN medians m USING (price_date, fuel, is_self)
    WHERE f.price BETWEEN 0.6 * m.median_price AND 1.4 * m.median_price
    WINDOW w AS (PARTITION BY f.station_id, f.fuel, f.is_self ORDER BY f.price_date)
), runs AS (          -- gaps and islands: each run is a period with one price
    SELECT *, SUM(is_new_price) OVER (PARTITION BY station_id, fuel, is_self ORDER BY price_date) AS run_id
    FROM plausible
), aged AS (
    SELECT *, price_date - MIN(price_date) OVER (PARTITION BY station_id, fuel, is_self, run_id) AS days_unchanged
    FROM runs
)
SELECT price_date, station_id, fuel, is_self, price
FROM aged
WHERE fuel IN ('LPG', 'Methane') OR days_unchanged <= 56;

ALTER TABLE fact_price ADD PRIMARY KEY (price_date, station_id, fuel, is_self);
ANALYZE;

-- One readable view for the analysis
CREATE VIEW prices AS
SELECT f.*, s.brand, s.is_unbranded, s.is_duty_free, s.road_type, s.name, s.address,
       s.municipality, s.province,
       s.latitude, s.longitude, r.region, r.area
FROM fact_price f
JOIN dim_station s USING (station_id)
JOIN dim_region  r USING (province);
