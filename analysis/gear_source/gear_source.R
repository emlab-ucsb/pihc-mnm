# Gavin's review (Data and methods, Fleet definition): where the gear type of our US vessels comes from.
# A. GFW's own flag: prod_geartype_source in product_vessel_info_summary (where our prod_geartype comes from), per
#    vessel and year.
# B. As in paper-ocean-ghg (sql/vessel_class_registry_agreement.sql): does the vessel have a registry gear type in
#    identity_core, and does it match our gear type.
# Both on pipe v5 (pipe_ais_identity_v5_partners_published), for the US vessel-years with apparent fishing in the WCPFC
# Convention Area (report target `vessels`). Run from the repo root:
#   PIHC_OFFLINE=1 PIHC_PROJ_DIR=... Rscript analysis/gear_source/gear_source.R [run]
# Without "run" it only dry-runs both queries and prints the estimated bytes.
library(dplyr)
ds <- "global-fishing-watch.pipe_ais_identity_v5_partners_published"
store <- file.path(Sys.getenv("PIHC_PROJ_DIR"), "data/_targets/02_report")
v <- targets::tar_read(vessels, store = store) |> filter(flag == "USA", hours > 0) |>
  distinct(ssvid = vessel_id, year, gear = tolower(geartype))
ids <- paste0("'", unique(v$ssvid), "'", collapse = ", ")
sql_a <- sprintf("SELECT ssvid, year, prod_geartype, prod_geartype_source, registry_geartype, vessel_class_source_agreement
FROM `%s.product_vessel_info_summary` WHERE ssvid IN (%s) AND year BETWEEN 2015 AND 2026", ds, ids)
sql_b <- sprintf("SELECT ssvid, geartype, source_code, first_timestamp, last_timestamp
FROM `%s.identity_core` WHERE ssvid IN (%s)", ds, ids)
bigrquery::bq_auth(email = TRUE)
if (!identical(commandArgs(TRUE)[1], "run")) {
  for (q in list(A = sql_a, B = sql_b)) cat(round(as.numeric(bigrquery::bq_perform_query_dry_run(q, billing = "emlab-gcp")) / 1e9, 3), "GB\n")
  quit(save = "no")
}
get <- function(q) bigrquery::bq_table_download(bigrquery::bq_project_query("emlab-gcp", q), quiet = TRUE)
a <- get(sql_a); b <- get(sql_b)
dir.create("analysis/gear_source/out", showWarnings = FALSE)
readr::write_csv(a, "analysis/gear_source/out/a_summary.csv"); readr::write_csv(b, "analysis/gear_source/out/b_identity_core.csv")
# A: the summary row that gives our gear type (a vessel-year can have several vessel_ids)
ra <- v |> left_join(mutate(a, year = as.integer(year)), by = c("ssvid", "year"), relationship = "many-to-many") |>
  group_by(ssvid, year, gear) |>
  summarise(source = dplyr::first(prod_geartype_source[prod_geartype %in% gear], default = NA), .groups = "drop")
# per vessel: registry if any of its years has a registry source
src_class <- function(s) dplyr::case_when(is.na(s) ~ "no summary row", grepl("override", s) ~ "manual override",
                                          grepl("machine_learning", s) ~ "model", TRUE ~ "registry")
va <- ra |> mutate(cls = src_class(source)) |> group_by(ssvid, gear) |>
  summarise(cls = c("registry", "manual override", "model", "no summary row")[min(match(cls, c("registry", "manual override", "model", "no summary row")))], .groups = "drop")
cat("\nA. Gear type source (per vessel; registry if any year is from a registry)\n"); print(count(va, gear, cls))
cat("\nA. prod_geartype_source values (vessel-years)\n"); print(count(ra, gear, source, sort = TRUE))
# B: registry gear types from identity_core
rb <- b |> mutate(cls = strsplit(tolower(coalesce(geartype, "")), "|", fixed = TRUE)) |> tidyr::unnest(cls) |>
  filter(cls != "") |> group_by(ssvid) |> summarise(reg = list(unique(cls)), .groups = "drop")
vb <- v |> distinct(ssvid, gear) |> left_join(rb, by = "ssvid") |>
  mutate(has_registry_gear = lengths(reg) > 0,
         matches = mapply(function(r, g) g %in% r, reg, gear),
         matches_family = mapply(function(r, g) any(grepl(if (grepl("purse", g)) "purse" else "longline", r)), reg, gear))
cat("\nB. identity_core registry gear type (per vessel)\n")
print(vb |> group_by(gear) |> summarise(vessels = n(), has_registry_gear = sum(has_registry_gear), exact_match = sum(matches),
                                        same_family = sum(matches_family), .groups = "drop"))
cat("\nB. registry gear types listed (vessels)\n"); print(sort(table(unlist(vb$reg)), decreasing = TRUE))
cat("\nA vs B per vessel\n"); print(table(A = va$cls[match(vb$ssvid, va$ssvid)], B_has_registry = vb$has_registry_gear))
