# Check 7: AIS class (A = message types 1-3, B = 18/19) by vessel-year, and coverage by class
suppressMessages(library(data.table)); options(width = 170)
m <- fread("analysis/decline_check/out/step6_message_types.csv", colClasses = c(ssvid = "character"))
print(m[, .(messages = sum(messages)), by = type][order(-messages)][1:8])
m[, k := as.integer(gsub("\\D", "", type))]
v <- m[, .(A = sum(messages[k %in% 1:3]), B = sum(messages[k %in% c(18, 19)])), by = .(ssvid, year)][A + B > 0][, cls := fifelse(A >= B, "A", "B")]
t <- fread("analysis/decline_check/out/step5_trips_all_fleets.csv", colClasses = c(ssvid = "character"))
t[, `:=`(year = as.integer(substr(as.character(arrival_time), 1, 4)), fleet = fifelse(flag %in% "USA", "US", "Non-US"), gear = fifelse(vessel_class == "drifting_longlines", "LL", "PS"),
         cov = fcoalesce(as.numeric(coverage), 0), in_area = (departure_lon >= 130 | departure_lon <= -150) & (arrival_lon >= 130 | arrival_lon <= -150))]
x <- merge(t[in_area %in% TRUE], v[, .(ssvid, year, cls)], by = c("ssvid", "year"))
r <- x[, .(vessels = uniqueN(ssvid), trips = .N, coverage = sum(cov * duration_hours) / sum(duration_hours)), by = .(fleet, gear, year, cls)]
print(dcast(r, fleet + gear + year ~ cls, value.var = c("vessels", "coverage")), digits = 2, nrows = 60)
w <- dcast(unique(x[fleet == "US" & gear == "LL", .(ssvid, year, cls)]), ssvid ~ year, value.var = "cls")
cat("US longliners 2019 -> 2025 class:\n"); print(table(w[["2019"]], w[["2025"]], useNA = "ifany"))
