"""Независимая сверка результатов PostgreSQL с расчётом в pandas.

Скрипт ничего не берёт из базы: он заново читает исходные CSV, применяет те же правила
и сравнивает свои числа с выгрузками из папки output/.

Запуск из корня проекта:
    python python/validate_with_pandas.py
"""
from pathlib import Path
import sys

import numpy as np
import pandas as pd

ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / "data"
OUT = ROOT / "output"

failures = []
checks_done = []


def check(name, expected, actual, tol=0.0):
    ok = abs(float(expected) - float(actual)) <= tol
    checks_done.append(name)
    print(f"{'OK  ' if ok else 'FAIL'} {name}: postgres={expected} pandas={actual}")
    if not ok:
        failures.append(name)


# 1. Чтение и те же правила очистки, что в 03_model.sql
cols = ["trans_date_trans_time", "cc_num", "merchant", "category", "amt", "lat", "long",
        "dob", "trans_num", "merch_lat", "merch_long", "is_fraud"]
parts = []
for split, file in (("train", "fraudTrain.csv"), ("test", "fraudTest.csv")):
    df = pd.read_csv(DATA / file, usecols=cols, dtype={"cc_num": "int64", "trans_num": "string"})
    df["split"] = split
    parts.append(df)
df = pd.concat(parts, ignore_index=True)
df = df[df["trans_num"].notna()]
# в SQL при повторе trans_num оставляется строка из train (source DESC), затем первая по порядку
df = df.sort_values(["trans_num", "split"], ascending=[True, False], kind="stable")
df = df.drop_duplicates("trans_num", keep="first")
df["trans_ts"] = pd.to_datetime(df["trans_date_trans_time"])
df["dob"] = pd.to_datetime(df["dob"])

# 2. Обзор: число операций, фрод и сумма фрода по разбиению
print("\n== overview.csv")
ov = pd.read_csv(OUT / "overview.csv").set_index("split")
for split, g in df.groupby("split"):
    check(f"{split}: операций", ov.loc[split, "n"], len(g))
    check(f"{split}: мошеннических", ov.loc[split, "fraud"], int(g["is_fraud"].sum()))
    check(f"{split}: сумма фрода", ov.loc[split, "fraud_amount"],
          round(g.loc[g["is_fraud"] == 1, "amt"].sum(), 2), tol=0.005)

# 3. Доля фрода по категориям на train
print("\n== by_category.csv")
bc = pd.read_csv(OUT / "by_category.csv").set_index("category")
train = df[df["split"] == "train"]
pc = train.groupby("category")["is_fraud"].agg(["size", "sum"])
for cat, row in pc.iterrows():
    check(f"категория {cat}: операций", bc.loc[cat, "n"], row["size"])
    check(f"категория {cat}: фрод", bc.loc[cat, "fraud"], row["sum"])

# 4. Оконные признаки. Повторяю логику SQL:
#    порядок внутри карты по (trans_ts, trans_num); окно 24 часа включает границу и все операции
#    с тем же временем (так работает RANGE ... CURRENT ROW в PostgreSQL).
print("\n== feature_checksums.csv")
df = df.sort_values(["cc_num", "trans_ts", "trans_num"], kind="stable").reset_index(drop=True)
g = df.groupby("cc_num", sort=False)
df["minutes_since_prev"] = g["trans_ts"].diff().dt.total_seconds() / 60
df["card_avg_amt_before"] = g["amt"].transform(lambda s: s.shift().expanding().mean())

txn24 = np.empty(len(df), dtype="int64")
amt24 = np.empty(len(df), dtype="float64")
ts_sec = df["trans_ts"].values.astype("datetime64[s]").astype("int64")
for _, idx in g.indices.items():
    ts = ts_sec[idx]
    amt = df["amt"].values[idx]
    csum = np.concatenate([[0.0], np.cumsum(amt)])
    left = np.searchsorted(ts, ts - 24 * 3600, side="left")
    right = np.searchsorted(ts, ts, side="right")
    txn24[idx] = right - left - 1
    amt24[idx] = csum[right] - csum[left] - amt
df["txn_prev_24h"] = txn24
df["amt_prev_24h"] = amt24

lat1, lon1 = np.radians(df["lat"]), np.radians(df["long"])
lat2, lon2 = np.radians(df["merch_lat"]), np.radians(df["merch_long"])
a = np.sin((lat2 - lat1) / 2) ** 2 + np.cos(lat1) * np.cos(lat2) * np.sin((lon2 - lon1) / 2) ** 2
df["distance_km"] = 2 * 6371 * np.arcsin(np.sqrt(a))

fc = pd.read_csv(OUT / "feature_checksums.csv").set_index(["split", "is_fraud"])
for (split, fr), grp in df.groupby(["split", "is_fraud"]):
    row = fc.loc[(split, fr)]
    tag = f"{split}/is_fraud={fr}"
    check(f"{tag}: число строк", row["n"], len(grp))
    check(f"{tag}: сумма минут с прошлой операции", row["sum_minutes_since_prev"],
          round(grp["minutes_since_prev"].sum(), 4), tol=0.01)
    check(f"{tag}: сумма числа операций за 24 ч", row["sum_txn_prev_24h"], int(grp["txn_prev_24h"].sum()))
    check(f"{tag}: сумма трат за 24 ч", row["sum_amt_prev_24h"], round(grp["amt_prev_24h"].sum(), 2), tol=0.01)
    check(f"{tag}: сумма средних прошлых сумм", row["sum_card_avg_amt_before"],
          round(grp["card_avg_amt_before"].sum(), 4), tol=0.01)
    check(f"{tag}: сумма расстояний", row["sum_distance_km"], round(grp["distance_km"].sum(), 2), tol=0.5)

# 5. Правила: применяю пороги из rule_params.csv и сравниваю TP и FP с rule_results.csv
print("\n== rule_results.csv")
params = pd.read_csv(OUT / "rule_params.csv").set_index("rule")["threshold"]
df["hour"] = df["trans_ts"].dt.hour
df["is_night"] = (df["hour"] >= 22) | (df["hour"] < 4)
df["card_txn_before"] = df.groupby("cc_num").cumcount()
df["amt_to_card_avg"] = df["amt"] / df["card_avg_amt_before"].replace(0, np.nan)
flags = {
    "R1 night_amount": df["is_night"] & (df["amt"] >= params["R1 night_amount"]),
    "R2 amt_spike": (df["card_txn_before"] >= 10) & (df["amt_to_card_avg"] >= params["R2 amt_spike"]),
    "R3 spend_24h": (df["amt_prev_24h"] + df["amt"]) >= params["R3 spend_24h"],
}
flags["R1 OR R2 OR R3"] = flags["R1 night_amount"] | flags["R2 amt_spike"] | flags["R3 spend_24h"]
rr = pd.read_csv(OUT / "rule_results.csv").set_index(["split", "rule"])
for split in ("train", "test"):
    m = df["split"] == split
    for rule, f in flags.items():
        f = f.fillna(False) & m
        check(f"{split} {rule}: TP", rr.loc[(split, rule), "tp"], int((f & (df["is_fraud"] == 1)).sum()))
        check(f"{split} {rule}: FP", rr.loc[(split, rule), "fp"], int((f & (df["is_fraud"] == 0)).sum()))

print()
if failures:
    print(f"Расхождений: {len(failures)} из {len(checks_done)}")
    sys.exit(1)
print(f"Все проверки совпали: {len(checks_done)} из {len(checks_done)}.")
