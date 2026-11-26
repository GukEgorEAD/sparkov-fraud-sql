"""Печатает ключевые числа для README по выгрузкам из output/.

Запуск из корня проекта:
    python python/summary.py
"""
from pathlib import Path

import pandas as pd

def fmt(n):
    return f"{int(n):,}".replace(",", " ")


OUT = Path(__file__).resolve().parent.parent / "output"
ov = pd.read_csv(OUT / "overview.csv").set_index("split")
cat = pd.read_csv(OUT / "by_category.csv")
hour = pd.read_csv(OUT / "by_hour.csv")
amt = pd.read_csv(OUT / "by_amount.csv")
fl = pd.read_csv(OUT / "fraud_vs_legit.csv").set_index("is_fraud")
vel = pd.read_csv(OUT / "by_velocity.csv")
params = pd.read_csv(OUT / "rule_params.csv").set_index("rule")
res = pd.read_csv(OUT / "rule_results.csv").set_index(["split", "rule"])

tr, te = ov.loc["train"], ov.loc["test"]
total = int(tr["n"] + te["n"])
night = hour[(hour["hour"] >= 22) | (hour["hour"] < 4)]
day = hour[(hour["hour"] >= 4) & (hour["hour"] < 22)]
night_rate = night["fraud"].sum() / night["n"].sum() * 100
day_rate = day["fraud"].sum() / day["n"].sum() * 100
top3 = cat.head(3)

print(f"Операций всего: {fmt(total)}")
print(f"train: {fmt(tr['n'])} операций, фрод {tr['fraud_pct']}%; test: {fmt(te['n'])} операций, фрод {te['fraud_pct']}%")
print(f"Доля украденных денег в обороте train: {tr['fraud_amount_pct']}%")
print(f"Ночью (22:00-04:00) доля фрода {night_rate:.2f}%, днём {day_rate:.3f}%, в {night_rate / day_rate:.0f} раз выше" if day_rate else f"Ночью доля фрода {night_rate:.2f}%, днём 0")
print("Топ-3 категории по доле фрода:")
for _, r in top3.iterrows():
    print(f"  {r['category']}: {r['fraud_pct']}% (lift {r['lift']}), {r['share_of_all_fraud_pct']}% всего фрода")
print(f"Топ-3 категории вместе дают {top3['share_of_all_fraud_pct'].sum():.1f}% всего фрода")
print("Доля фрода по суммам:")
for _, r in amt.iterrows():
    print(f"  {r['amount_bucket']}: {r['fraud_pct']}% ({int(r['n'])} операций)")
print(f"Медианная сумма: фрод {fl.loc[1, 'median_amt']}, обычная {fl.loc[0, 'median_amt']}")
print(f"Медиана суммы к средней сумме карты: фрод {fl.loc[1, 'median_amt_to_card_avg']}, обычная {fl.loc[0, 'median_amt_to_card_avg']}")
print(f"Медиана трат за 24 часа до операции: фрод {fl.loc[1, 'median_amt_prev_24h']}, обычная {fl.loc[0, 'median_amt_prev_24h']}")
print(f"Медиана расстояния до мерчанта, км: фрод {fl.loc[1, 'median_distance_km']}, обычная {fl.loc[0, 'median_distance_km']}")
print(f"Доля ночных операций: фрод {fl.loc[1, 'night_pct']}%, обычные {fl.loc[0, 'night_pct']}%")
print("Доля фрода по числу операций карты за 24 часа:")
for _, r in vel.iterrows():
    print(f"  {r['txn_prev_24h_bucket']}: {r['fraud_pct']}%")
print("\nПороги, подобранные на train:")
for rule, r in params.iterrows():
    print(f"  {rule}: порог {r['threshold']:g} (train precision {r['train_precision']}, recall {r['train_recall']})")
print("\nКачество на test:")
for rule in ["R1 night_amount", "R2 amt_spike", "R3 spend_24h", "R1 OR R2 OR R3"]:
    r = res.loc[("test", rule)]
    print(f"  {rule}: precision {r['precision']}, recall {r['recall']}, F1 {r['f1']}, "
          f"честных заблокировано {r['legit_flagged_pct']}%, остановлено {r['fraud_amount_caught_pct']}% украденных денег")
