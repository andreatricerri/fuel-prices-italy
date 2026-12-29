-- =====================================================================
-- 02_data_checks.sql - how much was loaded, and what cleaning removed
-- =====================================================================

-- Period and size
SELECT MIN(price_date) AS first_day, MAX(price_date) AS last_day,
       COUNT(DISTINCT price_date) AS weeks, COUNT(DISTINCT station_id) AS stations,
       COUNT(*) AS clean_rows
FROM fact_price;

-- Rows removed by cleaning, standard fuels only
SELECT raw_rows, clean_rows, ROUND(100.0 * (raw_rows - clean_rows) / raw_rows, 1) AS removed_pct
FROM (SELECT COUNT(*) AS raw_rows FROM prices_raw
      WHERE LOWER(TRIM(fuel)) IN ('benzina', 'gasolio', 'gpl', 'metano')) r,
     (SELECT COUNT(*) AS clean_rows FROM fact_price) c;

-- Weeks missing from the archive (should return no rows)
SELECT d::DATE AS missing_week
FROM GENERATE_SERIES((SELECT MIN(price_date) FROM fact_price),
                     (SELECT MAX(price_date) FROM fact_price), INTERVAL '7 days') d
WHERE NOT EXISTS (SELECT 1 FROM fact_price WHERE price_date = d::DATE);

-- Prices without a station in the list, and provinces without a region
SELECT COUNT(*) FILTER (WHERE s.station_id IS NULL)                         AS rows_without_station,
       COUNT(*) FILTER (WHERE s.station_id IS NOT NULL AND r.region IS NULL) AS rows_without_region,
       COUNT(*)                                                             AS all_rows
FROM fact_price f
LEFT JOIN dim_station s USING (station_id)
LEFT JOIN dim_region  r USING (province);
