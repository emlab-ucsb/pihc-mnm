# Do US longliners go silent more near or inside the monuments? Silences of >= 24 h between our positions, inside trips > 5 d
suppressMessages({library(data.table); library(ggplot2)}); options(width = 170)
num <- function(x) as.numeric(as.POSIXct(substr(as.character(x), 1, 19), tz = "UTC"))
s <- fread("analysis/decline_check/out/step9_silence_ends_us.csv", colClasses = c(ssvid = "character"))
s[, `:=`(a = num(t0), b = num(t1))][, mid := (a + b) / 2]
t <- fread("analysis/decline_check/out/step5_trips_all_fleets.csv", colClasses = c(ssvid = "character"))[flag == "USA"]
t[, `:=`(dep = num(departure_time), arr = num(arrival_time), gear = fifelse(vessel_class == "drifting_longlines", "LL", "PS"))]
s <- t[, .(ssvid, dep, arr, gear)][s, on = .(ssvid, dep <= mid, arr >= mid), nomatch = NULL, mult = "first", .(ssvid, gear, a, b, lat0, lon0, lat1, lon1, fishing0, mon0, mon1, buf0, buf1, eez0)]
s[, `:=`(year = year(as.POSIXct(a, origin = "1970-01-01", tz = "UTC")), h = (b - a) / 3600)]
per <- function(y) fifelse(y <= 2019, "2016-19", fifelse(y <= 2022, "2020-22", "2023-26")); s <- s[year >= 2016][, p := per(year)]
z <- function(m, b, e) fcase(m != "", "inside monument", grepl("buf10$|buf25$|buf50$", b), "0-50 km outside", e == "EEZ-HI", "rest of Hawaii EEZ", e == "EEZ-AS", "rest of Am. Samoa EEZ", default = "elsewhere")
for (v in c("mon0", "mon1", "buf0", "buf1", "eez0")) s[is.na(get(v)), (v) := ""]
s[, zone := z(mon0, buf0, eez0)]
e <- fread("data/bq/effort_by_area_us.csv"); e[, `:=`(year = year(as.Date(month)), gear = fifelse(vessel_class == "drifting_longlines", "LL", "PS"))]; e <- e[year >= 2016][, p := per(year)]
w <- dcast(e[, .(h = sum(hours)), by = .(gear, p, k = fcase(layer == "monument", "mon", layer == "buffer", "buf", area_id == "EEZ-HI", "HI", area_id == "EEZ-AS", "AS", layer == "total", "tot", default = "x"))], gear + p ~ k, value.var = "h", fill = 0)
cat("silences in trips:", nrow(s), "\nstarts by zone and period, longline (hours at sea from effort_by_area_us)\n")
c1 <- s[, .(starts = .N, silent_days = round(sum(h) / 24)), by = .(gear, p, zone)]
m <- e[layer == "monument", .(h = sum(hours)), by = .(gear, p)][, zone := "inside monument"]; b <- e[layer == "buffer", .(h = sum(hours)), by = .(gear, p)][, zone := "0-50 km outside"]; tt <- e[layer == "total", .(h = sum(hours)), by = .(gear, p)][, zone := "all"]
x <- rbind(c1, s[, .(zone = "all", starts = .N, silent_days = round(sum(h) / 24)), by = .(gear, p)], use.names = TRUE); x <- merge(x, rbind(m, b, tt), by = c("gear", "p", "zone"), all.x = TRUE); x[, per_1000h := 1000 * starts / h]
print(x[order(gear, zone, p)], digits = 2, nrows = 80); fwrite(x, "analysis/decline_check/out/step9_starts_by_zone.csv")
cat("\nlongline silences touching a monument (start or end inside)\n"); print(s[gear == "LL", .(n = .N, start_in = sum(mon0 != ""), end_in = sum(mon1 != ""), both_in = sum(mon0 != "" & mon1 != ""), start_or_end_within_50km = sum(mon0 != "" | mon1 != "" | buf0 != "" | buf1 != "")), by = p][order(p)])
# spatial distribution of detected fishing: well-covered trips vs the rest
te <- fread(cmd = "gzip -dc data/bq/trip_effort_by_area.csv.gz"); tr <- fread(cmd = "gzip -dc data/bq/trips.csv.gz", colClasses = c(ssvid = "character"))[flag == "USA" & vessel_class == "drifting_longlines" & duration_hours > 120]
te <- merge(te, tr[, .(trip_id, year = year(arrival_time), good = fcoalesce(as.numeric(coverage), 0) >= .8, port = departure_iso3)], by = "trip_id")[year >= 2016][, p := per(year)]
te[, area := fcase(layer == "monument", "monuments", layer == "buffer", "0-50 km outside", layer == "eez" & area_id == "EEZ-HI", "Hawaii EEZ", layer == "eez" & area_id == "EEZ-AS", "Am. Samoa EEZ", area_id == "REGION-HS", "high seas", default = NA)]
f <- te[!is.na(area), .(h = sum(fishing_hours)), by = .(p, good, area)]; n <- te[layer == "eez" | area_id %in% c("REGION-HS", "REGION-OTHER"), .(tot = sum(fishing_hours)), by = .(p, good)]
f <- merge(f, n, by = c("p", "good"))[, pct := 100 * h / tot]; cat("\n% of detected longline fishing hours by area, trips from sample B\n"); print(dcast(f, area ~ p + good, value.var = "pct"), digits = 2)
fwrite(f, "analysis/decline_check/out/step9_share_by_area_good_vs_rest.csv")
d <- rbind(s[gear == "LL", .(p, lon = lon0, lat = lat0, w = h, k = "Signal lost")], s[gear == "LL", .(p, lon = lon1, lat = lat1, w = h, k = "Signal back")])[, lon := fifelse(lon < 0, lon + 360, lon)]
d <- d[, .(n = .N), by = .(p, k, lon = floor(lon) + .5, lat = floor(lat) + .5)]
ggplot(d, aes(lon, lat, fill = n)) + geom_tile() + facet_grid(factor(k, c("Signal lost", "Signal back")) ~ p) + coord_quickmap(xlim = c(170, 225), ylim = c(-30, 42)) + scale_fill_viridis_c(trans = "log10") + labs(x = "Longitude (0-360)", y = "Latitude", fill = "Silences\n(24 h or more)") + theme_minimal()
ggsave("notes/2026-12-22-silences-map.png", width = 10, height = 8, dpi = 130)
cat("\nlongline silences starting inside a monument\n"); print(s[gear == "LL" & mon0 != "", .(n = .N, vessels = uniqueN(ssvid), top_vessel = max(table(ssvid)), median_days = median(h) / 24, fishing_at_start = sum(fishing0 > .5, na.rm = TRUE)), by = .(p, mon0)][order(p)])
set.seed(1); i <- s[gear == "LL" & p != "2016-19"]
cat("Poisson 95% interval for expected starts inside, 2020-22 and 2023-26:", qpois(c(.025, .975), 1.77 * 4.286), qpois(c(.025, .975), 2.36 * 4.908), "\n")
# monument fishing on well-covered trips vs the rest, open and closed apart; bootstrap by trip
tr2 <- tr[, .(trip_id, ssvid, year = year(arrival_time), good = fcoalesce(as.numeric(coverage), 0) >= .8, fish = fcoalesce(as.numeric(fishing_hours), 0))][year >= 2016][, p := per(year)]
q <- te[layer == "monument", .(open = sum(fishing_hours[area_status %in% "open"]), closed = sum(fishing_hours[!area_status %in% "open"])), by = trip_id]
tr2 <- merge(tr2, q, by = "trip_id", all.x = TRUE); setnafill(tr2, fill = 0, cols = c("open", "closed"))
cat("\nmonument fishing by trip coverage\n"); print(tr2[, .(trips = .N, fish = round(sum(fish)), open_h = sum(open), open_trips = sum(open > 0), closed_h = sum(closed), closed_trips = sum(closed > 0), closed_vessels = uniqueN(ssvid[closed > 0]), closed_pct_fishing = 100 * sum(closed) / sum(fish)), by = .(p, good)][order(p, good)], digits = 3)
set.seed(1); bt <- function(g) { x <- tr2[good == g]; quantile(replicate(2000, { i <- sample.int(nrow(x), replace = TRUE); 100 * sum(x$closed[i]) / sum(x$fish[i]) }), c(.025, .975)) }
cat("closed-area % of fishing, 2016-26: well covered", tr2[good == TRUE, 100 * sum(closed) / sum(fish)], bt(TRUE), " rest", tr2[good == FALSE, 100 * sum(closed) / sum(fish)], bt(FALSE), "\n")
