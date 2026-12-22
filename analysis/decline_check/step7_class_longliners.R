# Did class B longliners of other flags lose signal like the US ones? Trips > 5 days, both ports in the area's longitudes
suppressMessages(library(data.table)); options(width = 170)
m <- rbindlist(lapply(c("step6_message_types.csv", "step7_message_types_non_us_ll.csv"), function(f) fread(file.path("analysis/decline_check/out", f), colClasses = c(ssvid = "character"))))
m <- unique(m); m[, k := as.integer(gsub("\\D", "", type))]
v <- m[, .(A = sum(messages[k %in% 1:3]), B = sum(messages[k %in% c(18, 19)])), by = .(ssvid, year)][A + B > 0]
v[, `:=`(cls = fifelse(A >= B, "A", "B"), pure = pmax(A, B) / (A + B) > .95)]
cat("vessel-years over 95% one class:", round(mean(v$pure), 3), "\n")
t <- fread("analysis/decline_check/out/step5_trips_all_fleets.csv", colClasses = c(ssvid = "character"))[vessel_class == "drifting_longlines"]
t[, `:=`(year = as.integer(substr(as.character(arrival_time), 1, 4)), fleet = fifelse(flag %in% "USA", "US", "Non-US"), cov = fcoalesce(as.numeric(coverage), 0),
         in_area = (departure_lon >= 130 | departure_lon <= -150) & (arrival_lon >= 130 | arrival_lon <= -150))]
x <- merge(t[in_area %in% TRUE], v[, .(ssvid, year, cls)], by = c("ssvid", "year"), all.x = TRUE)
cat("trips without class:", x[is.na(cls), .N], "of", nrow(x), "\n")
r <- x[!is.na(cls), .(vessels = uniqueN(ssvid), trips = .N, cov = sum(cov * duration_hours) / sum(duration_hours), med = median(cov)), by = .(fleet, cls, year)]
print(dcast(r, year ~ fleet + cls, value.var = c("vessels", "cov", "med")), digits = 2); fwrite(r, "analysis/decline_check/out/step7_coverage_by_class.csv")
b <- x[fleet == "Non-US" & cls == "B"]; cat("\nnon-US class B by flag (trips, coverage)\n")
b[, per := fifelse(year <= 2019, "2016-19", fifelse(year <= 2022, "2020-22", "2023-26"))]
f <- b[, .(trips = .N, vessels = uniqueN(ssvid), cov = sum(cov * duration_hours) / sum(duration_hours)), by = .(flag, per)]
print(dcast(f[flag %in% b[, .N, by = flag][order(-N)][1:8, flag]], flag ~ per, value.var = c("trips", "vessels", "cov")), digits = 2)
# same area as the Hawaii fleet: last fishing north of 5N, 180-150W
h <- x[!is.na(cls) & last_fishing_lat > 5 & last_fishing_lon > -180 & last_fishing_lon < -150]
h[, per := fifelse(year <= 2019, "2016-19", fifelse(year <= 2022, "2020-22", "2023-26"))]
cat("\nlast fishing 5N+, 180-150W\n"); print(h[, .(trips = .N, vessels = uniqueN(ssvid), cov = sum(cov * duration_hours) / sum(duration_hours), med = median(cov)), by = .(fleet, cls, per)][order(fleet, cls, per)], digits = 2)
