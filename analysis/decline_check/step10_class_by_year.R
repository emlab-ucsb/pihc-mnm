# US vessels left out of a year because GFW gives them no longline or purse seine class that year (filter by class and
# year in sql/pihcmnm_ais_messages.sql). Local data only: analysis/gear_source/out/a_summary.csv (analysis/gear_source/).
# Covers US vessels with one of our classes in at least one year. Run from the repo root.
suppressMessages(library(data.table))
ours <- c("drifting_longlines", "tuna_purse_seines", "purse_seines", "other_purse_seines")
a <- fread("analysis/gear_source/out/a_summary.csv", colClasses = c(ssvid = "character"))
y <- a[, .(cls = paste(sort(unique(prod_geartype)), collapse = "|"), ok = any(prod_geartype %in% ours)), by = .(ssvid, year)]
g <- y[ok == TRUE, .(gear = fifelse(any(grepl("longlines", cls)), "longline", "purse seine")), by = ssvid]
y <- merge(y, g, by = "ssvid")
cat(uniqueN(y$ssvid), "vessels,", nrow(y), "vessel-years,", sum(!y$ok), "left out\n")
print(y[ok == FALSE, .N, by = .(gear, cls)])
r <- dcast(y[, .(vessels = .N, left_out = sum(!ok)), by = .(gear, year)], year ~ gear, value.var = c("left_out", "vessels"))
print(r)
fwrite(r, "analysis/decline_check/out/step10_class_by_year.csv")
