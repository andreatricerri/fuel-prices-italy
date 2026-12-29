-- =====================================================================
-- 03_analysis.sql - business questions, one query each
-- Petrol and diesel, self-service, unless stated otherwise.
-- Livigno is left out of the comparisons: it is a duty-free area, and its
-- petrol costs about 50 cents less than anywhere else.
-- =====================================================================

-- Q1. How did prices move, week by week? (LAG = change on the week before)
WITH weekly AS (
    SELECT fuel, price_date, AVG(price) AS avg_price
    FROM fact_price
    WHERE is_self AND fuel IN ('Petrol', 'Diesel')
    GROUP BY fuel, price_date
)
SELECT fuel, price_date, ROUND(avg_price, 3) AS avg_price,
       ROUND(100 * (avg_price / LAG(avg_price) OVER w - 1), 2) AS change_pct
FROM weekly
WINDOW w AS (PARTITION BY fuel ORDER BY price_date)
ORDER BY fuel, price_date;

-- Q2. When did diesel become more expensive than petrol?
--     Same station, same day: share of stations where diesel costs more.
SELECT p.price_date,
       ROUND(100.0 * AVG((d.price > p.price)::INT), 1) AS pct_stations_diesel_dearer,
       ROUND(100 * AVG(d.price - p.price), 1)          AS avg_gap_cents
FROM fact_price p
JOIN fact_price d USING (price_date, station_id, is_self)
WHERE p.is_self AND p.fuel = 'Petrol' AND d.fuel = 'Diesel'
GROUP BY p.price_date
ORDER BY p.price_date;

-- Q3. Which regions are most expensive? Motorways excluded: they would
--     penalise regions with more motorway stations.
WITH regional AS (
    SELECT fuel, region, area, AVG(price) AS avg_price, COUNT(DISTINCT station_id) AS stations
    FROM prices
    WHERE is_self AND fuel IN ('Petrol', 'Diesel') AND road_type = 'Road' AND NOT is_duty_free
    GROUP BY fuel, region, area
)
SELECT fuel, RANK() OVER (PARTITION BY fuel ORDER BY avg_price DESC) AS rank,
       region, area, stations, ROUND(avg_price, 3) AS avg_price,
       ROUND(100 * (avg_price - MIN(avg_price) OVER (PARTITION BY fuel)), 1) AS cents_above_cheapest
FROM regional
ORDER BY fuel, rank;

-- Q4. How much more does the motorway cost, on a 50-litre tank?
SELECT fuel, is_self,
       ROUND(AVG(price) FILTER (WHERE road_type = 'Motorway'), 3) AS motorway,
       ROUND(AVG(price) FILTER (WHERE road_type = 'Road'), 3)     AS road,
       ROUND(50 * (AVG(price) FILTER (WHERE road_type = 'Motorway')
                 - AVG(price) FILTER (WHERE road_type = 'Road')), 2) AS extra_eur_per_tank
FROM prices
WHERE fuel IN ('Petrol', 'Diesel')
GROUP BY fuel, is_self
ORDER BY fuel, is_self DESC;

-- Q5. What does full service cost at the SAME station on the SAME day?
--     Self-join: comparing averages would mix different stations.
SELECT s.fuel, COUNT(DISTINCT s.station_id) AS stations_with_both,
       ROUND(100 * AVG(a.price - s.price), 1) AS extra_cents_per_litre,
       ROUND(50 * AVG(a.price - s.price), 2)  AS extra_eur_per_tank
FROM fact_price s
JOIN fact_price a ON a.price_date = s.price_date AND a.station_id = s.station_id
                 AND a.fuel = s.fuel AND NOT a.is_self
WHERE s.is_self AND s.fuel IN ('Petrol', 'Diesel')
GROUP BY s.fuel;

-- Q6. Are unbranded stations cheaper than the big brands around them?
--     Each station is compared with the average of its own province that day,
--     so a brand is not judged by where its stations are.
WITH compared AS (
    SELECT brand, station_id, price,
           AVG(price) OVER (PARTITION BY price_date, province) AS province_avg
    FROM prices
    WHERE is_self AND fuel = 'Petrol' AND road_type = 'Road' AND NOT is_duty_free
)
SELECT brand, COUNT(DISTINCT station_id) AS stations,
       ROUND(100 * AVG(price - province_avg), 1) AS cents_vs_province
FROM compared
GROUP BY brand
HAVING COUNT(DISTINCT station_id) >= 100
ORDER BY cents_vs_province;

-- Q7. What can a driver save by choosing the station? Gap between the
--     cheapest 10% and the dearest 10% in the same province and week,
--     averaged over the year so that one promotion does not decide it.
WITH spread AS (
    SELECT province, region, price_date,
           PERCENTILE_CONT(0.9) WITHIN GROUP (ORDER BY price)
         - PERCENTILE_CONT(0.1) WITHIN GROUP (ORDER BY price) AS gap
    FROM prices
    WHERE is_self AND fuel = 'Petrol' AND road_type = 'Road' AND NOT is_duty_free
    GROUP BY province, region, price_date
    HAVING COUNT(*) >= 30
)
SELECT COALESCE(province, 'All provinces') AS province,
       CASE WHEN GROUPING(province) = 0 THEN MAX(region) END AS region,
       ROUND((100 * AVG(gap))::NUMERIC, 1) AS gap_cents,
       ROUND((50 * AVG(gap))::NUMERIC, 2)  AS saving_eur_per_tank
FROM spread
GROUP BY GROUPING SETS ((province), ())
ORDER BY saving_eur_per_tank DESC;
