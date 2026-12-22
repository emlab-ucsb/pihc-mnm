# AIS fishing hours in the Hawaii EEZ vs logbook hooks set there. Hooks (millions): WPRFMC Pelagic SAFE Report 2024,
# Table A-89, typed by hand. The Hawaii EEZ lies wholly inside the study area, so the two are comparable.
suppressMessages(library(dplyr))
hooks <- data.frame(year = 2016:2024, hooks_m = c(12.5, 13.0, 15.4, 14.3, 14.9, 23.8, 16.6, 14.0, 16.5))
a <- readr::read_csv("data/bq/effort_by_area_us.csv", show_col_types = FALSE)
yr <- if ("year" %in% names(a)) a$year else as.integer(substr(as.character(a$month), 1, 4))
r <- a |> mutate(year = yr) |> filter(layer == "eez", area_id == "EEZ-HI", grepl("longline", vessel_class)) |>
  group_by(year) |> summarise(ais_hours = round(sum(fishing_hours))) |> left_join(hooks, by = "year") |>
  mutate(h_per_1000_hooks = round(ais_hours / hooks_m / 1000, 2)) |> filter(year >= 2016)
write.csv(r, "analysis/decline_check/out/step0_logbook_hooks.csv", row.names = FALSE); print(as.data.frame(r))
