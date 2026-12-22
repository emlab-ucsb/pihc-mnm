# Check 4: AIS coverage of non-US longline trips whose last fishing position lies in the report's US longline grounds
suppressMessages(library(dplyr)); options(width = 170)
# only the definitions needed, read from the report's own code
e <- new.env()
for (x in c(parse("r/functions_figures_q1.R"), parse("r/functions_figures_gg.R"), parse("r/functions_report.R")))
  if (is.call(x) && as.character(x[[1]]) %in% c("<-", "=") && as.character(x[[2]])[1] %in% c("ll_box", "pc_box", "gg_gear", "gear_group", "us_grounds_cells", "read_effort_grid_1deg_year")) eval(x, e)
g <- e$read_effort_grid_1deg_year("data/bq/effort_grid_1deg_year_fleets.csv.gz"); cells <- e$us_grounds_cells(g) |> filter(gear == "longline"); cat("cells", nrow(cells), "\n")
h <- g |> semi_join(cells, by = c("gear", "lon1", "lat1")) |> filter(flag_group == "foreign") |> group_by(year) |> summarise(grid_hours = sum(fishing_hours))
t <- readr::read_csv("analysis/decline_check/out/step5_trips_all_fleets.csv", show_col_types = FALSE, col_types = readr::cols(ssvid = "c", .default = readr::col_guess()), guess_max = 1e5) |>
  filter(vessel_class == "drifting_longlines", !flag %in% "USA", !is.na(last_fishing_lon)) |>
  mutate(year = lubridate::year(arrival_time), lon1 = floor(last_fishing_lon), lat1 = floor(last_fishing_lat), cov = coalesce(coverage, 0)) |> semi_join(cells, by = c("lon1", "lat1"))
r <- t |> group_by(year) |> summarise(trips = n(), vessels = n_distinct(ssvid), median_cov = median(cov), cov = sum(cov * duration_hours) / sum(duration_hours), fish_h = sum(fishing_hours)) |> left_join(h, by = "year")
print(as.data.frame(r), digits = 3); write.csv(r, "analysis/decline_check/out/step6_non_us_longline_in_us_grounds.csv", row.names = FALSE)
