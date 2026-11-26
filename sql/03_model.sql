-- 03_model.sql
-- Раскладываю одну плоскую таблицу на три связанные:
--   customers     один держатель карты на строку (ключ cc_num)
--   merchants     один мерчант на строку (суррогатный ключ merchant_id)
--   transactions  одна операция на строку (ключ trans_num), ссылается на customers и merchants
-- Плюс журнал очистки cleaning_log: сколько строк было до и после каждого шага.

DROP TABLE IF EXISTS cleaning_log, transactions, merchants, customers CASCADE;

CREATE TABLE cleaning_log (
    step_no   INT,
    step      TEXT,
    rows_left BIGINT
);

INSERT INTO cleaning_log
SELECT 1, 'строк в исходных файлах', COUNT(*) FROM raw_transactions;

-- Шаг 1. Убираю повторы trans_num (если они есть), оставляю первую встреченную строку.
DROP TABLE IF EXISTS stg_transactions;
CREATE TEMP TABLE stg_transactions AS
SELECT DISTINCT ON (trans_num) *
FROM raw_transactions
WHERE trans_num IS NOT NULL
ORDER BY trans_num, source DESC, row_idx;

INSERT INTO cleaning_log
SELECT 2, 'после удаления повторов trans_num', COUNT(*) FROM stg_transactions;

-- Шаг 2. Справочник клиентов.
-- Если у карты окажется несколько наборов персональных данных (проверено в 02_profiling.sql, запрос 6),
-- беру самый частый набор: row_number() по убыванию числа операций.
CREATE TABLE customers AS
WITH profiles AS (
    SELECT cc_num, first, last, gender, street, city, state, zip, lat, long, city_pop, job, dob,
           COUNT(*) AS n_rows
    FROM stg_transactions
    GROUP BY cc_num, first, last, gender, street, city, state, zip, lat, long, city_pop, job, dob
),
ranked AS (
    SELECT *,
           ROW_NUMBER() OVER (PARTITION BY cc_num ORDER BY n_rows DESC, street) AS rn
    FROM profiles
)
SELECT cc_num, first, last, gender, street, city, state, zip,
       lat AS home_lat, long AS home_long, city_pop, job, dob
FROM ranked
WHERE rn = 1;

ALTER TABLE customers ADD PRIMARY KEY (cc_num);

-- Шаг 3. Справочник мерчантов. У части мерчантов встречается несколько категорий (02_profiling.sql, запрос 7),
-- поэтому в справочнике хранится основная (самая частая) категория, а фактическая категория
-- каждой операции остаётся в таблице transactions. Координаты мерчанта сюда тоже не кладу:
-- они меняются от операции к операции (02_profiling.sql, запрос 8).
CREATE TABLE merchants AS
WITH cat AS (
    SELECT merchant, category, COUNT(*) AS n_rows
    FROM stg_transactions
    GROUP BY merchant, category
),
ranked AS (
    SELECT *,
           ROW_NUMBER() OVER (PARTITION BY merchant ORDER BY n_rows DESC, category) AS rn
    FROM cat
)
SELECT ROW_NUMBER() OVER (ORDER BY merchant)::INT AS merchant_id,
       merchant AS merchant_name,
       category AS main_category
FROM ranked
WHERE rn = 1;

ALTER TABLE merchants ADD PRIMARY KEY (merchant_id);
ALTER TABLE merchants ADD UNIQUE (merchant_name);

-- Шаг 4. Таблица операций. Время беру из trans_date_trans_time:
-- поле unix_time сдвинуто относительно него (02_profiling.sql, запрос 9).
CREATE TABLE transactions AS
SELECT s.trans_num,
       s.cc_num,
       m.merchant_id,
       s.trans_date_trans_time AS trans_ts,
       s.category,
       s.amt,
       s.merch_lat,
       s.merch_long,
       s.is_fraud,
       s.source AS split
FROM stg_transactions s
JOIN merchants m ON m.merchant_name = s.merchant;

ALTER TABLE transactions ADD PRIMARY KEY (trans_num);
ALTER TABLE transactions ADD FOREIGN KEY (cc_num) REFERENCES customers (cc_num);
ALTER TABLE transactions ADD FOREIGN KEY (merchant_id) REFERENCES merchants (merchant_id);

-- Индекс под оконные функции: все признаки считаются по карте в порядке времени.
CREATE INDEX ix_transactions_card_time ON transactions (cc_num, trans_ts);

INSERT INTO cleaning_log
SELECT 3, 'в таблице transactions', COUNT(*) FROM transactions;

ANALYZE customers;
ANALYZE merchants;
ANALYZE transactions;

SELECT * FROM cleaning_log ORDER BY step_no;

SELECT 'customers' AS table_name, COUNT(*) AS rows FROM customers
UNION ALL SELECT 'merchants', COUNT(*) FROM merchants
UNION ALL SELECT 'transactions', COUNT(*) FROM transactions;
