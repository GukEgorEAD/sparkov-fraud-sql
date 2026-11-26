-- 07_rules.sql
-- Три простых правила, которые мог бы поставить антифрод банка, и их честная проверка.
--   R1 night_amount  ночная операция (с 22:00 до 04:00) на сумму не меньше порога
--   R2 amt_spike     сумма во столько-то раз больше средней прошлой суммы карты (только для карт с историей от 10 операций)
--   R3 spend_24h     сумма операций карты за последние 24 часа вместе с текущей не меньше порога
--
-- Как я избегаю подгонки:
--   1) порог каждого правила подбираю перебором только на train, критерий: максимальный F1;
--   2) выбранные пороги фиксирую в таблице rule_params;
--   3) качество считаю на test, который ни в анализе, ни в подборе не участвовал.
--
-- Метрики:
--   precision  какая доля сработавших операций действительно мошенническая
--   recall     какую долю всех мошеннических операций правило поймало
--   F1         среднее гармоническое precision и recall
--   legit_flagged_pct  какая доля честных операций заблокирована по ошибке
--   fraud_amount_caught_pct  какую долю денег, украденных мошенниками, правило остановило бы

-- 1. Перебор порогов на train.
DROP TABLE IF EXISTS rule_grid;
CREATE TABLE rule_grid AS
WITH train AS (
    SELECT * FROM features WHERE split = 'train'
),
total AS (
    SELECT SUM(is_fraud) AS fraud_total FROM train
),
counts AS (
    SELECT 'R1 night_amount' AS rule, g::NUMERIC AS threshold,
           COUNT(*) FILTER (WHERE t.amt >= g AND t.is_fraud = 1) AS tp,
           COUNT(*) FILTER (WHERE t.amt >= g AND t.is_fraud = 0) AS fp
    FROM generate_series(50, 1500, 25) g
    CROSS JOIN (SELECT amt, is_fraud FROM train WHERE is_night) t
    GROUP BY g

    UNION ALL

    SELECT 'R2 amt_spike', g,
           COUNT(*) FILTER (WHERE t.amt_to_card_avg >= g AND t.is_fraud = 1),
           COUNT(*) FILTER (WHERE t.amt_to_card_avg >= g AND t.is_fraud = 0)
    FROM generate_series(1.5, 20, 0.5) g
    CROSS JOIN (SELECT amt_to_card_avg, is_fraud FROM train WHERE card_txn_before >= 10) t
    GROUP BY g

    UNION ALL

    SELECT 'R3 spend_24h', g,
           COUNT(*) FILTER (WHERE t.spend AND t.is_fraud = 1),
           COUNT(*) FILTER (WHERE t.spend AND t.is_fraud = 0)
    FROM generate_series(250, 5000, 125) g
    CROSS JOIN LATERAL (
        SELECT amt_prev_24h + amt >= g AS spend, is_fraud FROM train
    ) t
    GROUP BY g
)
SELECT c.rule,
       c.threshold,
       c.tp,
       c.fp,
       ROUND(c.tp::NUMERIC / NULLIF(c.tp + c.fp, 0), 4)            AS precision,
       ROUND(c.tp::NUMERIC / total.fraud_total, 4)                AS recall,
       ROUND(2.0 * c.tp / NULLIF(2 * c.tp + c.fp + (total.fraud_total - c.tp), 0), 4) AS f1
FROM counts c
CROSS JOIN total;

-- 2. Лучший порог для каждого правила по F1 (при равенстве беру меньший порог).
DROP TABLE IF EXISTS rule_params;
CREATE TABLE rule_params AS
SELECT DISTINCT ON (rule) rule, threshold, precision AS train_precision, recall AS train_recall, f1 AS train_f1
FROM rule_grid
ORDER BY rule, f1 DESC NULLS LAST, threshold;

SELECT * FROM rule_params ORDER BY rule;

-- 3. Флаги правил с зафиксированными порогами для каждой операции.
DROP TABLE IF EXISTS rule_flags;
CREATE TABLE rule_flags AS
SELECT f.trans_num,
       f.split,
       f.is_fraud,
       f.amt,
       COALESCE(f.is_night AND f.amt >= p1.threshold, FALSE)                                AS r1,
       COALESCE(f.card_txn_before >= 10 AND f.amt_to_card_avg >= p2.threshold, FALSE)       AS r2,
       COALESCE(f.amt_prev_24h + f.amt >= p3.threshold, FALSE)                              AS r3
FROM features f
CROSS JOIN (SELECT threshold FROM rule_params WHERE rule = 'R1 night_amount') p1
CROSS JOIN (SELECT threshold FROM rule_params WHERE rule = 'R2 amt_spike')    p2
CROSS JOIN (SELECT threshold FROM rule_params WHERE rule = 'R3 spend_24h')    p3;

-- 4. Качество каждого правила и их объединения (сработало хотя бы одно) на train и test.
DROP TABLE IF EXISTS rule_results;
CREATE TABLE rule_results AS
WITH long AS (
    SELECT split, is_fraud, amt, 'R1 night_amount' AS rule, r1 AS flag FROM rule_flags
    UNION ALL SELECT split, is_fraud, amt, 'R2 amt_spike', r2 FROM rule_flags
    UNION ALL SELECT split, is_fraud, amt, 'R3 spend_24h', r3 FROM rule_flags
    UNION ALL SELECT split, is_fraud, amt, 'R1 OR R2 OR R3', (r1 OR r2 OR r3) FROM rule_flags
),
agg AS (
    SELECT split, rule,
           COUNT(*) FILTER (WHERE flag)                       AS flagged,
           COUNT(*) FILTER (WHERE flag AND is_fraud = 1)      AS tp,
           COUNT(*) FILTER (WHERE flag AND is_fraud = 0)      AS fp,
           COUNT(*) FILTER (WHERE NOT flag AND is_fraud = 1)  AS fn,
           COUNT(*) FILTER (WHERE is_fraud = 0)               AS legit_total,
           SUM(amt) FILTER (WHERE flag AND is_fraud = 1)      AS fraud_amount_caught,
           SUM(amt) FILTER (WHERE is_fraud = 1)               AS fraud_amount_total
    FROM long
    GROUP BY split, rule
)
SELECT split, rule, flagged, tp, fp, fn,
       ROUND(tp::NUMERIC / NULLIF(tp + fp, 0), 4)                 AS precision,
       ROUND(tp::NUMERIC / NULLIF(tp + fn, 0), 4)                 AS recall,
       ROUND(2.0 * tp / NULLIF(2 * tp + fp + fn, 0), 4)           AS f1,
       ROUND(100.0 * fp / NULLIF(legit_total, 0), 3)              AS legit_flagged_pct,
       ROUND(100.0 * COALESCE(fraud_amount_caught, 0) / NULLIF(fraud_amount_total, 0), 1) AS fraud_amount_caught_pct
FROM agg
ORDER BY split DESC, rule;

SELECT * FROM rule_results;

\copy rule_grid    TO 'output/rule_grid.csv'    WITH (FORMAT csv, HEADER true)
\copy rule_params  TO 'output/rule_params.csv'  WITH (FORMAT csv, HEADER true)
\copy rule_results TO 'output/rule_results.csv' WITH (FORMAT csv, HEADER true)
