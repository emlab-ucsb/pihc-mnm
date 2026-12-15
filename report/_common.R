# Shared helpers for the report chapters (sourced by each .qmd with here::here("report/_common.R"); data are loaded in each chapter with
# targets::tar_load(), so tar_quarto() sees the dependencies).
# Report helpers (format_facts_table() and others): the chapters run in Quarto's own R process
source(here::here("r", "functions_report.R"))
# Store of pipeline 02: under PIHC_PROJ_DIR when set (e.g. a local copy of the Nextcloud folder), otherwise the
# path in _targets.yaml (the Nextcloud mount on sequoia)
report_store <- if (nzchar(Sys.getenv("PIHC_PROJ_DIR"))) {
  file.path(Sys.getenv("PIHC_PROJ_DIR"), "data", "_targets", "02_report")
} else {
  targets::tar_config_get("store", project = "02_report", config = here::here("_targets.yaml"))
}
hh <- function(x) {
  if (is.null(x) || length(x) == 0 || is.na(x)) return("n/a")
  if (abs(x) > 0 && abs(x) < 10) formatC(x, format = "f", digits = 1) else format(round(x), big.mark = ",")
}
nn <- function(x) if (is.null(x) || length(x) == 0 || is.na(x)) "n/a" else format(round(x), big.mark = ",")
pc <- function(x, d = 1) if (is.null(x) || length(x) == 0 || is.na(x)) "n/a" else paste0(formatC(x, format = "f", digits = d), "%")
pre <- function(x, fmt = hh) paste0("(preliminary: ", fmt(x), ")")
# Figures are built by pipeline 02 in figures/preliminary_analysis/bq/. Quarto only copies images inside the book
# folder, so each one is copied to report/images/ (gitignored build copy) and included from there.
# tar_quarto() runs the chapters from the repo root, so paths are built with here::here().
copy_fig <- function(path) {
  dest <- here::here("report", "images", basename(path))
  dir.create(dirname(dest), recursive = TRUE, showWarnings = FALSE)
  file.copy(here::here(path), dest, overwrite = TRUE)
  file.path("images", basename(path))
}
fig <- function(path) knitr::include_graphics(copy_fig(path), error = FALSE)
sector_name <- c(`AS-N` = "North", `AS-C` = "Central", `AS-SE` = "South-east")

# Column alignment of the tables that list vessels: the vessel (or carrier) name on the left, the rest centred
vessel_align <- function(x) ifelse(names(x) %in% c("Vessel", "Carrier"), "l", "c")
