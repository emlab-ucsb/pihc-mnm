-- PIHCMNM TRIPS: one row per trip (port to port) of the vessels in the AIS positions table
--
-- Used for port use and pre-arrival effort (Q2 Pago Pago, Q3 other ports of the US purse seine fleet),
-- trip duration and distance (e.g. Hawaii longline trips, the 2025 reopening trips) and Q4. Effort by
-- area for each trip: sql/pihcmnm_trip_effort_by_area.sql. Design: notes/2026-11-24-next-steps.md.
--
-- Fleet: the vessels of the AIS positions table (drifting longliners and purse seiners of any flag with
-- positions in WCPFC), in the years they are in it (vessel-years with at least one position).
-- Trips: GFW pipe v5 voyages_c3. A voyage runs from the end of one port visit to the start of the next.
--   - both port visits with confidence >= 3, vessel ids with broadcast identity data (as in emLab's
--     ocean-ghg and ocean-ghg-ct-ers trip tables), both ends known (each vessel's first and last open
--     voyages are left out), durations between {min_trip_duration_minutes} min and {max_trip_duration_days} days
--   - overlapping the analysis period ({date_start} to {date_end}), in a year the vessel is in the fleet
--   - port names from named_anchorages. Unnamed anchorages are kept (port NULL), unlike the report
--     queries, so no port visit is lost.
-- Positions: each position is assigned to the trip that contains it (timestamp > departure and <= arrival).
--   If one MMSI has overlapping trips under several vessel_ids, the position goes to the shortest trip
--   (overlapping_trips counts the other trips; filter them out to count port visits once). Trips with no
--   positions are kept (pings = 0), so port visits are complete. Their position-based columns are NULL.
--
-- Columns:
--   vessel: flag, vessel_class, main_engine_power_kw, from the AIS table (first fleet year of the trip)
--   departure_* / arrival_*: time, port, iso3, anchorage_id, lat, lon, confidence
--   duration_hours; complete_in_period = departure and arrival inside the analysis period (positions only
--     exist inside it)
--   coverage = hours of the trip's positions / duration (< 1 when positions are missing: outside WCPFC,
--     dropped by the cleaning filters, AIS off)
--   gap_hours = hours of positions after an AIS gap > {gap_hours} h
--   Distance (km):
--     gfw_km = sum of GFW distances from the previous position (loses the stretches whose positions are not
--       in the table)
--     track_km, track_hours = recomputed between consecutive positions of the trip (straight line), so
--       missing stretches are bridged
--     bridges, bridged_hours, bridged_km = steps whose time exceeds the position's own GFW hours by more than
--       {bridge_min_hours} h (positions missing in between)
--     edge_bridged_hours = bridges with both ends near the eastern WCPFC boundary (east of 152W north of 4S,
--       east of 132W south of it): likely excursions outside WCPFC, where the straight line underestimates
--     port_out_km / port_out_hours = departure anchorage to the first position, port_in_km / port_in_hours =
--       last position to the arrival anchorage (NULL when the anchorage has no coordinates)
--     distance_km = best estimate: port legs + track_km, counting the bridged stretches as the larger of
--       their straight lines and bridged hours x the trip's own speed elsewhere
--     max_km_from_departure = farthest position from the departure anchorage
--   Fishing (nnet_score > {fishing_score_threshold}): fishing_pings, fishing_hours, fishing_days (UTC dates),
--     fishing_lat_mean (weighted by fishing hours), first_fishing_time, last_fishing_time and
--     last_fishing_lat / last_fishing_lon (the last fishing position before arrival)
--
-- One query, saved as a table by run_gfw_query_and_save_table() (r/functions.R).
-- Parameters: {date_start}, {date_end} (quoted dates), {bq_project}, {bq_dataset}, {ais_messages_table},
-- {min_trip_duration_minutes}, {max_trip_duration_days}, {fishing_score_threshold}, {gap_hours},
-- {bridge_min_hours}
WITH
  positions AS (
    SELECT
      ssvid,
      timestamp,
      lat,
      lon,
      hours,
      distance_nm,
      IFNULL(nnet_score > {fishing_score_threshold}, FALSE) AS is_fishing,
      flag,
      vessel_class,
      main_engine_power_kw
    FROM
      `{bq_project}.{bq_dataset}.{ais_messages_table}`
    WHERE
      DATE(timestamp) BETWEEN {date_start} AND {date_end}
  ),

  -- Vessel-years in the fleet (flag, class and engine power are single-valued per ssvid and year)
  fleet_years AS (
    SELECT
      ssvid,
      EXTRACT(YEAR FROM timestamp) AS year,
      ANY_VALUE(flag) AS flag,
      ANY_VALUE(vessel_class) AS vessel_class,
      ANY_VALUE(main_engine_power_kw) AS main_engine_power_kw
    FROM
      positions
    GROUP BY
      ssvid,
      year
  ),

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

  voyages AS (
    SELECT
      v.ssvid,
      v.vessel_id,
      v.trip_id,
      v.trip_start AS departure_time,
      v.trip_end AS arrival_time,
      v.trip_start_anchorage_id AS departure_anchorage_id,
      v.trip_end_anchorage_id AS arrival_anchorage_id,
      v.trip_start_confidence AS departure_confidence,
      v.trip_end_confidence AS arrival_confidence
    FROM
      `global-fishing-watch.pipe_ais_v5_published.voyages_c3` v
    JOIN
      reliable_vessel_ids
    USING
      (ssvid, vessel_id)
    WHERE
      v.ssvid IN (SELECT DISTINCT ssvid FROM fleet_years)
      AND v.trip_start IS NOT NULL
      AND v.trip_end IS NOT NULL
      AND v.trip_start_confidence >= 3
      AND v.trip_end_confidence >= 3
      AND TIMESTAMP_DIFF(v.trip_end, v.trip_start, MINUTE) >= {min_trip_duration_minutes}
      AND TIMESTAMP_DIFF(v.trip_end, v.trip_start, DAY) <= {max_trip_duration_days}
      AND v.trip_end >= TIMESTAMP({date_start})
      AND v.trip_start < TIMESTAMP_ADD(TIMESTAMP({date_end}), INTERVAL 1 DAY)
  ),

  -- Trips in a year the vessel is in the fleet, with the vessel data of the first such year
  trip_vessel AS (
    SELECT
      v.trip_id,
      ARRAY_AGG(
        STRUCT(f.flag, f.vessel_class, f.main_engine_power_kw) ORDER BY f.year LIMIT 1
      )[OFFSET(0)] AS vessel
    FROM
      voyages v
    JOIN
      fleet_years f
    ON
      v.ssvid = f.ssvid
      AND f.year BETWEEN EXTRACT(YEAR FROM v.departure_time) AND EXTRACT(YEAR FROM v.arrival_time)
    GROUP BY
      v.trip_id
  ),

  trips AS (
    SELECT
      v.*,
      tv.vessel.flag,
      tv.vessel.vessel_class,
      tv.vessel.main_engine_power_kw,
      dep.label AS departure_port,
      dep.iso3 AS departure_iso3,
      dep.lat AS departure_lat,
      dep.lon AS departure_lon,
      arr.label AS arrival_port,
      arr.iso3 AS arrival_iso3,
      arr.lat AS arrival_lat,
      arr.lon AS arrival_lon
    FROM
      voyages v
    JOIN
      trip_vessel tv
    USING (trip_id)
    LEFT JOIN
      `global-fishing-watch.anchorages.named_anchorages` dep
    ON
      v.departure_anchorage_id = dep.s2id
    LEFT JOIN
      `global-fishing-watch.anchorages.named_anchorages` arr
    ON
      v.arrival_anchorage_id = arr.s2id
  ),

  -- Other trips of the same MMSI overlapping in time (several vessel_ids)
  overlaps AS (
    SELECT
      a.trip_id,
      COUNT(b.trip_id) AS overlapping_trips
    FROM
      trips a
    JOIN
      trips b
    ON
      a.ssvid = b.ssvid
      AND a.trip_id != b.trip_id
      AND a.departure_time < b.arrival_time
      AND b.departure_time < a.arrival_time
    GROUP BY
      a.trip_id
  ),

  -- One row per trip and day inside the analysis period, so positions join trips on (ssvid, date)
  trip_days AS (
    SELECT
      t.trip_id,
      t.ssvid,
      t.departure_time,
      t.arrival_time,
      t.departure_lat,
      t.departure_lon,
      day
    FROM
      trips t,
      UNNEST(GENERATE_DATE_ARRAY(
        GREATEST(DATE(t.departure_time), DATE({date_start})),
        LEAST(DATE(t.arrival_time), DATE({date_end}))
      )) AS day
  ),

  with_trip AS (
    SELECT
      p.*,
      d.trip_id,
      d.departure_lat,
      d.departure_lon
    FROM
      positions p
    JOIN
      trip_days d
    ON
      p.ssvid = d.ssvid
      AND DATE(p.timestamp) = d.day
      AND p.timestamp > d.departure_time
      AND p.timestamp <= d.arrival_time
    QUALIFY
      ROW_NUMBER() OVER (
        PARTITION BY p.ssvid, p.timestamp
        ORDER BY TIMESTAMP_DIFF(d.arrival_time, d.departure_time, SECOND), d.trip_id
      ) = 1
  ),

  legs AS (
    SELECT
      *,
      TIMESTAMP_DIFF(timestamp, prev_timestamp, SECOND) / 3600 AS step_hours,
      ST_DISTANCE(ST_GEOGPOINT(lon, lat), ST_GEOGPOINT(prev_lon, prev_lat)) / 1000 AS step_km,
      IFNULL(TIMESTAMP_DIFF(timestamp, prev_timestamp, SECOND) / 3600 - hours > {bridge_min_hours}, FALSE)
        AS is_bridge
    FROM (
      SELECT
        *,
        LAG(timestamp) OVER w AS prev_timestamp,
        LAG(lat) OVER w AS prev_lat,
        LAG(lon) OVER w AS prev_lon
      FROM
        with_trip
      WINDOW w AS (PARTITION BY trip_id ORDER BY timestamp)
    )
  ),

  by_trip AS (
    SELECT
      trip_id,
      COUNT(*) AS pings,
      MIN(timestamp) AS first_ping,
      MAX(timestamp) AS last_ping,
      SUM(hours) AS position_hours,
      SUM(IF(hours > {gap_hours}, hours, 0)) AS gap_hours,
      SUM(distance_nm) * 1.852 AS gfw_km,
      IFNULL(SUM(step_km), 0) AS track_km,
      IFNULL(SUM(step_hours), 0) AS track_hours,
      COUNTIF(is_bridge) AS bridges,
      SUM(IF(is_bridge, step_hours, 0)) AS bridged_hours,
      SUM(IF(is_bridge, step_km, 0)) AS bridged_km,
      SUM(IF(
        is_bridge
        AND prev_lon < 0 AND lon < 0
        AND ((prev_lat >= -4 AND lat >= -4 AND prev_lon > -152 AND lon > -152)
             OR (prev_lat < -4 AND lat < -4 AND prev_lon > -132 AND lon > -132)),
        step_hours, 0)) AS edge_bridged_hours,
      MAX(ST_DISTANCE(ST_GEOGPOINT(lon, lat), ST_GEOGPOINT(departure_lon, departure_lat))) / 1000
        AS max_km_from_departure,
      COUNTIF(is_fishing) AS fishing_pings,
      SUM(IF(is_fishing, hours, 0)) AS fishing_hours,
      COUNT(DISTINCT IF(is_fishing, DATE(timestamp), NULL)) AS fishing_days,
      SAFE_DIVIDE(SUM(IF(is_fishing, hours * lat, 0)), SUM(IF(is_fishing, hours, 0))) AS fishing_lat_mean,
      MIN(IF(is_fishing, timestamp, NULL)) AS first_fishing_time,
      MAX(IF(is_fishing, timestamp, NULL)) AS last_fishing_time,
      ARRAY_AGG(STRUCT(lat, lon) ORDER BY IF(is_fishing, timestamp, NULL) DESC LIMIT 1)[OFFSET(0)]
        AS last_fishing_pos,
      ARRAY_AGG(STRUCT(lat, lon) ORDER BY timestamp LIMIT 1)[OFFSET(0)] AS first_pos,
      ARRAY_AGG(STRUCT(lat, lon) ORDER BY timestamp DESC LIMIT 1)[OFFSET(0)] AS last_pos
    FROM
      legs
    GROUP BY
      trip_id
  ),

  joined AS (
    SELECT
      t.*,
      IFNULL(o.overlapping_trips, 0) AS overlapping_trips,
      b.* EXCEPT (trip_id),
      TIMESTAMP_DIFF(b.first_ping, t.departure_time, SECOND) / 3600 AS port_out_hours,
      ST_DISTANCE(ST_GEOGPOINT(t.departure_lon, t.departure_lat), ST_GEOGPOINT(b.first_pos.lon, b.first_pos.lat))
        / 1000 AS port_out_km,
      TIMESTAMP_DIFF(t.arrival_time, b.last_ping, SECOND) / 3600 AS port_in_hours,
      ST_DISTANCE(ST_GEOGPOINT(t.arrival_lon, t.arrival_lat), ST_GEOGPOINT(b.last_pos.lon, b.last_pos.lat))
        / 1000 AS port_in_km
    FROM
      trips t
    LEFT JOIN
      overlaps o
    USING (trip_id)
    LEFT JOIN
      by_trip b
    USING (trip_id)
  )

SELECT
  trip_id,
  ssvid,
  vessel_id,
  flag,
  vessel_class,
  main_engine_power_kw,
  departure_time,
  departure_port,
  departure_iso3,
  departure_anchorage_id,
  departure_lat,
  departure_lon,
  departure_confidence,
  arrival_time,
  arrival_port,
  arrival_iso3,
  arrival_anchorage_id,
  arrival_lat,
  arrival_lon,
  arrival_confidence,
  TIMESTAMP_DIFF(arrival_time, departure_time, SECOND) / 3600 AS duration_hours,
  departure_time >= TIMESTAMP({date_start})
    AND arrival_time < TIMESTAMP_ADD(TIMESTAMP({date_end}), INTERVAL 1 DAY) AS complete_in_period,
  overlapping_trips,
  IFNULL(pings, 0) AS pings,
  first_ping,
  last_ping,
  SAFE_DIVIDE(position_hours, TIMESTAMP_DIFF(arrival_time, departure_time, SECOND) / 3600) AS coverage,
  gap_hours,
  gfw_km,
  track_km,
  track_hours,
  bridges,
  bridged_hours,
  bridged_km,
  edge_bridged_hours,
  port_out_km,
  port_out_hours,
  port_in_km,
  port_in_hours,
  IF(
    pings IS NULL,
    NULL,
    IFNULL(port_out_km, 0) + IFNULL(port_in_km, 0) + track_km - bridged_km
      + GREATEST(
          bridged_km,
          bridged_hours * IFNULL(SAFE_DIVIDE(track_km - bridged_km, track_hours - bridged_hours), 0)
        )
  ) AS distance_km,
  max_km_from_departure,
  fishing_pings,
  fishing_hours,
  fishing_days,
  fishing_lat_mean,
  first_fishing_time,
  last_fishing_time,
  IF(fishing_pings > 0, last_fishing_pos.lat, NULL) AS last_fishing_lat,
  IF(fishing_pings > 0, last_fishing_pos.lon, NULL) AS last_fishing_lon
FROM
  joined
