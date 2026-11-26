-- 05_features.sql
-- Признаки поведения карты, посчитанные оконными функциями.
-- Главное правило: каждый признак использует только прошлое карты (то, что банк знает
-- в момент операции). Иначе признак «подглядывает в будущее» и правила выглядят лучше, чем есть.

DROP TABLE IF EXISTS features;

CREATE TABLE features AS
WITH base AS (
    SELECT t.trans_num,
           t.cc_num,
           t.split,
           t.trans_ts,
           t.amt,
           t.is_fraud,
           t.category,
           EXTRACT(HOUR FROM t.trans_ts)::INT                     AS hour,
           DATE_PART('year', AGE(t.trans_ts::DATE, c.dob))::INT   AS age,
           -- Расстояние от дома клиента до точки операции по формуле гаверсинуса, км.
           2 * 6371 * ASIN(SQRT(
               POWER(SIN(RADIANS(t.merch_lat - c.home_lat) / 2), 2)
               + COS(RADIANS(c.home_lat)) * COS(RADIANS(t.merch_lat))
               * POWER(SIN(RADIANS(t.merch_long - c.home_long) / 2), 2)
           ))                                                     AS distance_km,

           -- Минут с предыдущей операции этой карты. LAG берёт значение из предыдущей строки окна.
           EXTRACT(EPOCH FROM t.trans_ts - LAG(t.trans_ts) OVER w) / 60 AS minutes_since_prev,

           -- Сколько операций и на какую сумму было по карте за 24 часа до текущей.
           -- RANGE с интервалом берёт строки по времени, а не по количеству;
           -- минус 1 и минус amt убирают саму текущую операцию.
           COUNT(*)   OVER w24 - 1                                AS txn_prev_24h,
           SUM(t.amt) OVER w24 - t.amt                            AS amt_prev_24h,

           -- Средняя сумма и число всех прошлых операций карты, не включая текущую.
           AVG(t.amt) OVER (w ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS card_avg_amt_before,
           COUNT(*)   OVER (w ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS card_txn_before
    FROM transactions t
    JOIN customers c ON c.cc_num = t.cc_num
    WINDOW w   AS (PARTITION BY t.cc_num ORDER BY t.trans_ts, t.trans_num),
           w24 AS (PARTITION BY t.cc_num ORDER BY t.trans_ts
                   RANGE BETWEEN INTERVAL '24 hours' PRECEDING AND CURRENT ROW)
)
SELECT *,
       (hour >= 22 OR hour < 4)              AS is_night,
       amt / NULLIF(card_avg_amt_before, 0)  AS amt_to_card_avg
FROM base;

ALTER TABLE features ADD PRIMARY KEY (trans_num);
CREATE INDEX ix_features_split ON features (split);
ANALYZE features;

-- Проверка: в features ровно столько строк, сколько в transactions, и мошенничество не потерялось.
SELECT (SELECT COUNT(*) FROM transactions)  AS transactions_rows,
       (SELECT COUNT(*) FROM features)      AS features_rows,
       (SELECT SUM(is_fraud) FROM features) AS fraud_rows;

-- Чтобы признаки было удобно сверить с pandas, сохраняю контрольные суммы по разбиению и метке.
DROP TABLE IF EXISTS feature_checksums;
CREATE TABLE feature_checksums AS
SELECT split,
       is_fraud,
       COUNT(*)                          AS n,
       ROUND(SUM(minutes_since_prev), 4) AS sum_minutes_since_prev,
       SUM(txn_prev_24h)                 AS sum_txn_prev_24h,
       SUM(amt_prev_24h)                 AS sum_amt_prev_24h,
       ROUND(SUM(card_avg_amt_before), 4) AS sum_card_avg_amt_before,
       ROUND(SUM(distance_km)::NUMERIC, 2) AS sum_distance_km
FROM features
GROUP BY split, is_fraud
ORDER BY split DESC, is_fraud;

SELECT * FROM feature_checksums;
\copy feature_checksums TO 'output/feature_checksums.csv' WITH (FORMAT csv, HEADER true)
