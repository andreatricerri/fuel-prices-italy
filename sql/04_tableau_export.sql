-- =====================================================================
-- 04_tableau_export.sql - small CSVs for Tableau Public
--     mkdir -p data/tableau
--     psql -d fuel_prices -f sql/04_tableau_export.sql
-- =====================================================================
\set ON_ERROR_STOP on

-- 1) Weekly average by province, fuel, service, road type and brand type.
--    price_sum and price_count let Tableau rebuild correct averages at any level.
CREATE OR REPLACE VIEW v_weekly AS
SELECT price_date, area, region, province, fuel,
       CASE WHEN is_self THEN 'Self-service' ELSE 'Full service' END AS service,
       road_type, CASE WHEN is_unbranded THEN 'Unbranded' ELSE 'Branded' END AS brand_type,
       SUM(price) AS price_sum, COUNT(*) AS price_count
FROM prices
GROUP BY 1, 2, 3, 4, 5, 6, 7, 8;

-- 2) Every station on the last day, for the map
CREATE OR REPLACE VIEW v_stations AS
SELECT station_id, name, brand, road_type, municipality, province, region, latitude, longitude,
       MAX(price) FILTER (WHERE fuel = 'Petrol') AS petrol_self,
       MAX(price) FILTER (WHERE fuel = 'Diesel') AS diesel_self
FROM prices
WHERE is_self AND price_date = (SELECT MAX(price_date) FROM fact_price) AND latitude IS NOT NULL
GROUP BY 1, 2, 3, 4, 5, 6, 7, 8, 9;

\copy (SELECT * FROM v_weekly)   TO 'data/tableau/weekly.csv'   WITH (FORMAT csv, HEADER true)
\copy (SELECT * FROM v_stations) TO 'data/tableau/stations.csv' WITH (FORMAT csv, HEADER true)
