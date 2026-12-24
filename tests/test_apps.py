"""The Python apps, checked where a wrong answer would look like a right one.

Each test here stands for a fault found in December 2026. None of them raised an
error a reader would have recognised: a table printed, or a label said something
false. `pip install -r requirements-dev.txt` and nothing else is needed.
"""
import ast
import importlib.util
import itertools
import pathlib
import re
import sys

import numpy as np
import pytest

ROOT = pathlib.Path(__file__).resolve().parent.parent
APPS = sorted((ROOT / "python-shiny").glob("*/app.py"))

sys.path.insert(0, str(ROOT / "python-shiny" / "rct-power-calculator"))
import power as pw  # noqa: E402


def load(name):
    path = ROOT / "python-shiny" / name / "app.py"
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


# --------------------------------------------------------------------------
# MPI: the cutoff, in floating point
# --------------------------------------------------------------------------

@pytest.mark.parametrize("eighteenths", [6, 9, 18])
def test_the_poverty_cutoff_is_exact_for_every_deprivation_pattern(eighteenths):
    """All 1,024 patterns, against integer arithmetic in eighteenths."""
    mpi = load("mpi-explorer")
    weights = np.array([mpi.EQUAL_WEIGHTS[i] for i in mpi.INDICATORS])
    units = np.rint(weights * 18).astype(int)
    assert units.sum() == 18
    patterns = np.array(list(itertools.product([0, 1], repeat=len(units))))
    poor = mpi.poor_at(patterns @ weights, eighteenths / 18)
    assert (poor == (patterns @ units >= eighteenths)).all()


def test_mpi_is_headcount_times_intensity_and_contributions_add_to_one():
    mpi = load("mpi-explorer")
    df = mpi.generate_households(4000, seed=3)
    value, h, a, _, _ = mpi.compute_mpi(df, mpi.EQUAL_WEIGHTS, 1 / 3)
    _, contributions, from_indicators = mpi.indicator_contributions(
        df, mpi.EQUAL_WEIGHTS, 1 / 3)
    assert value == pytest.approx(h * a)
    assert from_indicators == pytest.approx(value)
    assert sum(contributions.values()) == pytest.approx(1)


# --------------------------------------------------------------------------
# Synthetic control: the verdict printed beside a placebo p-value
# --------------------------------------------------------------------------

@pytest.mark.parametrize("p,expected", [
    (0.005, "Significant at 1%"), (0.05, "Significant at 5%"),
    (0.03, "Significant at 5%"), (0.08, "Significant at 10%"),
    (0.2, "Not significant"),
])
def test_the_placebo_verdict_names_the_strictest_level_passed(p, expected):
    """It said 10% for every p-value below 0.10, because 10% was tested first."""
    assert load("synthetic-control").interpret_pvalue(p).startswith(expected)


# --------------------------------------------------------------------------
# Power: every arm is counted
# --------------------------------------------------------------------------

def test_two_arms_keep_the_split_asked_for():
    control, treated = pw.n_all_arms(0.2, p=0.7)
    assert treated / (control + treated) == pytest.approx(0.7, abs=0.002)
    assert control + treated == pytest.approx(pw.n_total(0.2, p=0.7), abs=2)


@pytest.mark.parametrize("k", [3, 4, 6])
def test_the_total_counts_every_arm(k):
    """With three arms the app used to print the total of two."""
    arms = pw.n_all_arms(0.2, n_arms=k, p=0.7)
    assert len(arms) == k
    assert len(set(arms)) == 1, "arms are equal when there are more than two"
    assert sum(arms) == pytest.approx(k / 2 * pw.n_total(0.2, n_arms=k), abs=k)


def test_clusters_are_rounded_up_to_whole_ones():
    assert pw.clusters_needed(393, 20) == 20
    assert pw.clusters_needed(400, 20) == 20
    assert pw.clusters_needed(401, 20) == 21


# --------------------------------------------------------------------------
# Cost-benefit: closed forms, and two categories with one name
# --------------------------------------------------------------------------

def test_npv_bcr_and_irr_match_closed_form():
    cba = load("cost-benefit-analysis")
    costs, benefits = np.zeros(11), np.full(11, 100.0)
    costs[0], benefits[0] = 600.0, 0.0
    annuity = 100 * (1 - 1.05 ** -10) / 0.05
    assert cba.compute_npv(costs, benefits, 5) == pytest.approx(annuity - 600)
    assert cba.compute_bcr(costs, benefits, 5) == pytest.approx(annuity / 600)
    irr = cba.compute_irr(costs, benefits)
    assert cba.compute_npv(costs, benefits, irr) == pytest.approx(0, abs=1e-6)


def test_categories_are_pairs_so_a_repeated_name_is_not_dropped():
    source = (ROOT / "python-shiny/cost-benefit-analysis/app.py").read_text()
    assert source.count("cats.append((name,") == 2
    assert "cats[name]" not in source


# --------------------------------------------------------------------------
# Requirements: an app can import cleanly and still need a package
# --------------------------------------------------------------------------

@pytest.mark.parametrize("app", APPS, ids=lambda p: p.parent.name)
def test_every_package_an_app_uses_is_in_its_requirements(app):
    """Including jinja2, which pandas loads only when `render.table` styles a
    frame. Theory of Change left it out, so its summary
    table showed an import error to anyone who installed from the file."""
    tree = ast.parse(app.read_text())
    used = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            used |= {a.name.split(".")[0] for a in node.names}
        elif isinstance(node, ast.ImportFrom) and node.level == 0:
            used.add(node.module.split(".")[0])
    local = {p.stem for p in app.parent.glob("*.py")}
    used = {u for u in used if u not in sys.stdlib_module_names and u not in local}
    if any(isinstance(n, ast.Attribute) and n.attr == "table"
           and getattr(n.value, "id", "") == "render" for n in ast.walk(tree)):
        used.add("jinja2")
    listed = {re.split(r"[<>=\[ ]", line)[0].lower()
              for line in (app.parent / "requirements.txt").read_text().splitlines()
              if line.strip() and not line.startswith("#")}
    for helper in app.parent.glob("*.py"):
        if helper != app and "scipy" in helper.read_text():
            used.add("scipy")
    assert used <= listed, f"missing from requirements.txt: {sorted(used - listed)}"
