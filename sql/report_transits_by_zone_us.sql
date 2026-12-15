-- REPORT: US non-fishing presence (transits) by zone over the whole study area, by vessel, gear and zone
-- (pipeline 02, summary table of appendix A)
--
-- Same positions and trips as sql/report_transits_by_area_us.sql: US-flagged AIS positions NOT classified as
-- fishing (nnet_score = 0), not following an AIS gap longer than {gap_hours} h, inside a trip (GFW pipe v5
-- voyages, so time in port is excluded). Each position is assigned to the zones of the layers {layers} (EEZs,
-- American Samoa EEZ sectors, regions: US EEZs, other EEZs, high seas; one zone per layer, on a shared border the
-- smaller area_id) and to 'WCPFC' (the whole study area: every position of the table is inside the Convention
-- Area). Monuments and their buffer rings are in sql/report_transits_by_area_us.sql.
-- One row per vessel x vessel class x area: positions, hours, distance (nm), and the hours / distance of positions
-- moving faster than {transit_speed_knots} knots.
-- Parameters: {bq_project}, {bq_dataset}, {ais_messages_table}, {zones_table}, {layers}, {gap_hours},
-- {transit_speed_knots}, {min_trip_duration_minutes}, {max_trip_duration_days}
WITH
  pings AS (
    SELECT
      ssvid,
      seg_id,
      timestamp,
      lat,
      lon,
      hours,
      distance_nm,
      speed_knots,
      vessel_class
    FROM
      `{bq_project}.{bq_dataset}.{ais_messages_table}`
    WHERE
      flag = 'USA'
      AND nnet_score = 0
      AND hours <= {gap_hours}
  ),

  -- Trips (port to port) of these vessels, as in ocean-ghg sql/ais/voyage_info.sql (used by
  -- ocean-ghg-ct-ers): GFW pipe v5 voyages with confidence >= 3 at both ends, only vessel_ids with some
  -- broadcast identity (no "ghost" vessel_ids, which give overlapping trips), both ports resolved in
  -- named_anchorages, and durations between {min_trip_duration_minutes} min and {max_trip_duration_days} days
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
      v.vessel_id,
      v.trip_id,
      v.trip_start,
      v.trip_end,
      dep.label AS departure_port,
      dep.iso3 AS departure_iso3,
      arr.label AS arrival_port,
      arr.iso3 AS arrival_iso3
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

  -- Positions inside a trip (as in sql/report_transits_by_area_us.sql: the shortest trip if several overlap)
  in_trip AS (
    SELECT
      p.*
    FROM
      pings p
    JOIN
      trips t
    ON
      p.ssvid = t.ssvid
      AND p.timestamp > t.trip_start
      AND p.timestamp <= t.trip_end
    QUALIFY
      ROW_NUMBER() OVER (
        PARTITION BY p.ssvid, p.seg_id, p.timestamp
        ORDER BY TIMESTAMP_DIFF(t.trip_end, t.trip_start, SECOND)
      ) = 1
  ),

  areas AS (
    SELECT
      layer,
      area_id,
      geometry
    FROM
      `{bq_project}.{bq_dataset}.{zones_table}`
    WHERE
      layer IN ({layers})
  ),

  -- One zone per position and layer, plus the whole study area
  zoned AS (
    SELECT
      p.*,
      a.area_id
    FROM
      in_trip p
    JOIN
      areas a
    ON
      ST_COVERS(a.geometry, ST_GEOGPOINT(p.lon, p.lat))
    QUALIFY
      ROW_NUMBER() OVER (PARTITION BY p.ssvid, p.seg_id, p.timestamp, a.layer ORDER BY a.area_id) = 1
    UNION ALL
    SELECT
      p.*,
      'WCPFC' AS area_id
    FROM
      in_trip p
  )

SELECT
  ssvid,
  vessel_class,
  area_id,
  COUNT(*) AS pings,
  SUM(hours) AS hours,
  SUM(distance_nm) AS distance_nm,
  SUM(IF(speed_knots > {transit_speed_knots}, hours, 0)) AS hours_moving,
  SUM(IF(speed_knots > {transit_speed_knots}, distance_nm, 0)) AS distance_nm_moving
FROM
  zoned
GROUP BY
  ssvid,
  vessel_class,
  area_id
ORDER BY
  area_id,
  ssvid
