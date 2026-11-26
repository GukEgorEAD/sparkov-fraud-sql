-- 04_integrity_checks.sql
-- Десять проверок того, что при нормализации ничего не потерялось и не размножилось.
-- Результат собирается в таблицу integrity_checks. Если хоть одна проверка не прошла,
-- скрипт падает с ошибкой, и следующие шаги не запускаются.

DROP TABLE IF EXISTS integrity_checks;
CREATE TABLE integrity_checks (
    check_no INT,
    check_name TEXT,
    expected NUMERIC,
    actual   NUMERIC,
    ok       BOOLEAN
);

-- База для сравнения: исходные строки без повторов trans_num.
CREATE TEMP VIEW src AS
SELECT DISTINCT ON (trans_num) *
FROM raw_transactions
WHERE trans_num IS NOT NULL
ORDER BY trans_num, source DESC, row_idx;

INSERT INTO integrity_checks (check_no, check_name, expected, actual)
-- 1. Число операций совпадает с исходными данными без повторов.
SELECT 1, 'число операций', (SELECT COUNT(*) FROM src), (SELECT COUNT(*) FROM transactions)
UNION ALL
-- 2. Сумма операций совпадает до цента. Сравниваю в центах как целые числа, чтобы не спорить с округлением.
SELECT 2, 'сумма операций в центах',
       (SELECT SUM(amt * 100)::BIGINT FROM src),
       (SELECT SUM(amt * 100)::BIGINT FROM transactions)
UNION ALL
-- 3. Число мошеннических операций совпадает.
SELECT 3, 'число мошеннических операций', (SELECT SUM(is_fraud) FROM src), (SELECT SUM(is_fraud) FROM transactions)
UNION ALL
-- 4. JOIN с клиентами не теряет и не размножает строки.
SELECT 4, 'строк после JOIN с customers',
       (SELECT COUNT(*) FROM transactions),
       (SELECT COUNT(*) FROM transactions t JOIN customers c ON c.cc_num = t.cc_num)
UNION ALL
-- 5. JOIN с мерчантами не теряет и не размножает строки.
SELECT 5, 'строк после JOIN с merchants',
       (SELECT COUNT(*) FROM transactions),
       (SELECT COUNT(*) FROM transactions t JOIN merchants m ON m.merchant_id = t.merchant_id)
UNION ALL
-- 6. Число клиентов равно числу разных карт в исходных данных.
SELECT 6, 'число клиентов', (SELECT COUNT(DISTINCT cc_num) FROM src), (SELECT COUNT(*) FROM customers)
UNION ALL
-- 7. Число мерчантов равно числу разных названий в исходных данных.
SELECT 7, 'число мерчантов', (SELECT COUNT(DISTINCT merchant) FROM src), (SELECT COUNT(*) FROM merchants)
UNION ALL
-- 8. В ключевых полях нет пропусков.
SELECT 8, 'пропуски в ключевых полях', 0,
       (SELECT COUNT(*) FROM transactions
        WHERE cc_num IS NULL OR merchant_id IS NULL OR trans_ts IS NULL OR amt IS NULL OR is_fraud IS NULL)
UNION ALL
-- 9. Разбиение временное: последняя операция train раньше первой операции test (1 = да).
SELECT 9, 'train целиком раньше test', 1,
       (SELECT CASE WHEN MAX(trans_ts) FILTER (WHERE split = 'train')
                         < MIN(trans_ts) FILTER (WHERE split = 'test') THEN 1 ELSE 0 END
        FROM transactions)
UNION ALL
-- 10. Нет операций с нулевой или отрицательной суммой.
SELECT 10, 'операций с суммой <= 0', 0, (SELECT COUNT(*) FROM transactions WHERE amt <= 0);

UPDATE integrity_checks SET ok = (expected = actual);

SELECT check_no, check_name, expected, actual, ok
FROM integrity_checks
ORDER BY check_no;

DO $$
DECLARE failed INT;
BEGIN
    SELECT COUNT(*) INTO failed FROM integrity_checks WHERE NOT ok;
    IF failed > 0 THEN
        RAISE EXCEPTION 'Не прошли проверки: %. Смотри таблицу integrity_checks.', failed;
    END IF;
END $$;
