# Step 1b of notes/2026-12-17-pago-pago-coverage-check.md: coordinates of both ends of every long gap (> 24 h)
# in our own positions table (emlab-gcp.pihc_mnm.positions, clipped to WCPFC) for the 2022-2026 US purse seine trips
# arriving at Pago Pago, plus the first and last position of each trip. Writes the SQL; run it with a dry run first:
#   bq query --use_legacy_sql=false --dry_run < analysis/coverage_check/out/step1b_gap_ends.sql
library(dplyr)
store <- file.path(Sys.getenv("PIHC_PROJ_DIR"), "data/_targets/02_report")
tr <- targets::tar_read(q2_arrivals, store = store) |>
  filter(is_visit, gear == "Tuna purse seine", fleet == "US", year >= 2022)
ts <- function(x) format(as.POSIXct(x, tz = "UTC"), "%Y-%m-%d %H:%M:%S", tz = "UTC")
# one constant filter per trip, so BigQuery prunes partitions (dates) and clusters (ssvid)
win <- sprintf("(ssvid = '%s' AND timestamp > TIMESTAMP('%s') AND timestamp <= TIMESTAMP('%s') AND DATE(timestamp) BETWEEN '%s' AND '%s')",
               tr$ssvid, ts(tr$departure_time), ts(tr$arrival_time),
               as.Date(tr$departure_time), as.Date(tr$arrival_time))
trips_sql <- paste(sprintf("SELECT '%s' AS trip_id, '%s' AS ssvid, TIMESTAMP('%s') AS dep, TIMESTAMP('%s') AS arr",
                           tr$trip_id, tr$ssvid, ts(tr$departure_time), ts(tr$arrival_time)), collapse = "\n  UNION ALL ")
sql <- sprintf("
WITH trips AS (
  %s
),
p AS (
  SELECT ssvid, timestamp, lat, lon
  FROM `emlab-gcp.pihc_mnm.positions`
  WHERE %s
),
pt AS (
  SELECT t.trip_id, p.*, LAG(p.timestamp) OVER w AS prev_ts, LAG(p.lat) OVER w AS prev_lat, LAG(p.lon) OVER w AS prev_lon,
    ROW_NUMBER() OVER w AS i, COUNT(*) OVER (PARTITION BY t.trip_id) AS n
  FROM p JOIN trips t ON p.ssvid = t.ssvid AND p.timestamp > t.dep AND p.timestamp <= t.arr
  WINDOW w AS (PARTITION BY t.trip_id ORDER BY p.timestamp)
)
SELECT trip_id, 'gap' AS kind, prev_ts AS t0, timestamp AS t1, prev_lat AS lat0, prev_lon AS lon0, lat AS lat1, lon AS lon1,
  TIMESTAMP_DIFF(timestamp, prev_ts, MINUTE) / 60 AS hours
FROM pt WHERE TIMESTAMP_DIFF(timestamp, prev_ts, MINUTE) > 24 * 60
UNION ALL
SELECT trip_id, IF(i = 1, 'first', 'last'), timestamp, timestamp, lat, lon, lat, lon, 0
FROM pt WHERE i = 1 OR i = n
", trips_sql, paste(win, collapse = "\n     OR "))
writeLines(sql, "analysis/coverage_check/out/step1b_gap_ends.sql")
cat(nrow(tr), "trips\n")
