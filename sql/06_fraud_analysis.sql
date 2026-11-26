-- 06_fraud_analysis.sql
-- Чем мошеннические операции отличаются от обычных.
-- Анализ делаю только на train: test оставлен нетронутым для честной проверки правил в 07_rules.sql.
-- lift = во сколько раз доля фрода в группе выше средней по train.

-- 1. Общая картина по обоим разбиениям.
DROP TABLE IF EXISTS a_overview;
CREATE TABLE a_overview AS
SELECT split,
       COUNT(*)                                    AS n,
       SUM(is_fraud)                               AS fraud,
       ROUND(100.0 * SUM(is_fraud) / COUNT(*), 3)  AS fraud_pct,
       SUM(amt) FILTER (WHERE is_fraud = 1)        AS fraud_amount,
       ROUND(100.0 * SUM(amt) FILTER (WHERE is_fraud = 1) / SUM(amt), 2) AS fraud_amount_pct
FROM features
GROUP BY split
ORDER BY split DESC;

-- Средняя доля фрода по train нужна во всех следующих запросах для расчёта lift.
DROP TABLE IF EXISTS train_base_rate;
CREATE TEMP TABLE train_base_rate AS
SELECT AVG(is_fraud::NUMERIC) AS rate FROM features WHERE split = 'train';

-- 2. По категориям мерчантов.
DROP TABLE IF EXISTS a_by_category;
CREATE TABLE a_by_category AS
SELECT category,
       COUNT(*)                                                 AS n,
       SUM(is_fraud)                                            AS fraud,
       ROUND(100.0 * SUM(is_fraud) / COUNT(*), 3)               AS fraud_pct,
       ROUND(100.0 * SUM(is_fraud) / SUM(SUM(is_fraud)) OVER (), 1) AS share_of_all_fraud_pct,
       ROUND(AVG(is_fraud::NUMERIC) / (SELECT rate FROM train_base_rate), 2) AS lift
FROM features
WHERE split = 'train'
GROUP BY category
ORDER BY fraud_pct DESC;

-- 3. По часу суток.
DROP TABLE IF EXISTS a_by_hour;
CREATE TABLE a_by_hour AS
SELECT hour,
       COUNT(*)                                    AS n,
       SUM(is_fraud)                               AS fraud,
       ROUND(100.0 * SUM(is_fraud) / COUNT(*), 3)  AS fraud_pct,
       ROUND(AVG(is_fraud::NUMERIC) / (SELECT rate FROM train_base_rate), 2) AS lift
FROM features
WHERE split = 'train'
GROUP BY hour
ORDER BY hour;

-- 4. По сумме операции. Корзины задаю через CASE.
DROP TABLE IF EXISTS a_by_amount;
CREATE TABLE a_by_amount AS
SELECT CASE
           WHEN amt < 50   THEN '1: до 50'
           WHEN amt < 200  THEN '2: 50-200'
           WHEN amt < 500  THEN '3: 200-500'
           WHEN amt < 1000 THEN '4: 500-1000'
           ELSE                 '5: от 1000'
       END                                         AS amount_bucket,
       COUNT(*)                                    AS n,
       SUM(is_fraud)                               AS fraud,
       ROUND(100.0 * SUM(is_fraud) / COUNT(*), 3)  AS fraud_pct,
       ROUND(AVG(is_fraud::NUMERIC) / (SELECT rate FROM train_base_rate), 2) AS lift
FROM features
WHERE split = 'train'
GROUP BY amount_bucket
ORDER BY amount_bucket;

-- 5. Портрет мошеннической и обычной операции: медианы признаков.
DROP TABLE IF EXISTS a_fraud_vs_legit;
CREATE TABLE a_fraud_vs_legit AS
SELECT is_fraud,
       COUNT(*) AS n,
       ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY amt)::NUMERIC, 2)                 AS median_amt,
       ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY amt_to_card_avg)::NUMERIC, 2)     AS median_amt_to_card_avg,
       ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY minutes_since_prev)::NUMERIC, 1)  AS median_minutes_since_prev,
       ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY txn_prev_24h)::NUMERIC, 1)        AS median_txn_prev_24h,
       ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY amt_prev_24h)::NUMERIC, 2)        AS median_amt_prev_24h,
       ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY distance_km)::NUMERIC, 1)         AS median_distance_km,
       ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY age)::NUMERIC, 0)                 AS median_age,
       ROUND(100.0 * AVG(is_night::INT), 1)                                                AS night_pct
FROM features
WHERE split = 'train'
GROUP BY is_fraud
ORDER BY is_fraud;

-- 6. По возрасту клиента.
DROP TABLE IF EXISTS a_by_age;
CREATE TABLE a_by_age AS
SELECT CASE
           WHEN age < 25 THEN '1: до 25'
           WHEN age < 40 THEN '2: 25-39'
           WHEN age < 60 THEN '3: 40-59'
           ELSE               '4: 60+'
       END                                         AS age_group,
       COUNT(*)                                    AS n,
       SUM(is_fraud)                               AS fraud,
       ROUND(100.0 * SUM(is_fraud) / COUNT(*), 3)  AS fraud_pct,
       ROUND(AVG(is_fraud::NUMERIC) / (SELECT rate FROM train_base_rate), 2) AS lift
FROM features
WHERE split = 'train'
GROUP BY age_group
ORDER BY age_group;

-- 7. По активности карты за последние 24 часа (частота операций).
DROP TABLE IF EXISTS a_by_velocity;
CREATE TABLE a_by_velocity AS
SELECT CASE
           WHEN txn_prev_24h = 0  THEN '1: 0'
           WHEN txn_prev_24h <= 2 THEN '2: 1-2'
           WHEN txn_prev_24h <= 5 THEN '3: 3-5'
           ELSE                        '4: 6+'
       END                                         AS txn_prev_24h_bucket,
       COUNT(*)                                    AS n,
       SUM(is_fraud)                               AS fraud,
       ROUND(100.0 * SUM(is_fraud) / COUNT(*), 3)  AS fraud_pct,
       ROUND(AVG(is_fraud::NUMERIC) / (SELECT rate FROM train_base_rate), 2) AS lift
FROM features
WHERE split = 'train'
GROUP BY txn_prev_24h_bucket
ORDER BY txn_prev_24h_bucket;

SELECT * FROM a_overview;
SELECT * FROM a_by_category;
SELECT * FROM a_by_hour;
SELECT * FROM a_by_amount;
SELECT * FROM a_fraud_vs_legit;
SELECT * FROM a_by_age;
SELECT * FROM a_by_velocity;

\copy a_overview       TO 'output/overview.csv'       WITH (FORMAT csv, HEADER true)
\copy a_by_category    TO 'output/by_category.csv'    WITH (FORMAT csv, HEADER true)
\copy a_by_hour        TO 'output/by_hour.csv'        WITH (FORMAT csv, HEADER true)
\copy a_by_amount      TO 'output/by_amount.csv'      WITH (FORMAT csv, HEADER true)
\copy a_fraud_vs_legit TO 'output/fraud_vs_legit.csv' WITH (FORMAT csv, HEADER true)
\copy a_by_age         TO 'output/by_age.csv'         WITH (FORMAT csv, HEADER true)
\copy a_by_velocity    TO 'output/by_velocity.csv'    WITH (FORMAT csv, HEADER true)
