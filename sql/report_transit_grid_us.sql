-- REPORT: US non-fishing hours per 0.1 deg cell around each monument unit, for the transit maps
-- (pipeline 02)
--
-- Same positions as sql/report_transits_by_area_us.sql (US, nnet_score = 0, hours <= {gap_hours}, inside
-- a trip so time in port is excluded), within the map extent of any monument unit ({extents_sql}, built
-- in R from the figure extents), per 0.1 deg cell (lower-left corner, rounded as in
-- sql/pihcmnm_effort_grid.sql) x year. vessels = distinct MMSIs in that row (not additive across rows).
-- Parameters: {bq_project}, {bq_dataset}, {ais_messages_table}, {gap_hours}, {transit_speed_knots},
-- {pixel_size}, {extents_sql}, {min_trip_duration_minutes}, {max_trip_duration_days}
CREATE TEMP FUNCTION
  pixel_size() AS ({pixel_size});

WITH
  extents AS (
    SELECT * FROM UNNEST({extents_sql})
  ),

  pings AS (
    SELECT
      ssvid,
      seg_id,
      timestamp,
      lat,
      lon,
      hours,
      speed_knots
    FROM
      `{bq_project}.{bq_dataset}.{ais_messages_table}` m
    WHERE
      flag = 'USA'
      AND nnet_score = 0
      AND hours <= {gap_hours}
      AND EXISTS (
        SELECT 1 FROM extents e
        WHERE m.lon BETWEEN e.xmin AND e.xmax AND m.lat BETWEEN e.ymin AND e.ymax
      )
  ),

  -- Trips (port to port), as in sql/report_transits_by_area_us.sql
  reliable_vessel_ids AS (
    SELECT
      ssvid,
      vessel_id
    FROM
      `global-fishing-watch.pipe_ais_v5_published.vessel_info`
    WHERE
      COALESCE(shipname.count, callsign.count, imo.count, n_shipname.count, n_callsign.count,
               n_imo.count, length.count, width.count) IS NOT NULL
  ),

  trips AS (
    SELECT
      v.ssvid,
      v.trip_start,
      v.trip_end
    FROM
      `global-fishing-watch.pipe_ais_v5_published.voyages_c3` v
    JOIN
      reliable_vessel_ids
    USING
      (ssvid, vessel_id)
    JOIN
      `global-fishing-watch.anchorages.named_anchorages` dep
    ON
      v.trip_start_anchorage_id = dep.s2id
    JOIN
      `global-fishing-watch.anchorages.named_anchorages` arr
    ON
      v.trip_end_anchorage_id = arr.s2id
    WHERE
      v.ssvid IN (SELECT DISTINCT ssvid FROM pings)
      AND v.trip_start_confidence >= 3
      AND v.trip_end_confidence >= 3
      AND TIMESTAMP_DIFF(v.trip_end, v.trip_start, MINUTE) >= {min_trip_duration_minutes}
      AND TIMESTAMP_DIFF(v.trip_end, v.trip_start, DAY) <= {max_trip_duration_days}
  ),

  -- Positions inside a trip (each position once, even if trips of several vessel_ids overlap)
  in_trip AS (
    SELECT
      p.*
    FROM
      pings p
    WHERE
      EXISTS (
        SELECT 1 FROM trips t
        WHERE t.ssvid = p.ssvid AND p.timestamp > t.trip_start AND p.timestamp <= t.trip_end
      )
  )

SELECT
  EXTRACT(YEAR FROM timestamp) AS year,
  ROUND(FLOOR(ROUND(lon / pixel_size(), 6)) * pixel_size(), 6) AS lon_bin,
  ROUND(FLOOR(ROUND(lat / pixel_size(), 6)) * pixel_size(), 6) AS lat_bin,
  COUNT(*) AS pings,
  SUM(hours) AS hours,
  SUM(IF(speed_knots > {transit_speed_knots}, hours, 0)) AS hours_moving,
  COUNT(DISTINCT ssvid) AS vessels
FROM
  in_trip
GROUP BY
  year,
  lon_bin,
  lat_bin
