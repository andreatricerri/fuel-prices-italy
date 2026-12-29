-- =====================================================================
-- 04_tableau_export.sql - small CSVs for Tableau Public
--     mkdir -p data/tableau
--     psql -d fuel_prices -f sql/04_tableau_export.sql
-- Sums and counts are exported instead of averages, so that Tableau
-- computes correct averages for any filter.
-- =====================================================================
\set ON_ERROR_STOP on
DROP VIEW IF EXISTS v_weekly, v_stations, v_brands;

-- 1) One row per week, region, fuel, service and road type.
--    vs_italy_sum:   difference from the Italian average of that week (road, self-service)
--    full_extra_sum: full service minus self-service at the same station
CREATE VIEW v_weekly AS
WITH base AS (
    SELECT * FROM prices WHERE fuel IN ('Petrol', 'Diesel') AND NOT is_duty_free
), italy AS (
    SELECT price_date, fuel, AVG(price) AS avg_price
    FROM base WHERE is_self AND road_type = 'Road'
    GROUP BY price_date, fuel
)
SELECT b.price_date, b.region, b.fuel,
       CASE WHEN b.is_self THEN 'Self-service' ELSE 'Full service' END AS service,
       b.road_type,
       SUM(b.price)                                                    AS price_sum,
       COUNT(*)                                                        AS price_count,
       COALESCE(ROUND(SUM(b.price - i.avg_price)
             FILTER (WHERE b.is_self AND b.road_type = 'Road'), 4), 0) AS vs_italy_sum,
       COUNT(*) FILTER (WHERE b.is_self AND b.road_type = 'Road')      AS vs_italy_count,
       COALESCE(SUM(f.price - b.price), 0)                             AS full_extra_sum,
       COUNT(f.price)                                                  AS full_extra_count
FROM base b
JOIN italy i USING (price_date, fuel)
LEFT JOIN fact_price f ON b.is_self AND NOT f.is_self AND f.price_date = b.price_date
                      AND f.station_id = b.station_id AND f.fuel = b.fuel
GROUP BY 1, 2, 3, 4, 5;

-- 2) Every station on the last day, compared with its own province
CREATE VIEW v_stations AS
SELECT station_id,
       CASE brand WHEN 'Pompe Bianche' THEN 'Unbranded' ELSE INITCAP(brand) END AS brand,
       municipality || ', ' || REGEXP_REPLACE(address, '\s*\d{5}(, .*)?$', '') AS address,
       province, region, road_type, latitude, longitude, fuel, price,
       ROUND(100 * (price - AVG(price) OVER (PARTITION BY province, fuel)), 1) AS cents_vs_province
FROM prices
WHERE is_self AND fuel IN ('Petrol', 'Diesel') AND NOT is_duty_free AND latitude IS NOT NULL
  AND price_date = (SELECT MAX(price_date) FROM fact_price);

-- 3) Brands against the stations around them, over the whole year
CREATE VIEW v_brands AS
WITH compared AS (
    SELECT brand, station_id, fuel,
           price - AVG(price) OVER (PARTITION BY price_date, province, fuel) AS diff
    FROM prices
    WHERE is_self AND fuel IN ('Petrol', 'Diesel') AND road_type = 'Road' AND NOT is_duty_free
)
SELECT CASE brand WHEN 'Pompe Bianche' THEN 'Unbranded' ELSE INITCAP(brand) END AS brand,
       fuel, COUNT(DISTINCT station_id) AS stations, ROUND(100 * AVG(diff), 2) AS cents_vs_province
FROM compared
GROUP BY brand, fuel
HAVING COUNT(DISTINCT station_id) >= 150;

\copy (SELECT * FROM v_weekly)   TO 'data/tableau/weekly.csv'   WITH (FORMAT csv, HEADER true)
\copy (SELECT * FROM v_stations) TO 'data/tableau/stations.csv' WITH (FORMAT csv, HEADER true)
\copy (SELECT * FROM v_brands)   TO 'data/tableau/brands.csv'   WITH (FORMAT csv, HEADER true)
