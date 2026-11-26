-- 01_load_raw.sql
-- Загрузка исходных файлов Kaggle (fraudTrain.csv и fraudTest.csv) в одну сырую таблицу.
-- Запуск из корня проекта:
--   psql -d fraud -f sql/01_load_raw.sql
-- Команда \copy работает только в psql (или в PSQL Workspace в pgAdmin), а не в Query Tool.

DROP TABLE IF EXISTS raw_transactions CASCADE;

-- Столбцы идут в том же порядке, что и в CSV.
-- Первый столбец в файле без названия: это номер строки, который pandas записал при сохранении.
CREATE TABLE raw_transactions (
    row_idx               INT,
    trans_date_trans_time TIMESTAMP,
    cc_num                BIGINT,
    merchant              TEXT,
    category              TEXT,
    amt                   NUMERIC(12, 2),
    first                 TEXT,
    last                  TEXT,
    gender                TEXT,
    street                TEXT,
    city                  TEXT,
    state                 TEXT,
    zip                   INT,
    lat                   NUMERIC,
    long                  NUMERIC,
    city_pop              INT,
    job                   TEXT,
    dob                   DATE,
    trans_num             TEXT,
    unix_time             BIGINT,
    merch_lat             NUMERIC,
    merch_long            NUMERIC,
    is_fraud              SMALLINT,
    source                TEXT       -- из какого файла строка: train или test
);

\copy raw_transactions (row_idx, trans_date_trans_time, cc_num, merchant, category, amt, first, last, gender, street, city, state, zip, lat, long, city_pop, job, dob, trans_num, unix_time, merch_lat, merch_long, is_fraud) FROM 'data/fraudTrain.csv' WITH (FORMAT csv, HEADER true)
UPDATE raw_transactions SET source = 'train' WHERE source IS NULL;

\copy raw_transactions (row_idx, trans_date_trans_time, cc_num, merchant, category, amt, first, last, gender, street, city, state, zip, lat, long, city_pop, job, dob, trans_num, unix_time, merch_lat, merch_long, is_fraud) FROM 'data/fraudTest.csv' WITH (FORMAT csv, HEADER true)
UPDATE raw_transactions SET source = 'test' WHERE source IS NULL;

-- Проверка загрузки: сколько строк пришло из каждого файла.
-- Для оригинальных данных Kaggle должно быть 1 296 675 (train) и 555 719 (test).
SELECT source, COUNT(*) AS rows_loaded
FROM raw_transactions
GROUP BY source
ORDER BY source DESC;
