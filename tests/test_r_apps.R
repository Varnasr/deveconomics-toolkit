# The arithmetic in the R apps, checked against closed forms.
#
#   Rscript tests/test_r_apps.R      # from the repository root, base R only
#
# Each app is one app.R that loads shiny at the top, so sourcing one would need
# every package it uses. This reads the file instead and evaluates only the
# top-level assignments of a function or of a plain constant, which is where the
# arithmetic lives. Nothing here opens a browser or installs anything.

failed <- 0L; passed <- 0L
check <- function(what, ok) {
  ok <- isTRUE(ok)
  if (ok) passed <<- passed + 1L else { failed <<- failed + 1L; cat("FAIL ", what, "\n") }
}
near <- function(a, b, tol = 1e-9) length(a) == length(b) && all(is.finite(a)) && all(abs(a - b) < tol)

load_app <- function(name) {
  env <- new.env(parent = globalenv())
  wanted <- c("wb_lines", "wb_line_labels")
  for (e in parse(file.path("r-shiny", name, "app.R"))) {
    if (!is.call(e) || !identical(e[[1]], as.name("<-")) || !is.name(e[[2]])) next
    is_fn <- is.call(e[[3]]) && identical(e[[3]][[1]], as.name("function"))
    if (is_fn || as.character(e[[2]]) %in% wanted) eval(e, env)
  }
  env
}

# ---- Gini and Lorenz -------------------------------------------------------
g <- load_app("gini-lorenz")
grid <- function(n) (seq_len(n) - 0.5) / n   # evenly spaced quantiles, no luck involved

check("equal incomes have a Gini of 0", near(g$compute_gini(rep(5, 100)), 0))
check("one person holding everything gives (n - 1) / n",
      near(g$compute_gini(c(rep(0, 99), 1)), 0.99))
check("the Gini of 1..n is (n - 1) / (3 n)",
      near(g$compute_gini(1:100), 99 / 300))
set.seed(1); x <- rlnorm(300)
check("the Gini equals half the mean absolute difference over the mean",
      near(g$compute_gini(x), mean(abs(outer(x, x, "-"))) / (2 * mean(x))))
check("the Gini ignores the currency", near(g$compute_gini(x), g$compute_gini(83 * x)))
s <- 0.8
check("a lognormal Gini is 2 * pnorm(sd / sqrt(2)) - 1",
      near(g$compute_gini(qlnorm(grid(2e5), 0, s)), 2 * pnorm(s / sqrt(2)) - 1, 1e-3))
check("a lognormal Theil T is sd^2 / 2",
      near(g$compute_theil(qlnorm(grid(2e5), 0, s)), s^2 / 2, 2e-3))
check("a Pareto Gini is 1 / (2 a - 1)",
      near(g$compute_gini(grid(2e5)^(-1 / 3)), 1 / 5, 1e-3))
l <- g$compute_lorenz(x)
area <- sum(diff(l$cum_pop) * (head(l$cum_income, -1) + tail(l$cum_income, -1)) / 2)
check("one minus twice the area under the Lorenz curve is the Gini",
      near(1 - 2 * area, g$compute_gini(x)))
check("equal incomes have a Palma ratio of 1/4", near(g$compute_palma(rep(2, 100)), 1 / 4))
check("two people have no bottom 40%, so no Palma ratio", is.na(g$compute_palma(c(1, 2))))
for (n in c(3, 5, 7, 12, 101)) for (k in c(4, 5, 10)) {
  q <- g$compute_quantile_shares(seq_len(n), k)
  check(sprintf("n = %d in %d groups: a share for each group", n, k), nrow(q) == k)
  check(sprintf("n = %d in %d groups: shares add to 100", n, k), near(sum(q$share), 100))
  check(sprintf("n = %d in %d groups: chart and table agree", n, k),
        near(q$share, g$compute_income_shares(seq_len(n), k)))
}
src <- paste(readLines("r-shiny/gini-lorenz/app.R"), collapse = "\n")
pattern <- regmatches(src, regexpr('strsplit\\(txt, "[^"]+"', src))
pattern <- gsub('\\\\', '\\', sub('"$', '', sub('.*, "', '', pattern)), fixed = TRUE)
check("pasted values split on commas, semicolons, spaces and new lines",
      identical(unlist(strsplit("1 2\n3,4; 5", pattern)), as.character(1:5)))

# ---- Poverty lines ---------------------------------------------------------
p <- load_app("poverty-line-analysis")
check("the lines are $3.00, $4.20 and $8.30 (World Bank, June 2025, 2021 PPP)",
      near(unname(p$wb_lines), c(3.00, 4.20, 8.30)))
u <- 10 * grid(1e5); z <- 3   # uniform on 0 to 10
check("uniform: headcount is z / b", near(p$calc_fgt(u, z, 0), 0.3, 1e-4))
check("uniform: poverty gap is z / (2 b)", near(p$calc_fgt(u, z, 1), 0.15, 1e-4))
check("uniform: squared gap is z / (3 b)", near(p$calc_fgt(u, z, 2), 0.10, 1e-4))
check("uniform: Watts index is z / b", near(p$calc_watts(u, z), 0.3, 2e-3))
ln <- qlnorm(grid(2e5), 1, s)
check("lognormal: headcount is the normal CDF",
      near(p$calc_fgt(ln, z, 0), pnorm((log(z) - 1) / s), 1e-4))
d <- (log(z) - 1) / s
check("lognormal: poverty gap has a closed form",
      near(p$calc_fgt(ln, z, 1), pnorm(d) - exp(1 + s^2 / 2) / z * pnorm(d - s), 1e-4))
check("an income on the line is not poor", p$calc_fgt(c(3, 3), 3, 0) == 0)
half <- c(ln[c(TRUE, FALSE)]); other <- c(ln[c(FALSE, TRUE)])
check("the measures decompose by group",
      near(p$calc_fgt(ln, z, 2), (p$calc_fgt(half, z, 2) + p$calc_fgt(other, z, 2)) / 2))

sim <- p$simulate_growth(ln, 0.05, 0.10)
check("redistribution moves money and makes none", near(sum(sim$redist), sum(sim$growth), 1e-4))
check("redistribution helps the poor", p$calc_fgt(sim$redist, z, 1) < p$calc_fgt(sim$growth, z, 1))
bad <- p$simulate_growth(ln, -0.10, 0.50)
check("a contraction leaves no one below zero", all(bad$redist > 0))
check("a contraction has no gain to share", identical(bad$redist, bad$growth))
check("no redistribution means plain growth",
      identical(p$simulate_growth(ln, 0.05, 0)$redist, sim$growth))

# ---- Regression discontinuity ---------------------------------------------
r <- load_app("rdd-explorer")
for (rate in c(0.3, 0.5, 0.8, 1)) {
  dat <- r$generate_rdd_data(40000, -5, 5, 0, 3, 1, "Fuzzy", rate, seed = 4)
  check(sprintf("fuzzy design: take-up of %.1f is what was asked for", rate),
        near(mean(dat$treated[dat$assigned == 1]), rate, 0.02))
  check("fuzzy design: nobody below the cutoff is treated", all(dat$treated[dat$assigned == 0] == 0))
}

# ---- Logframe --------------------------------------------------------------
lf <- load_app("logframe-builder")
lum <- function(hex) {
  v <- grDevices::col2rgb(hex)[, 1] / 255
  v <- ifelse(v <= 0.03928, v / 12.92, ((v + 0.055) / 1.055)^2.4)
  sum(v * c(0.2126, 0.7152, 0.0722))
}
contrast <- function(a, b) { l <- sort(c(lum(a), lum(b))); (l[2] + 0.05) / (l[1] + 0.05) }
for (name in c("Default", "USAID", "DFID", "World Bank")) {
  th <- lf$get_theme_css(name)
  css <- lf$build_css(th)
  check(paste(name, "theme: every slot in the stylesheet is filled"),
        nchar(css) > 8000 && !grepl("%s", css, fixed = TRUE) && !grepl("%%", css, fixed = TRUE))
  check(paste(name, "theme: table headings can be read"), contrast(th$header_text, th$primary) >= 4.5)
  for (k in c("goal_color", "purpose_color", "output_color", "activity_color"))
    check(paste(name, "theme: white can be read on", k), contrast("#FFFFFF", th[[k]]) >= 4.5)
}

cat(sprintf("%d checks passed, %d failed\n", passed, failed))
if (failed > 0) quit(status = 1)
