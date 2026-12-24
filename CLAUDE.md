# deveconomics-toolkit

Shared engineering standard: @.claude/engineering-standards.md. It applies to all work in this repository. This file adds what is specific to the project, and wins where the two disagree.

Eleven Shiny apps for development econometrics: six in Python (`python-shiny/`),
five in R (`r-shiny/`). No shared package, no build step. Each app is a single
`app.py` or `app.R` plus its own `requirements.txt`.

## Commands

```bash
pip install -r requirements-dev.txt
python -m pytest tests/ -q                       # the Python apps
Rscript tests/test_r_apps.R                      # the R apps, base R only
cd python-shiny/rct-power-calculator && shiny run app.py
cd r-shiny/gini-lorenz && Rscript -e 'shiny::runApp(".")'
```

## What these apps are for, and what that demands

Someone sizes a real trial with the power calculator. Someone quotes a benefit
cost ratio from the CBA app in a proposal. A wrong number here does not throw an
exception, it goes into a document. So the standard for anything that computes
is a check against closed form *and*, where the quantity is a sampling property,
against simulation.

**A power formula cannot be checked by eye.** All three solve modes in the power
calculator were wrong for as long as the repository existed, each in the
direction that flatters a study, and reading the code did not reveal it. Running
it did.

## The defect this repository is shaped around

`Var(xbar_treat - xbar_control) = sigma^2/n_t + sigma^2/n_c`. That factor of two
was missing from every per-arm expression in the power calculator:

| solve mode | reported | true |
|---|---|---|
| n per arm, d=0.2, 80% power | 197 | 393 (197 per arm simulates at **51%** power) |
| power at 393 per arm | 97.8% | 80.0% |
| MDE at 393 per arm | 0.141 SD | 0.200 SD |

`n_total` was right throughout, because `1 / (p * (1-p))` equals 4 at p = 0.5 and
already carries the two. That is exactly why it survived: the one output anyone
would sanity-check against a published table was correct.

The arithmetic now lives in `python-shiny/rct-power-calculator/power.py`, which
imports no Shiny and is therefore testable, and `app.py` calls into it. **Do not
inline a formula back into `app.py`.** The file mixed two conventions before
(the allocation panel used total N and was correct; everything else used per-arm
and was not), which is how the inconsistency hid.

## Watch out for

- **One convention: N is the total sample**, split `p` treatment and `1-p`
  control. Per-arm figures are derived from it. If you add a formula, add it to
  `power.py` in those terms and add a simulation test.
- **The module uses the normal approximation, not t**, so it understates the
  required sample slightly at small n: 63 per arm at d = 0.5 where G*Power says
  64, 25 at d = 0.8 where G*Power says 26. Simulated, 79.6% and 79.1% against a
  nominal 80%. This is pinned by `test_normal_approximation_shortfall_stays_small`
  and stated in the README. Do not quietly switch to t without updating both.
- **Bonferroni divides by k-1, not k.** With k arms there are k-1 comparisons
  against control.
- **Verified correct, leave alone unless you re-verify:** the Alkire-Foster
  implementation in `mpi-explorer` (M0 = H x A, with censored headcount ratios
  computed as `(dep_matrix[:, j] * is_poor).sum() / n`), and the NPV, BCR, IRR,
  growth and discounted-payback functions in `cost-benefit-analysis`, which were
  checked against closed form on 2026-09-22 and agree exactly.
- **The R tests do not start the apps.** `tests/test_r_apps.R` reads functions out
  of each `app.R` with base R and checks them against closed forms (103 checks on
  24 December 2026). A mistake in a reactive or in the layout still needs a
  browser.
- **Poverty lines live in one place**, `wb_lines` in `poverty-line-analysis`: $3.00,
  $4.20 and $8.30 a day at 2021 PPP, from the World Bank factsheet of June 2025.
  Until 24 December 2026 the 2017 PPP lines were typed separately into the
  default, the buttons, the table and the charts. The WDI dashboard, the README
  and `docs/index.html` state them too, so change all four together.
- **A deprivation score is a sum of sixths and eighteenths.** Compared with the
  cutoff by a plain `>=`, floating point left out households exactly on it: 28 of
  the 1,024 possible patterns at k = 0.5. `poor_at()` in `mpi-explorer` carries a
  tolerance. Use it, and never compare a score with `k` directly.
- **`sprintf` in R refuses a format longer than 8,192 bytes.** The logframe
  stylesheet passed that length and the whole stylesheet was lost, with the app
  still running. `fill_template()` does the job now.
- **Shiny for Python keeps a figure's own dpi** and changes its size in inches to
  fit the space on the page, so text sized for a 14-inch figure overflows a box
  drawn on a 9-inch one. `theory-of-change` works its dpi out from the space it
  has. The other apps pin `figure.dpi` at 100 or 120, because a host's
  matplotlibrc would otherwise change the size of every label.
- **The WDI dashboard holds invented figures**, and says so on the page and in the
  name of the file it exports. Keep both.

## CI

`.github/workflows/ci.yml` compiles every Python app, imports each one and
asserts it defines a Shiny `App`, runs both test suites, and parses every R app.
It runs on Python 3.12, because SciPy 1.18 requires it.

It previously ran, in full:

```
python -m py_compile python-shiny/*/app.py 2>/dev/null || echo "Syntax check complete"
```

The `|| echo` means the step cannot fail. A syntax error printed "Syntax check
complete" and exited 0. The R apps were not checked at all. If you add a step
here, make sure a failure actually fails: no trailing `|| echo`, no `2>/dev/null`
swallowing the reason, and `set -euo pipefail` in any loop.
