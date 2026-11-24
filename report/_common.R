# Shared helpers for the report chapters (sourced by each .qmd with here::here("report/_common.R"); data are loaded in each chapter with
# targets::tar_load(), so tar_quarto() sees the dependencies).
# Report helpers (format_facts_table() and others): the chapters run in Quarto's own R process
source(here::here("r", "functions_report.R"))
report_store <- targets::tar_config_get("store", project = "02_report",
                                        config = here::here("_targets.yaml"))
hh <- function(x) {
  if (is.null(x) || length(x) == 0 || is.na(x)) return("n/a")
  if (abs(x) > 0 && abs(x) < 10) formatC(x, format = "f", digits = 1) else format(round(x), big.mark = ",")
}
nn <- function(x) if (is.null(x) || length(x) == 0 || is.na(x)) "n/a" else format(round(x), big.mark = ",")
pc <- function(x, d = 1) if (is.null(x) || length(x) == 0 || is.na(x)) "n/a" else paste0(formatC(x, format = "f", digits = d), "%")
pre <- function(x, fmt = hh) paste0("(preliminary: ", fmt(x), ")")
# Figures are built by pipeline 02 in figures/bq_gfw_analysis/. Quarto only copies images inside the book
# folder, so each one is copied to report/images/ (gitignored build copy) and included from there.
# tar_quarto() runs the chapters from the repo root, so paths are built with here::here().
fig <- function(path) {
  dest <- here::here("report", "images", basename(path))
  dir.create(dirname(dest), recursive = TRUE, showWarnings = FALSE)
  file.copy(here::here(path), dest, overwrite = TRUE)
  knitr::include_graphics(file.path("images", basename(path)), error = FALSE)
}
sector_name <- c(`AS-N` = "North", `AS-C` = "Central", `AS-SE` = "South-east")
