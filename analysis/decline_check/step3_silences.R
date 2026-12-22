# Checks on step 2 and shape of the silences (time inside a trip with no GFW segment), US fleets, trips > 5 days
suppressMessages(library(data.table)); options(width = 170)
num <- function(x) as.numeric(as.POSIXct(substr(as.character(x), 1, 19), tz = "UTC"))
s <- fread("analysis/decline_check/out/step2_segments.csv", colClasses = c(ssvid = "character"))
s[, `:=`(a = num(first_timestamp), b = num(last_timestamp), p = num(pnoft))]
cat("raw good_seg values:\n"); print(s[, .(n = .N, hours = round(sum(hours, na.rm = TRUE)), later_start = sum(p > a)), by = good_seg])
t <- fread(cmd = "gzip -dc data/bq/trips.csv.gz", colClasses = c(ssvid = "character"))[flag == "USA" & duration_hours > 120]
t[, `:=`(dep = as.numeric(as.POSIXct(departure_time, tz = "UTC")), arr = as.numeric(as.POSIXct(arrival_time, tz = "UTC")), id = .I,
         gear = fifelse(vessel_class == "drifting_longlines", "LL", "PS"))]
t[, year := year(as.POSIXct(arr, origin = "1970-01-01", tz = "UTC"))]; t <- t[year >= 2016]
g <- s[, .(ssvid, a, b)]; setkey(g, ssvid, a, b)
o <- foverlaps(t[, .(ssvid, dep, arr, id)], g, by.x = c("ssvid", "dep", "arr"), nomatch = NA)
o[is.na(a), `:=`(a = dep, b = dep)]
o[, `:=`(a = pmax(a, dep), b = pmin(b, arr))]; setorder(o, id, a)
o[, m := shift(cummax(b), fill = dep[1]), by = id]
sil <- rbind(o[a > m, .(id, from = m, to = a)], o[, .(from = max(b), to = arr[1]), by = id][to > from])
sil <- merge(sil[, h := (to - from) / 3600][h > 24], t[, .(id, ssvid, dep, arr, gear, year, duration_hours)], by = "id")
sil[, `:=`(day0 = (from - dep) / 86400, day1 = (arr - to) / 86400)]
per <- c(2015, 2019, 2022, 2026); sil[, prd := cut(year, per, labels = c("2016-19", "2020-22", "2023-26"))]; t[, prd := cut(year, per, labels = c("2016-19", "2020-22", "2023-26"))]
cat("\nsilences over 24 h\n")
x <- sil[, .(n = .N, med_days = median(h) / 24, start_first_2d = weighted.mean(day0 <= 2, h), end_last_2d = weighted.mean(day1 <= 2, h)), by = .(gear, prd)]
y <- t[, .(trips = .N), by = .(gear, prd)]; z <- merge(x, y, by = c("gear", "prd")); z[, per_trip := n / trips]; print(z[order(gear, prd)], digits = 2)
v <- merge(t[, .(d = sum(duration_hours), trips = .N), by = .(ssvid, gear, prd)], sil[, .(q = sum(h)), by = .(ssvid, gear, prd)], all.x = TRUE, by = c("ssvid", "gear", "prd"))
v[is.na(q), q := 0]; v[, sh := q / d]
cat("\nshare of trip time silent, by vessel (5+ trips)\n"); print(v[trips >= 5, .(vessels = .N, p10 = quantile(sh, .1), p50 = median(sh), p90 = quantile(sh, .9), over_half = mean(sh > .5)), by = .(gear, prd)][order(gear, prd)], digits = 2)
w <- dcast(v[gear == "LL" & trips >= 5], ssvid ~ prd, value.var = "sh"); setnames(w, c("ssvid", "p1", "p2", "p3")); w <- w[!is.na(p1) & !is.na(p3)]
cat("\nsame longliners in first and last period:", nrow(w), " silent share medians", round(median(w$p1), 2), round(median(w$p3), 2), " share that got worse", round(mean(w$p3 > w$p1), 2), "\n")
