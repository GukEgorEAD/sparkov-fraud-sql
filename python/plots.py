"""Графики для README по выгрузкам из папки output/.

Запуск из корня проекта:
    python python/plots.py
"""
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import pandas as pd

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "output"
FIG = ROOT / "figures"
FIG.mkdir(exist_ok=True)

BLUE, ORANGE, AQUA = "#2a78d6", "#eb6834", "#1baf7a"
INK, MUTED, SURFACE = "#0b0b0b", "#52514e", "#fcfcfb"
plt.rcParams.update({
    "figure.facecolor": SURFACE, "axes.facecolor": SURFACE, "axes.edgecolor": "#d8d7d2",
    "axes.labelcolor": MUTED, "xtick.color": MUTED, "ytick.color": MUTED, "text.color": INK,
    "axes.grid": True, "grid.color": "#ecebe7", "grid.linewidth": 0.8, "axes.axisbelow": True,
    "axes.spines.top": False, "axes.spines.right": False, "font.size": 10, "savefig.dpi": 150,
})
base = pd.read_csv(OUT / "overview.csv").set_index("split").loc["train", "fraud_pct"]


def finish(fig, ax, title, subtitle, name):
    ax.set_title(title, loc="left", fontsize=12, fontweight="bold", pad=22)
    ax.text(0, 1.02, subtitle, transform=ax.transAxes, fontsize=9, color=MUTED)
    fig.tight_layout()
    fig.savefig(FIG / name, bbox_inches="tight")
    plt.close(fig)


# 1. Доля фрода по часу суток
h = pd.read_csv(OUT / "by_hour.csv")
fig, ax = plt.subplots(figsize=(9, 4))
colors = [ORANGE if (x >= 22 or x < 4) else BLUE for x in h["hour"]]
ax.bar(h["hour"], h["fraud_pct"], color=colors, width=0.8)
ax.axhline(base, color=MUTED, lw=1, ls="--")
ax.text(15, base, f"среднее {base:.2f}%", va="bottom", ha="center", fontsize=8, color=MUTED)
ax.set_xticks(range(0, 24, 2))
ax.set_xlabel("час операции")
ax.set_ylabel("доля мошеннических операций, %")
finish(fig, ax, "Доля фрода по часу суток", "train; оранжевым ночные часы с 22:00 до 04:00", "fraud_by_hour.png")

# 2. Доля фрода по категориям
c = pd.read_csv(OUT / "by_category.csv").sort_values("fraud_pct")
fig, ax = plt.subplots(figsize=(8, 5))
ax.barh(c["category"], c["fraud_pct"], color=BLUE, height=0.7)
ax.axvline(base, color=MUTED, lw=1, ls="--")
for y, (v, s) in enumerate(zip(c["fraud_pct"], c["share_of_all_fraud_pct"])):
    ax.text(v, y, f"  {v:.2f}%  ({s:.0f}% всего фрода)", va="center", fontsize=8, color=MUTED)
ax.set_xlabel("доля мошеннических операций, %")
ax.grid(axis="y", visible=False)
ax.set_xlim(0, c["fraud_pct"].max() * 1.45)
finish(fig, ax, "Доля фрода по категориям мерчантов", "train; пунктир: средняя доля", "fraud_by_category.png")

# 3. Доля фрода по сумме операции
a = pd.read_csv(OUT / "by_amount.csv")
labels = [s.split(": ")[1] for s in a["amount_bucket"]]
fig, ax = plt.subplots(figsize=(7, 4))
ax.bar(labels, a["fraud_pct"], color=BLUE, width=0.6)
for x, (v, n) in enumerate(zip(a["fraud_pct"], a["n"])):
    ax.text(x, v, f"{v:.1f}%\n{n:,} операций".replace(",", " "), ha="center", va="bottom", fontsize=8, color=MUTED)
ax.set_xlabel("сумма операции, $")
ax.set_ylabel("доля мошеннических операций, %")
ax.set_ylim(0, a["fraud_pct"].max() * 1.25)
ax.grid(axis="x", visible=False)
finish(fig, ax, "Доля фрода по сумме операции", "train", "fraud_by_amount.png")

# 4. Подбор порогов: precision и recall на train
grid = pd.read_csv(OUT / "rule_grid.csv")
params = pd.read_csv(OUT / "rule_params.csv").set_index("rule")["threshold"]
names = {"R1 night_amount": "R1: ночью и сумма от порога, $",
         "R2 amt_spike": "R2: сумма / средняя сумма карты",
         "R3 spend_24h": "R3: траты карты за 24 часа, $"}
fig, axes = plt.subplots(1, 3, figsize=(13, 3.8), sharey=True)
for ax, (rule, label) in zip(axes, names.items()):
    g = grid[grid["rule"] == rule].sort_values("threshold")
    ax.plot(g["threshold"], g["precision"], color=BLUE, lw=2, label="precision")
    ax.plot(g["threshold"], g["recall"], color=ORANGE, lw=2, label="recall")
    ax.plot(g["threshold"], g["f1"], color=AQUA, lw=2, ls=":", label="F1")
    ax.axvline(params[rule], color=MUTED, lw=1, ls="--")
    ax.set_xlabel(label)
    ax.set_title(f"выбран порог {params[rule]:g}", fontsize=9, color=MUTED, loc="left")
axes[0].set_ylabel("значение метрики")
axes[0].legend(frameon=False, fontsize=8)
fig.suptitle("Подбор порогов правил на train", x=0.01, ha="left", fontsize=12, fontweight="bold")
fig.tight_layout()
fig.savefig(FIG / "rule_thresholds.png", bbox_inches="tight")
plt.close(fig)

# 5. Качество правил на test
r = pd.read_csv(OUT / "rule_results.csv")
r = r[r["split"] == "test"].set_index("rule").loc[["R1 night_amount", "R2 amt_spike", "R3 spend_24h", "R1 OR R2 OR R3"]]
fig, ax = plt.subplots(figsize=(8, 4))
x = range(len(r))
ax.bar([i - 0.2 for i in x], r["precision"], width=0.38, color=BLUE, label="precision")
ax.bar([i + 0.2 for i in x], r["recall"], width=0.38, color=ORANGE, label="recall")
for i, (p, rc) in enumerate(zip(r["precision"], r["recall"])):
    ax.text(i - 0.2, p, f"{p:.2f}", ha="center", va="bottom", fontsize=8, color=MUTED)
    ax.text(i + 0.2, rc, f"{rc:.2f}", ha="center", va="bottom", fontsize=8, color=MUTED)
ax.set_xticks(list(x))
ax.set_xticklabels(["R1", "R2", "R3", "R1 или R2 или R3"])
ax.set_ylim(0, 1.12)
ax.grid(axis="x", visible=False)
ax.legend(frameon=False, ncol=2, loc="upper left", fontsize=8)
finish(fig, ax, "Качество правил на test", "пороги подобраны на train и не менялись", "rules_test.png")

print("Графики сохранены в", FIG)
