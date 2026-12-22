# Check 5: how much of the silent trip time does GFW classify as intentional AIS disabling? (starts from 2017, only gaps
# starting > 50 nm from shore qualify)
suppressMessages(library(data.table)); options(width = 170)
num <- function(x) as.numeric(as.POSIXct(substr(as.character(x), 1, 19), tz = "UTC"))
t <- fread("analysis/decline_check/out/step5_trips_all_fleets.csv", colClasses = c(ssvid = "character"))
t[, `:=`(dep = num(departure_time), arr = num(arrival_time), id = .I, fleet = fifelse(flag %in% "USA", "US", "Non-US"),
         gear = fifelse(vessel_class == "drifting_longlines", "LL", "PS"), cov = fcoalesce(as.numeric(coverage), 0))]
t[, `:=`(year = year(as.POSIXct(arr, origin = "1970-01-01", tz = "UTC")), in_area = (departure_lon >= 130 | departure_lon <= -150) & (arrival_lon >= 130 | arrival_lon <= -150))]
t <- t[in_area %in% TRUE]
d <- fread("analysis/decline_check/out/step5_disabling.csv", colClasses = c(ssvid = "character"))
d[, `:=`(a = num(event_start), b = num(event_end))]
cat("events", nrow(d), " open", d[is.na(b), .N], " start nm from shore: min", round(min(d$start_distance_from_shore_km, na.rm = TRUE) / 1.852), "median", round(median(d$start_distance_from_shore_km, na.rm = TRUE) / 1.852), "\n")
d <- d[!is.na(b) & a <= b, .(ssvid, a, b)]; setkey(d, ssvid, a, b)
o <- foverlaps(t[, .(ssvid, dep, arr, id)], d, by.x = c("ssvid", "dep", "arr"), nomatch = NULL)
o <- o[a > dep, .(dis = sum(pmin(b, arr) - a) / 3600, n = .N), by = id]
t[, `:=`(dis = 0, n = 0L)]; t[o, on = "id", `:=`(dis = i.dis, n = i.n)]
r <- t[year >= 2017, .(trips = .N, missing = 1 - sum(cov * duration_hours) / sum(duration_hours), disabled = sum(dis) / sum(duration_hours),
  share_of_missing = sum(dis) / (sum(duration_hours) - sum(cov * duration_hours)), trips_with_event = mean(n > 0)), by = .(fleet, gear, year)][order(fleet, gear, year)]
print(r, digits = 2, nrows = 60); fwrite(r, "analysis/decline_check/out/step6_disabling_by_year.csv")
