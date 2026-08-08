#!/usr/bin/env python3
"""Reproduce the Irish Brexit checks from the supplied HEA extracts.

The script implements the synthetic difference-in-differences weighting
described in the supplied R Markdown files, leave-one-unit-out jackknife
inference, conventional TWFE event studies, donor-pool sensitivity checks,
and publication figures and tables used by the revised manuscript.
"""

from __future__ import annotations

import csv
import io
import json
import math
import os
from dataclasses import dataclass
from pathlib import Path

os.environ.setdefault("MPLCONFIGDIR", "/tmp/matplotlib-irish-revision")

import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
from openpyxl import load_workbook
from scipy.optimize import minimize
from scipy.stats import chi2, norm


ROOT = Path(__file__).resolve().parents[1]
UPLOAD = ROOT.parents[1] / "upload"
DATA = ROOT / "data"
OUT = ROOT / "analysis" / "results"
FIG = ROOT / "figures"
OUT.mkdir(parents=True, exist_ok=True)
FIG.mkdir(parents=True, exist_ok=True)

YEARS_LONG = ["2018/2019", "2019/2020", "2020/2021", "2021/2022", "2022/2023", "2023/2024", "2024/2025"]
YEARS_SHORT = ["2018/19", "2019/20", "2020/21", "2021/22", "2022/23", "2023/24", "2024/25"]
YEARS_FIELD = [str(y) for y in range(2018, 2025)]

TAUGHT_FILE = DATA / "taught_masters.csv" if (DATA / "taught_masters.csv").exists() else UPLOAD / "HEA_Students_Summary_Domicile Group_by_Academic_Year_2026-07-05 18_01_03.996032(1).csv"
RESEARCH_FILE = DATA / "research_masters.csv" if (DATA / "research_masters.csv").exists() else UPLOAD / "HEA_Students_Summary_Domicile Group_by_Academic_Year_2026-07-05 18_01_36.941688(1).csv"
UG_FILE = DATA / "undergraduate.csv" if (DATA / "undergraduate.csv").exists() else UPLOAD / "HEA_Students_Summary_Domicile Group_by_Academic_Year_2026-07-10 08_36_50.712124.csv"
HARD_FILE = DATA / "hard_sciences.xlsx" if (DATA / "hard_sciences.xlsx").exists() else UPLOAD / "Hard_sciences.xlsx"
SOCIAL_FILE = DATA / "social_sciences.xlsx" if (DATA / "social_sciences.xlsx").exists() else UPLOAD / "Social_sciences(1).xlsx"


def read_main_csv(path: Path) -> pd.DataFrame:
    df = pd.read_csv(path)
    df = df.rename(columns={df.columns[0]: "group", df.columns[1]: "country"})
    year_cols = list(df.columns[2:9])
    df[year_cols] = df[year_cols].apply(pd.to_numeric, errors="coerce").fillna(0.0)
    return df


def read_embedded_csv_xlsx(path: Path) -> pd.DataFrame:
    wb = load_workbook(path, read_only=True, data_only=True)
    ws = wb[wb.sheetnames[0]]
    lines = [str(row[0]) for row in ws.iter_rows(values_only=True) if row and row[0] is not None]
    rows = list(csv.reader(io.StringIO("\n".join(lines))))
    df = pd.DataFrame(rows[1:], columns=rows[0])
    df = df.rename(columns={df.columns[0]: "group", df.columns[1]: "country"})
    for col in df.columns[2:]:
        df[col] = pd.to_numeric(df[col], errors="coerce").fillna(0.0)
    return df


def panel_blocks(
    df: pd.DataFrame,
    years: list[str],
    drop_controls: set[str] | None = None,
    keep_zero_controls: bool = False,
    keep_zero_treated: bool = False,
) -> tuple[np.ndarray, np.ndarray, list[str], list[str]]:
    drop_controls = drop_controls or set()
    detail = df[~df["group"].astype(str).str.endswith("_TOTAL")].copy()
    detail = detail[detail["group"] != "TOTAL"]
    tr = detail[detail["group"] == "(Other) EU"].copy()
    co = detail[(detail["group"] == "Non-EU") & (~detail["country"].isin(drop_controls))].copy()
    if not keep_zero_treated:
        tr = tr[tr[years].sum(axis=1) > 0]
    if not keep_zero_controls:
        co = co[co[years].sum(axis=1) > 0]
    return (
        tr[years].to_numpy(float),
        co[years].to_numpy(float),
        tr["country"].astype(str).tolist(),
        co["country"].astype(str).tolist(),
    )


def simplex_projection(v: np.ndarray) -> np.ndarray:
    u = np.sort(v)[::-1]
    cssv = np.cumsum(u) - 1.0
    idx = np.nonzero(u - cssv / np.arange(1, len(u) + 1) > 0)[0]
    rho = idx[-1]
    theta = cssv[rho] / (rho + 1.0)
    return np.maximum(v - theta, 0.0)


def weight_solve(
    X: np.ndarray,
    y: np.ndarray,
    zeta: float,
    ridge: bool = True,
    iters: int = 2500,
    reg_override: float | None = None,
) -> np.ndarray:
    X = np.asarray(X, float)
    y = np.asarray(y, float)
    Xd = X - X.mean(axis=0, keepdims=True)
    yd = y - y.mean()
    reg = reg_override if reg_override is not None else (zeta * zeta * X.shape[0] if ridge else 1e-6)
    spectral = np.linalg.norm(Xd, 2)
    step = 1.0 / (2.0 * (spectral * spectral + reg))
    w = np.full(X.shape[1], 1.0 / X.shape[1])
    for _ in range(iters):
        grad = 2.0 * Xd.T @ (Xd @ w - yd) + 2.0 * reg * w
        new_w = simplex_projection(w - step * grad)
        if np.max(np.abs(new_w - w)) < 1e-12:
            w = new_w
            break
        w = new_w
    return w


@dataclass
class SDIDFit:
    att: float
    omega: np.ndarray
    lam: np.ndarray
    treated_path: np.ndarray
    synthetic_path: np.ndarray
    gap: np.ndarray
    curve: np.ndarray
    pre_rmspe: float


def sdid_fit(Ytr: np.ndarray, Yco: np.ndarray, T0: int = 3, robust: bool = False) -> SDIDFit:
    Ytr = np.asarray(Ytr, float)
    Yco = np.asarray(Yco, float)
    Tn = Ytr.shape[1]
    post = np.arange(T0, Tn)
    diffs = np.diff(Yco[:, :T0], axis=1).ravel()
    if robust:
        med = np.median(diffs)
        sigma = 1.4826 * np.median(np.abs(diffs - med))
    else:
        sigma = np.std(diffs, ddof=1) if diffs.size > 1 else 0.0
    zeta = (Ytr.shape[0] * len(post)) ** 0.25 * max(float(sigma), 1e-6)
    omega = weight_solve(Yco[:, :T0].T, Ytr[:, :T0].mean(axis=0), zeta, ridge=True)
    lam = weight_solve(
        Yco[:, :T0],
        Yco[:, post].mean(axis=1),
        zeta,
        ridge=False,
        reg_override=(1e-6 * max(float(sigma), 1e-6)) ** 2,
    )
    treated = Ytr.mean(axis=0)
    synthetic = omega @ Yco
    gap = treated - synthetic
    base = float(lam @ gap[:T0])
    curve = gap - base
    att = float(curve[post].mean())
    return SDIDFit(
        att=att,
        omega=omega,
        lam=lam,
        treated_path=treated,
        synthetic_path=synthetic,
        gap=gap,
        curve=curve,
        pre_rmspe=float(np.sqrt(np.mean(curve[:T0] ** 2))),
    )


@dataclass
class JackknifeResult:
    fit: SDIDFit
    se: float
    curve_se: np.ndarray
    curve_cov: np.ndarray
    leave_att: np.ndarray


def jackknife_sdid(Ytr: np.ndarray, Yco: np.ndarray, T0: int = 3, robust: bool = False) -> JackknifeResult:
    base = sdid_fit(Ytr, Yco, T0=T0, robust=robust)
    atts: list[float] = []
    curves: list[np.ndarray] = []
    for i in range(Ytr.shape[0]):
        if Ytr.shape[0] <= 2:
            break
        f = sdid_fit(np.delete(Ytr, i, axis=0), Yco, T0=T0, robust=robust)
        atts.append(f.att)
        curves.append(f.curve)
    for i in range(Yco.shape[0]):
        if Yco.shape[0] <= 3:
            break
        f = sdid_fit(Ytr, np.delete(Yco, i, axis=0), T0=T0, robust=robust)
        atts.append(f.att)
        curves.append(f.curve)
    a = np.asarray(atts)
    c = np.asarray(curves)
    n = len(a)
    se = math.sqrt((n - 1) / n * float(np.sum((a - a.mean()) ** 2)))
    centered = c - c.mean(axis=0, keepdims=True)
    cov = (n - 1) / n * centered.T @ centered
    return JackknifeResult(base, se, np.sqrt(np.diag(cov)), cov, a)


def within_transform(matrix: np.ndarray, unit_ids: np.ndarray, time_ids: np.ndarray) -> np.ndarray:
    out = matrix.astype(float).copy()
    grand = out.mean(axis=0, keepdims=True)
    unit_means = np.vstack([out[unit_ids == g].mean(axis=0) for g in np.unique(unit_ids)])
    time_means = np.vstack([out[time_ids == t].mean(axis=0) for t in np.unique(time_ids)])
    unit_lookup = {g: unit_means[k] for k, g in enumerate(np.unique(unit_ids))}
    time_lookup = {t: time_means[k] for k, t in enumerate(np.unique(time_ids))}
    for r in range(out.shape[0]):
        out[r] = out[r] - unit_lookup[unit_ids[r]] - time_lookup[time_ids[r]] + grand
    return out


def twfe_event(Ytr: np.ndarray, Yco: np.ndarray, ref: int = 2) -> dict:
    Y = np.vstack([Yco, Ytr])
    nco, ntr, T = Yco.shape[0], Ytr.shape[0], Y.shape[1]
    unit_ids = np.repeat(np.arange(nco + ntr), T)
    time_ids = np.tile(np.arange(T), nco + ntr)
    treated = np.repeat(np.r_[np.zeros(nco), np.ones(ntr)], T)
    y = Y.reshape(-1, 1)
    event_times = [t for t in range(T) if t != ref]
    X = np.column_stack([(treated * (time_ids == t)).astype(float) for t in event_times])
    yw = within_transform(y, unit_ids, time_ids)
    Xw = within_transform(X, unit_ids, time_ids)
    bread = np.linalg.pinv(Xw.T @ Xw)
    beta = bread @ Xw.T @ yw
    resid = (yw - Xw @ beta).ravel()
    meat = np.zeros((Xw.shape[1], Xw.shape[1]))
    for g in np.unique(unit_ids):
        idx = unit_ids == g
        score = Xw[idx].T @ resid[idx]
        meat += np.outer(score, score)
    G = len(np.unique(unit_ids))
    N, K = len(yw), Xw.shape[1]
    scale = (G / (G - 1)) * ((N - 1) / (N - K))
    cov = scale * bread @ meat @ bread
    se = np.sqrt(np.diag(cov))
    b = beta.ravel()
    lead_idx = [event_times.index(0), event_times.index(1)]
    bpre = b[lead_idx]
    vpre = cov[np.ix_(lead_idx, lead_idx)]
    wald = float(bpre @ np.linalg.pinv(vpre) @ bpre)
    return {
        "event_times": event_times,
        "beta": b,
        "se": se,
        "cov": cov,
        "joint_pretrend_chi2": wald,
        "joint_pretrend_p": float(chi2.sf(wald, len(lead_idx))),
    }


def pvalue(est: float, se: float) -> float:
    return float(2 * norm.sf(abs(est / se))) if se > 0 else float("nan")


def fit_spec(
    df: pd.DataFrame,
    years: list[str],
    drop: set[str],
    keep_zero: bool = False,
    keep_zero_treated: bool = False,
    T0: int = 3,
    do_jack: bool = True,
):
    tr, co, tr_names, co_names = panel_blocks(
        df,
        years,
        drop,
        keep_zero_controls=keep_zero,
        keep_zero_treated=keep_zero_treated,
    )
    result = jackknife_sdid(tr, co, T0=T0) if do_jack else sdid_fit(tr, co, T0=T0)
    return result, tr, co, tr_names, co_names


def latex_escape(value: str) -> str:
    return value.replace("&", "\\&").replace("%", "\\%").replace("_", "\\_")


def write_latex_table(df: pd.DataFrame, path: Path, column_format: str, formats: dict[str, str] | None = None):
    formats = formats or {}
    lines = ["\\begin{tabular}{" + column_format + "}", "\\toprule"]
    lines.append(" & ".join(latex_escape(str(c)) for c in df.columns) + " \\\\")
    lines.append("\\midrule")
    for _, row in df.iterrows():
        vals = []
        for c in df.columns:
            v = row[c]
            if pd.isna(v):
                s = ""
            elif c in formats:
                s = formats[c].format(v)
            else:
                s = str(v)
            vals.append(latex_escape(s))
        lines.append(" & ".join(vals) + " \\\\")
    lines.extend(["\\bottomrule", "\\end{tabular}"])
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def run():
    taught = read_main_csv(TAUGHT_FILE)
    research = read_main_csv(RESEARCH_FILE)
    ug = read_main_csv(UG_FILE)
    social = read_embedded_csv_xlsx(SOCIAL_FILE)
    hard = read_embedded_csv_xlsx(HARD_FILE)

    preferred_drop = {"India", "China"}

    specs = {}
    for label, df, years, drop, keep_zero, keep_zero_treated in [
        ("Taught full", taught, list(taught.columns[2:9]), set(), False, False),
        ("Taught preferred", taught, list(taught.columns[2:9]), preferred_drop, False, False),
        ("Research full", research, list(research.columns[2:9]), set(), False, False),
        ("Research preferred", research, list(research.columns[2:9]), preferred_drop, False, False),
        ("Social preferred", social, YEARS_FIELD, preferred_drop, False, True),
        ("Hard preferred", hard, YEARS_FIELD, preferred_drop, False, True),
        ("Undergraduate full", ug, list(ug.columns[2:9]), set(), True, True),
        ("Undergraduate preferred", ug, list(ug.columns[2:9]), preferred_drop, True, True),
    ]:
        jr, tr, co, trn, con = fit_spec(
            df,
            years,
            drop,
            keep_zero=keep_zero,
            keep_zero_treated=keep_zero_treated,
        )
        tw = twfe_event(tr, co)
        specs[label] = {"jr": jr, "tr": tr, "co": co, "tr_names": trn, "co_names": con, "twfe": tw}

    # In-time placebos use 2018/19 and 2019/20 as pre and 2020/21 as pseudo post.
    for label, obj in specs.items():
        pl = jackknife_sdid(obj["tr"][:, :3], obj["co"][:, :3], T0=2)
        obj["placebo"] = pl

    main_rows = []
    for label in ["Taught full", "Taught preferred", "Research full", "Research preferred"]:
        obj = specs[label]
        jr = obj["jr"]
        main_rows.append({
            "Specification": label,
            "ATT": jr.fit.att,
            "SE": jr.se,
            "z": jr.fit.att / jr.se,
            "p": pvalue(jr.fit.att, jr.se),
            "Treated": obj["tr"].shape[0],
            "Donors": obj["co"].shape[0],
            "Pre RMSPE": jr.fit.pre_rmspe,
        })
    main_df = pd.DataFrame(main_rows)
    main_df.to_csv(OUT / "main_sdid_results.csv", index=False)

    # Full event-study diagnostics for all primary models.
    event_rows = []
    for label, obj in specs.items():
        jr = obj["jr"]
        for t, yr in enumerate(YEARS_SHORT):
            event_rows.append({
                "Specification": label,
                "Year": yr,
                "Period": "Pre" if t < 3 else "Post",
                "Effect": jr.fit.curve[t],
                "SE": jr.curve_se[t],
                "p": pvalue(jr.fit.curve[t], jr.curve_se[t]),
            })
    event_df = pd.DataFrame(event_rows)
    event_df.to_csv(OUT / "all_event_studies.csv", index=False)

    pre_rows = []
    for label, obj in specs.items():
        jr = obj["jr"]
        pl = obj["placebo"]
        tw = obj["twfe"]
        pre_rows.append({
            "Specification": label,
            "Pre RMSPE": jr.fit.pre_rmspe,
            "Max abs pre gap": float(np.max(np.abs(jr.fit.curve[:3]))),
            "Fake onset ATT": pl.fit.att,
            "Placebo SE": pl.se,
            "Placebo p": pvalue(pl.fit.att, pl.se),
            "TWFE joint pretrend p": tw["joint_pretrend_p"],
        })
    pre_df = pd.DataFrame(pre_rows)
    pre_df.to_csv(OUT / "pretrend_summary.csv", index=False)

    # Alternative donor pools for taught master's.
    gulf = {"Bahrain", "Kuwait", "Oman", "Qatar", "Saudi Arabia", "United Arab Emirates"}
    south_asia = {"Afghanistan", "Bangladesh", "Bhutan", "India", "Maldives", "Nepal", "Pakistan", "Sri Lanka"}
    east_asia = {"China", "Hong Kong", "Japan", "Korea, Republic of", "Macao", "Mongolia", "Taiwan"}
    north_america = {"Canada", "United States"}
    flagged = {"India", "China", "Qatar", "Pakistan", "Saudi Arabia", "Macao", "Bahrain"}
    alt_defs = [
        ("Full Non-EU pool", set()),
        ("Excluding India and China", preferred_drop),
        ("Excluding previously flagged donors", flagged),
        ("Excluding South Asia", south_asia),
        ("Excluding East Asia", east_asia),
        ("Excluding Gulf states", gulf),
        ("Excluding North America", north_america),
    ]
    alt_rows = []
    taught_years = list(taught.columns[2:9])
    for label, drop in alt_defs:
        jr, tr, co, trn, con = fit_spec(taught, taught_years, drop, keep_zero=False)
        alt_rows.append({
            "Control group": label,
            "ATT": jr.fit.att,
            "SE": jr.se,
            "p": pvalue(jr.fit.att, jr.se),
            "Donors": co.shape[0],
            "Pre RMSPE": jr.fit.pre_rmspe,
        })
    alt_df = pd.DataFrame(alt_rows)
    alt_df.to_csv(OUT / "alternative_control_groups.csv", index=False)

    # Full-pool leave-one-large-donor check, plus preferred-pool top-weight influence.
    loo_rows = []
    for donor in ["India", "China", "United States", "Nigeria", "Canada"]:
        f, tr, co, trn, con = fit_spec(taught, taught_years, {donor}, keep_zero=False, do_jack=False)
        loo_rows.append({"Base": "Full", "Dropped donor": donor, "ATT": f.att, "Pre RMSPE": f.pre_rmspe})
    pref = specs["Taught preferred"]
    weights = pd.DataFrame({"country": pref["co_names"], "weight": pref["jr"].fit.omega}).sort_values("weight", ascending=False)
    weights.to_csv(OUT / "preferred_unit_weights.csv", index=False)
    top_weighted = weights.loc[weights["weight"] > 1e-8, "country"].head(10).tolist()
    for donor in top_weighted:
        f, tr, co, trn, con = fit_spec(taught, taught_years, preferred_drop | {donor}, keep_zero=False, do_jack=False)
        loo_rows.append({"Base": "Preferred", "Dropped donor": donor, "ATT": f.att, "Pre RMSPE": f.pre_rmspe})
    loo_df = pd.DataFrame(loo_rows)
    loo_df.to_csv(OUT / "leave_one_donor_out.csv", index=False)

    # Tables for the manuscript.
    event_pref = event_df[event_df["Specification"] == "Taught preferred"].copy()
    write_latex_table(
        event_pref[["Year", "Period", "Effect", "SE", "p"]],
        OUT / "taught_preferred_event_table.tex",
        "llrrr",
        {"Effect": "{:.2f}", "SE": "{:.2f}", "p": "{:.3f}"},
    )
    write_latex_table(
        pre_df[["Specification", "Pre RMSPE", "Fake onset ATT", "Placebo SE", "Placebo p", "TWFE joint pretrend p"]],
        OUT / "pretrend_summary_table.tex",
        "lrrrrr",
        {"Pre RMSPE": "{:.2f}", "Fake onset ATT": "{:.2f}", "Placebo SE": "{:.2f}", "Placebo p": "{:.3f}", "TWFE joint pretrend p": "{:.3f}"},
    )
    write_latex_table(
        alt_df,
        OUT / "alternative_control_groups_table.tex",
        "lrrrrr",
        {"ATT": "{:.2f}", "SE": "{:.2f}", "p": "{:.3f}", "Pre RMSPE": "{:.2f}"},
    )
    write_latex_table(
        loo_df,
        OUT / "leave_one_donor_out_table.tex",
        "llrr",
        {"ATT": "{:.2f}", "Pre RMSPE": "{:.2f}"},
    )

    # Main treated versus synthetic path and normalized event curve.
    pref_jr = specs["Taught preferred"]["jr"]
    x = np.arange(7)
    fig, axes = plt.subplots(1, 2, figsize=(10.5, 4.1))
    axes[0].plot(x, pref_jr.fit.treated_path, marker="o", lw=2.2, color="#1f77b4", label="EU treated average")
    axes[0].plot(x, pref_jr.fit.synthetic_path, marker="s", lw=2.0, color="#555555", label="Synthetic Non-EU")
    axes[0].axvline(2.5, color="#888888", ls="--", lw=1)
    axes[0].set_ylabel("Taught-master's enrolment per origin")
    axes[0].set_xticks(x, YEARS_SHORT, rotation=35, ha="right")
    axes[0].legend(frameon=False, fontsize=9)
    axes[0].set_title("Observed and synthetic paths")
    axes[1].errorbar(x, pref_jr.fit.curve, yerr=1.96 * pref_jr.curve_se, marker="o", lw=1.8, capsize=3, color="#1f77b4")
    axes[1].axhline(0, color="#666666", ls=":", lw=1)
    axes[1].axvline(2.5, color="#888888", ls="--", lw=1)
    axes[1].set_ylabel("Treated minus synthetic gap")
    axes[1].set_xticks(x, YEARS_SHORT, rotation=35, ha="right")
    axes[1].set_title("Normalized event path")
    fig.tight_layout()
    fig.savefig(FIG / "taught_pretrends.png", dpi=220, bbox_inches="tight")
    fig.savefig(FIG / "taught_pretrends.pdf", bbox_inches="tight")
    plt.close(fig)

    # All primary event paths in a compact appendix panel.
    plot_labels = ["Taught preferred", "Research full", "Social preferred", "Hard preferred", "Undergraduate preferred"]
    fig, axes = plt.subplots(2, 3, figsize=(11.2, 6.6), sharex=True)
    for ax, label in zip(axes.ravel(), plot_labels):
        jr = specs[label]["jr"]
        ax.errorbar(x, jr.fit.curve, yerr=1.96 * jr.curve_se, marker="o", lw=1.4, capsize=2.5)
        ax.axhline(0, color="#666666", ls=":", lw=0.9)
        ax.axvline(2.5, color="#999999", ls="--", lw=0.9)
        ax.set_title(label, fontsize=10)
        ax.set_xticks(x, ["18", "19", "20", "21", "22", "23", "24"])
    axes.ravel()[-1].axis("off")
    fig.supxlabel("Academic year beginning")
    fig.supylabel("Treated minus synthetic gap")
    fig.tight_layout()
    fig.savefig(FIG / "all_pretrend_event_paths.png", dpi=220, bbox_inches="tight")
    fig.savefig(FIG / "all_pretrend_event_paths.pdf", bbox_inches="tight")
    plt.close(fig)

    # Alternative-control forest plot.
    fig, ax = plt.subplots(figsize=(7.8, 4.5))
    pos = np.arange(len(alt_df))[::-1]
    ax.errorbar(alt_df["ATT"], pos, xerr=1.96 * alt_df["SE"], fmt="o", capsize=3, color="#1f77b4")
    ax.axvline(0, color="#666666", ls=":", lw=1)
    ax.axvline(specs["Taught preferred"]["jr"].fit.att, color="#999999", ls="--", lw=1)
    ax.set_yticks(pos, alt_df["Control group"])
    ax.set_xlabel("ATT per EU country and post-treatment year")
    fig.tight_layout()
    fig.savefig(FIG / "alternative_control_groups.png", dpi=220, bbox_inches="tight")
    fig.savefig(FIG / "alternative_control_groups.pdf", bbox_inches="tight")
    plt.close(fig)

    # Compact machine-readable summary.
    summary = {
        label: {
            "att": obj["jr"].fit.att,
            "se": obj["jr"].se,
            "p": pvalue(obj["jr"].fit.att, obj["jr"].se),
            "pre_rmspe": obj["jr"].fit.pre_rmspe,
            "placebo_att": obj["placebo"].fit.att,
            "placebo_se": obj["placebo"].se,
            "placebo_p": pvalue(obj["placebo"].fit.att, obj["placebo"].se),
            "twfe_joint_pretrend_p": obj["twfe"]["joint_pretrend_p"],
            "treated": obj["tr"].shape[0],
            "donors": obj["co"].shape[0],
        }
        for label, obj in specs.items()
    }
    (OUT / "summary.json").write_text(json.dumps(summary, indent=2), encoding="utf-8")
    print(json.dumps(summary, indent=2))
    print("\nAlternative controls\n", alt_df.to_string(index=False))
    print("\nTop preferred donor weights\n", weights.head(15).to_string(index=False))


if __name__ == "__main__":
    run()
