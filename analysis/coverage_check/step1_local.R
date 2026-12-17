# Step 1 of notes/2026-12-17-pago-pago-coverage-check.md: where the missing AIS time of trips arriving at
# Pago Pago goes, from the trips table already built (q2_arrivals). Local only, no BigQuery.
# Run from the repo root: PIHC_OFFLINE=1 PIHC_PROJ_DIR=... Rscript analysis/coverage_check/step1_local.R
library(dplyr)
store <- file.path(Sys.getenv("PIHC_PROJ_DIR"), "data/_targets/02_report")
a <- targets::tar_read(q2_arrivals, store = store) |>
  filter(is_visit, gear %in% c("Drifting longline", "Tuna purse seine"))
z <- function(x) coalesce(x, 0)
t <- a |> mutate(
  dur = duration_hours, cov = coalesce(pmin(coverage, 1), 0), no_pings = z(pings) == 0,
  # missing time split: port legs (start, end), gaps mid-trip at the eastern WCPFC edge, other mid-trip gaps
  start_gap = ifelse(no_pings, 0, z(port_out_hours)), end_gap = ifelse(no_pings, 0, z(port_in_hours)),
  edge_gap = z(edge_bridged_hours), mid_gap = pmax(z(bridged_hours) - z(edge_bridged_hours), 0),
  missing = dur * (1 - cov))
s <- t |> group_by(gear, fleet, year) |> summarise(
  trips = n(), no_ping_trips = sum(no_pings), mean_cov = mean(cov), median_cov = median(cov),
  median_days = median(dur) / 24,
  trips_with_edge_gap = sum(edge_gap > 24),
  # shares of all missing hours of the year's trips
  pct_missing_no_pings = 100 * sum(dur[no_pings]) / sum(missing),
  pct_missing_edge = 100 * sum(edge_gap) / sum(missing),
  pct_missing_mid_other = 100 * sum(mid_gap) / sum(missing),
  pct_missing_start_end = 100 * sum(start_gap + end_gap) / sum(missing),
  .groups = "drop") |>
  mutate(pct_missing_rest = 100 - pct_missing_no_pings - pct_missing_edge - pct_missing_mid_other - pct_missing_start_end)
out <- "analysis/coverage_check/out"
readr::write_csv(s, file.path(out, "step1_by_year.csv"))
readr::write_csv(filter(t, fleet == "US", gear == "Tuna purse seine", year >= 2022) |>
  select(trip_id, ssvid, year, departure_time, arrival_time, departure_port, dur, cov, pings, port_out_hours,
         port_in_hours, bridged_hours, edge_bridged_hours, fishing_hours, last_fishing_lon),
  file.path(out, "step1_us_ps_trips_2022on.csv"))
options(width = 200)
print(as.data.frame(mutate(filter(s, fleet == "US"), across(where(is.double), \(x) round(x, 2)))))
