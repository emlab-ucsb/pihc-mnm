# Checks 1 and 3: longline fishing per trip on well-covered trips, every year; US purse seine arrivals counted both ways
suppressMessages(library(data.table)); options(width = 190)
t <- fread(cmd = "gzip -dc data/bq/trips.csv.gz", colClasses = c(ssvid = "character"))[flag == "USA" & duration_hours > 120]
t[, `:=`(year = year(as.POSIXct(arrival_time, tz = "UTC")), f = fcoalesce(as.numeric(fishing_hours), 0))]
t[, port := if ("arrival_port_v2" %in% names(t)) arrival_port_v2 else arrival_port]
t[, dport := if ("departure_port_v2" %in% names(t)) departure_port_v2 else departure_port]
ll <- t[year >= 2016 & vessel_class == "drifting_longlines" & port == "HONOLULU" & dport == "HONOLULU"]
r1 <- ll[, .(trips = .N, vessels = uniqueN(ssvid), well = sum(coverage >= .8, na.rm = TRUE), well_vessels = uniqueN(ssvid[which(coverage >= .8)]),
  med_fish_well = median(f[which(coverage >= .8)]), mean_fish_well = mean(f[which(coverage >= .8)]),
  med_days_well = median(duration_hours[which(coverage >= .8)]) / 24, med_days_all = median(duration_hours) / 24), by = year][order(year)]
cat("Honolulu trips\n"); print(r1, digits = 3); fwrite(r1, "analysis/decline_check/out/step4_longline_well_covered.csv")
ps <- t[vessel_class == "tuna_purse_seines" & year >= 2015]
r3 <- ps[, .(all = .N, with_fishing = sum(f > 0)), by = .(port, year)]
fwrite(r3[order(port, year)], "analysis/decline_check/out/step4_ps_arrivals_by_port.csv")
top <- ps[, .N, by = port][order(-N)][1:9, port]; ps[, p := fifelse(port %in% top, substr(port, 1, 16), "other")]
cat("\nUS purse seine trips > 5 days, all\n"); print(dcast(ps, p ~ year, value.var = "f", fun.aggregate = length))
cat("\nwith detected fishing\n"); print(dcast(ps[f > 0], p ~ year, value.var = "f", fun.aggregate = length))
