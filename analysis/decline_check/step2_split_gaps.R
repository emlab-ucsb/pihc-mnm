# Why is trip time missing from our positions? Splits each trip's hours, using GFW's v5 segments, into: no segment (no
# signal), segment not good_seg, removed by proto_non_overlapping_first_timestamp, and the rest (area, land, speed).
suppressMessages(library(data.table))
s <- fread("analysis/decline_check/out/step2_segments.csv", colClasses = c(ssvid = "character"))
for (v in c("first_timestamp", "last_timestamp", "pnoft")) s[, (v) := as.numeric(as.POSIXct(substr(as.character(get(v)), 1, 19), tz = "UTC"))]
for (v in c("good_seg", "good_seg2", "overlapping_and_short")) s[, (v) := tolower(as.character(get(v))) == "true"]
cat("segments", nrow(s), " pnoft empty", s[is.na(pnoft), .N], "\n")
t <- fread(cmd = "gzip -dc data/bq/trips.csv.gz", colClasses = c(ssvid = "character"))
t <- t[duration_hours > 120 & ssvid %in% s$ssvid]
t[, `:=`(dep = as.numeric(as.POSIXct(departure_time, tz = "UTC")), arr = as.numeric(as.POSIXct(arrival_time, tz = "UTC")))]
t[, `:=`(year = year(as.POSIXct(arrival_time, tz = "UTC")), id = .I, fleet = fifelse(flag == "USA", "US", "Non-US"),
         gear = fifelse(vessel_class == "drifting_longlines", "LL", "PS"))]
t <- t[year >= 2016]
print(t[, .N, by = .(fleet, gear)])
# share of the trip covered by the union of a set of segments
cover <- function(seg) {
  seg <- seg[a <= b]; setkey(seg, ssvid, a, b)
  o <- foverlaps(t[, .(ssvid, dep, arr, id)], seg, by.x = c("ssvid", "dep", "arr"), nomatch = NULL)
  o[, `:=`(a = pmax(a, dep), b = pmin(b, arr))]; setorder(o, id, a)
  o[, m := shift(cummax(b), fill = -Inf), by = id]
  o <- o[, .(h = sum(pmax(0, b - pmax(a, m))) / 3600), by = id]
  h <- numeric(nrow(t)); h[match(o$id, t$id)] <- o$h; h
}
t[, any := cover(s[, .(ssvid, a = first_timestamp, b = last_timestamp)])]
t[, good := cover(s[good_seg == TRUE, .(ssvid, a = first_timestamp, b = last_timestamp)])]
t[, clip := cover(s[good_seg == TRUE & !is.na(pnoft), .(ssvid, a = pmax(first_timestamp, pnoft), b = last_timestamp)])]
r <- t[, .(trips = .N, no_signal = 1 - sum(any) / sum(duration_hours), not_good = sum(any - good) / sum(duration_hours),
           pnoft = sum(good - clip) / sum(duration_hours), rest = sum(clip) / sum(duration_hours) - sum(coverage * duration_hours, na.rm = TRUE) / sum(duration_hours),
           ours = sum(coverage * duration_hours, na.rm = TRUE) / sum(duration_hours)), by = .(fleet, gear, year)][order(fleet, gear, year)]
print(r[, lapply(.SD, function(x) if (is.double(x)) round(x, 2) else x)], nrows = 100)
fwrite(r, "analysis/decline_check/out/step2_split_by_year.csv")
# reception: share of positions from satellites, positions per segment hour
s[, year := year(as.POSIXct(first_timestamp, origin = "1970-01-01", tz = "UTC"))]
s <- merge(s, unique(t[, .(ssvid, fleet, gear)], by = "ssvid"), by = "ssvid")
print(s[year >= 2016, .(sat_pos_k = round(sum(satellite_positions, na.rm = TRUE) / 1e3), terr_pos_k = round(sum(terrestrial_positions, na.rm = TRUE) / 1e3), vessels = uniqueN(ssvid)), by = .(fleet, gear, year)][order(fleet, gear, year)], nrows = 100)
