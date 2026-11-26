-- 02_profiling.sql
-- Разведка качества данных перед моделированием. Каждый запрос отвечает на один вопрос,
-- а по ответам я принимаю решения в 03_model.sql.

-- 1. Сколько строк и сколько мошеннических операций в каждом файле?
SELECT source,
       COUNT(*)                                   AS rows,
       SUM(is_fraud)                              AS fraud_rows,
       ROUND(100.0 * SUM(is_fraud) / COUNT(*), 3) AS fraud_pct
FROM raw_transactions
GROUP BY source
ORDER BY source DESC;

-- 2. Какой период покрывает каждый файл и не пересекаются ли периоды?
--    Если train заканчивается раньше, чем начинается test, разбиение временное,
--    и правила можно честно подбирать на прошлом, а проверять на будущем.
SELECT source,
       MIN(trans_date_trans_time) AS first_ts,
       MAX(trans_date_trans_time) AS last_ts
FROM raw_transactions
GROUP BY source
ORDER BY first_ts;

-- 3. Есть ли повторы идентификатора транзакции и полные дубликаты строк?
SELECT COUNT(*)                  AS rows,
       COUNT(DISTINCT trans_num) AS distinct_trans_num,
       COUNT(*) - COUNT(DISTINCT trans_num) AS duplicate_trans_num
FROM raw_transactions;

SELECT COUNT(*) AS full_duplicate_rows
FROM (
    SELECT trans_num, trans_date_trans_time, cc_num, merchant, amt, is_fraud,
           COUNT(*) AS n
    FROM raw_transactions
    GROUP BY trans_num, trans_date_trans_time, cc_num, merchant, amt, is_fraud
    HAVING COUNT(*) > 1
) d;

-- 4. Есть ли пропуски в ключевых полях?
SELECT COUNT(*) FILTER (WHERE trans_num IS NULL)             AS null_trans_num,
       COUNT(*) FILTER (WHERE cc_num IS NULL)                AS null_cc_num,
       COUNT(*) FILTER (WHERE merchant IS NULL)              AS null_merchant,
       COUNT(*) FILTER (WHERE trans_date_trans_time IS NULL) AS null_ts,
       COUNT(*) FILTER (WHERE amt IS NULL)                   AS null_amt,
       COUNT(*) FILTER (WHERE is_fraud IS NULL)              AS null_is_fraud,
       COUNT(*) FILTER (WHERE amt <= 0)                      AS non_positive_amt
FROM raw_transactions;

-- 5. Сколько карт, мерчантов и категорий? Сколько карт встречается в обоих файлах?
SELECT COUNT(DISTINCT cc_num)   AS cards,
       COUNT(DISTINCT merchant) AS merchants,
       COUNT(DISTINCT category) AS categories
FROM raw_transactions;

SELECT COUNT(*) AS cards_in_both_files
FROM (
    SELECT cc_num
    FROM raw_transactions
    GROUP BY cc_num
    HAVING COUNT(DISTINCT source) = 2
) c;

-- 6. Один номер карты = один человек? Если у карты больше одного набора
--    персональных данных, справочник клиентов нельзя собрать простым DISTINCT.
SELECT COUNT(*) AS cards_with_several_profiles
FROM (
    SELECT cc_num
    FROM raw_transactions
    GROUP BY cc_num
    HAVING COUNT(DISTINCT (first, last, dob, street, city, state, zip, lat, long, city_pop, job, gender)) > 1
) c;

-- 7. У каждого мерчанта одна категория?
SELECT COUNT(*) AS merchants_with_several_categories
FROM (
    SELECT merchant
    FROM raw_transactions
    GROUP BY merchant
    HAVING COUNT(DISTINCT category) > 1
) m;

-- 8. Координаты мерчанта постоянные или меняются от операции к операции?
--    Если меняются, это свойство транзакции, а не мерчанта, и в справочник мерчантов их класть нельзя.
SELECT ROUND(AVG(n_coords), 1) AS avg_distinct_coords_per_merchant,
       MIN(n_coords)           AS min_coords,
       MAX(n_coords)           AS max_coords
FROM (
    SELECT merchant, COUNT(DISTINCT (merch_lat, merch_long)) AS n_coords
    FROM raw_transactions
    GROUP BY merchant
) m;

-- 9. Согласовано ли поле unix_time с датой транзакции?
--    Разница в секундах должна быть постоянной, если оба поля описывают один момент.
SELECT MIN(EXTRACT(EPOCH FROM trans_date_trans_time) - unix_time) AS min_shift_sec,
       MAX(EXTRACT(EPOCH FROM trans_date_trans_time) - unix_time) AS max_shift_sec
FROM raw_transactions;

-- 10. Распределение сумм: минимум, медиана, 99-й процентиль, максимум.
SELECT MIN(amt) AS min_amt,
       PERCENTILE_CONT(0.5)  WITHIN GROUP (ORDER BY amt) AS median_amt,
       PERCENTILE_CONT(0.99) WITHIN GROUP (ORDER BY amt) AS p99_amt,
       MAX(amt) AS max_amt
FROM raw_transactions;
