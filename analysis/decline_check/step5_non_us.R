# Check 6: cause of the missing time for ALL non-US purse seiners. Check 4: coverage of non-US longliners whose last
# fishing position is inside the US longline grounds (1-degree cells of the report). Trips > 5 days.
suppressMessages(library(data.table)); options(width = 170)
num <- function(x) as.numeric(as.POSIXct(substr(as.character(x), 1, 19), tz = "UTC"))
t <- fread("analysis/decline_check/out/step5_trips_all_fleets.csv", colClasses = c(ssvid = "character"))
cat("trips", nrow(t), "\n")
t[, `:=`(dep = num(departure_time), arr = num(arrival_time), id = .I, fleet = fifelse(flag %in% "USA", "US", "Non-US"),
         gear = fifelse(vessel_class == "drifting_longlines", "LL", "PS"), cov = fcoalesce(as.numeric(coverage), 0))]
t[, `:=`(year = year(as.POSIXct(arr, origin = "1970-01-01", tz = "UTC")),
         in_area = (departure_lon >= 130 | departure_lon <= -150) & (arrival_lon >= 130 | arrival_lon <= -150))]
s <- fread("analysis/decline_check/out/step2_segments.csv", colClasses = c(ssvid = "character"))
s[, `:=`(a = num(first_timestamp), b = num(last_timestamp), p = num(pnoft))]
cover <- function(t, seg) {
  seg <- seg[a <= b]; setkey(seg, ssvid, a, b)
  o <- foverlaps(t[, .(ssvid, dep, arr, id)], seg, by.x = c("ssvid", "dep", "arr"), nomatch = NULL)
  o[, `:=`(a = pmax(a, dep), b = pmin(b, arr))]; setorder(o, id, a); o[, m := shift(cummax(b), fill = -Inf), by = id]
  o <- o[, .(h = sum(pmax(0, b - pmax(a, m))) / 3600), by = id]; h <- numeric(nrow(t)); h[match(o$id, t$id)] <- o$h; h }
ps <- t[gear == "PS" & in_area %in% TRUE]
ps[, any := cover(ps, s[, .(ssvid, a, b)])]
ps[, kept := cover(ps, s[good_seg == TRUE, .(ssvid, a = pmax(a, p), b)])]
r <- ps[, .(trips = .N, no_signal = 1 - sum(any) / sum(duration_hours), filters = sum(any - kept) / sum(duration_hours),
            other = sum(kept) / sum(duration_hours) - sum(cov * duration_hours) / sum(duration_hours), ours = sum(cov * duration_hours) / sum(duration_hours)), by = .(fleet, year)][order(fleet, year)]
print(r, digits = 2); fwrite(r, "analysis/decline_check/out/step5_purse_seine_split.csv")
g <- fread(cmd = "gzip -dc data/bq/effort_grid_1deg_year_fleets.csv.gz"); cat("grid columns:", names(g), "\n"); print(unique(g$geartype)); 
