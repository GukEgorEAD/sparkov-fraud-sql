#!/usr/bin/env bash
# Запуск всего проекта (Linux / macOS). Перед запуском положите fraudTrain.csv и fraudTest.csv в папку data.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p output
createdb fraud 2>/dev/null || true
for f in 01_load_raw 02_profiling 03_model 04_integrity_checks 05_features 06_fraud_analysis 07_rules; do
    echo "===== $f"
    psql -d fraud -v ON_ERROR_STOP=1 -q -f "sql/$f.sql"
done
python3 python/validate_with_pandas.py
python3 python/plots.py
python3 python/summary.py
