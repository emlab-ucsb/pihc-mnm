# Are the silences (> 24 h without a GFW track) of US longliners the gaps GFW flags as likely disabling? By time since departure
suppressMessages(library(data.table)); options(width = 150)
num <- function(x) as.numeric(as.POSIXct(substr(as.character(x), 1, 19), tz = "UTC"))
g <- fread("analysis/decline_check/out/step2_segments.csv", colClasses = c(ssvid = "character"))[, .(ssvid, a = num(first_timestamp), b = num(last_timestamp))]
t <- fread("analysis/decline_check/out/step5_trips_all_fleets.csv", colClasses = c(ssvid = "character"))[flag == "USA" & vessel_class == "drifting_longlines"]
t[, `:=`(dep = num(departure_time), arr = num(arrival_time), id = .I)]
setkey(g, ssvid, a, b)
o <- foverlaps(t[, .(ssvid, dep, arr, id)], g, by.x = c("ssvid", "dep", "arr"), nomatch = NULL)
o[, `:=`(a = pmax(a, dep), b = pmin(b, arr))]; setorder(o, id, a); o[, m := shift(cummax(b), fill = dep[1]), by = id]
s <- rbind(o[a > m, .(id, ssvid, dep, from = m, to = a)], o[, .(ssvid = ssvid[1], dep = dep[1], from = max(b), to = arr[1]), by = id][to > from], use.names = TRUE)[to - from > 86400]
s[, sid := .I]
d <- fread("analysis/decline_check/out/step5_disabling.csv", colClasses = c(ssvid = "character"))[flag == "USA", .(ssvid, x = num(event_start), y = num(event_end), shore = start_distance_from_shore_km / 1.852)][!is.na(y)]
setkey(d, ssvid, x, y)
k <- foverlaps(s[, .(ssvid, from, to, sid)], d, by.x = c("ssvid", "from", "to"), nomatch = NULL)[, ov := pmin(y, to) - pmax(x, from)][ov > .5 * (to - from), .(shore = shore[1]), by = sid]
s[, flagged := sid %in% k$sid]
s[, `:=`(h = (to - from) / 3600, days = (from - dep) / 86400, year = year(as.POSIXct(from, origin = "1970-01-01", tz = "UTC")))]
s <- s[year >= 2017]; s[, `:=`(per = fifelse(year <= 2019, "2017-19", fifelse(year <= 2022, "2020-22", "2023-26")), when = cut(days, c(-Inf, .5, 1, 2, 4, 8, Inf), labels = c("<12h", "12-24h", "1-2d", "2-4d", "4-8d", ">8d")))]
r <- s[, .(silences = .N, silent_days = round(sum(h) / 24), flagged_n = mean(flagged), flagged_time = weighted.mean(flagged, h)), by = .(per, when)][order(per, when)]
r[, share_of_silent_time := silent_days / sum(silent_days), by = per]; print(r, digits = 2); fwrite(r, "analysis/decline_check/out/step8_match.csv")
print(s[, .(flagged_time = weighted.mean(flagged, h)), by = per], digits = 2)
