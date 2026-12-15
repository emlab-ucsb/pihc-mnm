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

# A table as Markdown (pipe table with a numbered caption), for chunks with results: asis. Numeric columns get
# thousands separators, and one decimal when any value has decimals. Identifiers (MMSI, IMO) are text.
# Column alignment of the tables that list vessels: the vessel (or carrier) name on the left, the rest centred
vessel_align <- function(x) ifelse(names(x) %in% c("Vessel", "Carrier"), "l", "c")

# vessels = TRUE: a vessel list, in a div of class nowrap-table (one line per cell, sideways scroll, styles.css) with
# the columns aligned by vessel_align()
md_tbl <- function(x, caption, label, vessels = FALSE) {
  for (k in names(x)) if (is.numeric(x[[k]])) {
    d <- if (any(abs(x[[k]] - round(x[[k]])) > 1e-9, na.rm = TRUE)) 1 else 0
    x[[k]] <- ifelse(is.na(x[[k]]), "", formatC(x[[k]], format = "f", digits = d, big.mark = ","))
  }
  tb <- knitr::kable(x, format = "pipe", caption = sprintf("%s {#tbl-%s}", caption, label), row.names = FALSE,
                     align = if (vessels) vessel_align(x))
  paste(c("", if (vessels) "::: {.nowrap-table}", tb, if (vessels) ":::", ""), collapse = "\n")
}

# The three subsections added to each monument unit: fishing in the buffer areas, transits, and the
# vessels and trips fishing inside the monument (closed and open). `ut` = the unit_tables target.
# Open periods: the PIHMNM 50-200 nm band at Johnston, Jarvis and Wake during the 2025 reopening, and the
# 2016 Papahānaumokuākea expansion before its proclamation. Howland & Baker, Kingman & Palmyra and Rose Atoll
# were closed throughout.
unit_open_period <- list(
  JO = c("the 50-200 nm area", "during the 2025 reopening (April 25 - August 8, 2025)"),
  JV = c("the 50-200 nm area", "during the 2025 reopening (April 25 - August 8, 2025)"),
  WK = c("the 50-200 nm area", "during the 2025 reopening (April 25 - August 8, 2025)"),
  PM = c("the 2016 expansion", "before the proclamation of August 26, 2016"))
unit_sections <- function(code, name, ut, fig_buffer, prefix = "") {
  h3 <- function(x) paste0("### ", prefix, if (nzchar(prefix)) tolower(substr(x, 1, 1)) else substr(x, 1, 1), substr(x, 2, nchar(x)))
  u <- ut[[code]]; n <- u$n; lc <- tolower(code)
  op <- unit_open_period[[code]]   # NULL when closed throughout
  open_period <- if (is.null(op)) NA_character_ else sprintf("%s was open %s", op[1], op[2])
  plural <- function(k, w) paste0(nn(k), " ", w, ifelse(k == 1, "", "s"))
  out <- c(
    h3("Fishing in the buffer areas"), "",
    sprintf("![%s: US fishing hours per 1,000 km² per year inside the monument and in its 0-10, 10-25 and 25-50 km buffer areas (fishing hours in each area divided by its area), by gear.](%s){#fig-buffer-%s}",
            name, copy_fig(fig_buffer), lc), "",
    h3("Transits"), "")
  if (is.null(u$transit)) {
    out <- c(out, "No US non-fishing presence inside the monument or its buffer areas.", "")
  } else {
    out <- c(out,
      if (n$transit_hours == 0) {
        sprintf("US vessels had no non-fishing presence inside the monument in 2015 - Sep 2026, only in its buffer areas (@tbl-transit-%s, @fig-app-u-units).", lc)
      } else {
        sprintf("Inside the monument, US vessels spent **%s non-fishing hours** in 2015 - Sep 2026, %s of them moving faster than 4 knots, on %s by %s, covering %s km (@tbl-transit-%s, @fig-app-u-units).",
                hh(n$transit_hours), hh(n$transit_moving), plural(n$transit_trips, "trip"), plural(n$transit_vessels, "vessel"), nn(n$transit_km), lc)
      },
      md_tbl(u$transit, sprintf("%s: US non-fishing presence (transits) by area, 2015 - Sep 2026. Positions inside a trip (not in port), excluding positions after AIS gaps longer than 12 h.", name),
             paste0("transit-", lc)))
    if (!is.null(u$routes)) out <- c(out, md_tbl(u$routes, sprintf("%s: most frequent trips (departure → arrival port) with non-fishing presence inside the monument.", name),
                                                 paste0("routes-", lc)))
  }
  out <- c(out, "", h3("Vessels fishing inside the monument"), "")
  if (n$closed_rows == 0 && n$open_rows == 0) {
    out <- c(out, if (is.na(open_period)) "No US fishing positions inside the monument (closed to commercial fishing throughout)." else
      sprintf("No US fishing positions inside the monument, either while it was closed or while %s.", open_period), "")
  } else if (n$closed_rows == 0) {
    out <- c(out, "No US fishing positions inside the monument while it was closed to commercial fishing.", "")
  } else {
    out <- c(out,
      sprintf("**%s by %s** had fishing positions inside the monument while it was closed (%s fishing hours, @tbl-closed-%s). This is apparent fishing detected from AIS by GFW's fishing model, not a confirmed violation.",
              plural(n$closed_rows, "trip"), plural(n$closed_vessels, "vessel"), hh(n$closed_hours), lc),
      md_tbl(u$closed, sprintf("%s: US vessels with fishing positions inside the monument while it was closed. First / last fishing ping inside the area on that trip (UTC), the time between them, fishing hours and non-fishing (transit) hours inside the same area on the same trip, and the trip's departure and arrival.", name),
             paste0("closed-", lc), vessels = TRUE))
  }
  if (n$open_rows > 0) {
    out <- c(out,
      sprintf("While %s was **open** %s, **%s by %s** fished inside (%s fishing hours, @tbl-open-%s).",
              op[1], op[2], plural(n$open_rows, "trip"), plural(n$open_vessels, "vessel"), hh(n$open_hours), lc),
      md_tbl(u$open, sprintf("%s: US vessels fishing inside the monument while %s, with the same columns as for the closed periods.", name, open_period),
             paste0("open-", lc), vessels = TRUE))
  }
  cat(out, sep = "\n")
}
