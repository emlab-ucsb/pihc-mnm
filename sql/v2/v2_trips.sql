-- V2 TRIPS: the rows of pihcmnm_trips, from v2_trips_base, v2_fleet_years and v2_positions (layer 2)
--
-- Same rows, columns and rules as sql/pihcmnm_trips.sql (see its header for every column), but the voyages come from
-- v2_trips_base (fleet vessels), the fleet years from v2_fleet_years and the position-to-trip match from v2_positions
-- (trip_key = FARM_FINGERPRINT(trip_id)), instead of reading voyages_c3 and the positions table again. Distance, gap and fishing columns use the
-- same formulas (legs, by_trip, joined and the final SELECT are copied unchanged).
-- No position shares its ssvid and timestamp with another (v2_positions.n_same_key = 1 for all 950,880,622, checked
-- 2026-12-15), so the trips query's one-position-per-ssvid-and-timestamp rule needs no step here.
--
-- Parameters: {bq_project}, {bq_dataset}, {trips_base_table}, {fleet_years_table}, {positions_table},
-- {date_start}, {date_end} (quoted dates), {fishing_score_threshold}, {gap_hours}, {bridge_min_hours}
WITH
  fleet_years AS (
    SELECT
      ssvid,
      year,
      flag,
      vessel_class,
      main_engine_power_kw
    FROM
      `{bq_project}.{bq_dataset}.{fleet_years_table}`
  ),

  voyages AS (
    SELECT
      ssvid,
      vessel_id,
      trip_id,
      departure_time,
      arrival_time,
      departure_anchorage_id,
      arrival_anchorage_id,
      departure_confidence,
      arrival_confidence,
      departure_port,
      departure_iso3,
      departure_lat,
      departure_lon,
      arrival_port,
      arrival_iso3,
      arrival_lat,
      arrival_lon
    FROM
      `{bq_project}.{bq_dataset}.{trips_base_table}`
    WHERE
      in_fleet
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
      FARM_FINGERPRINT(v.trip_id) AS trip_key,
      tv.vessel.flag,
      tv.vessel.vessel_class,
      tv.vessel.main_engine_power_kw
    FROM
      voyages v
    JOIN
      trip_vessel tv
    USING (trip_id)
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

  -- Positions with their trip (v2_positions.trip_id)
  with_trip AS (
    SELECT
      p.ssvid,
      p.timestamp,
      p.lat,
      p.lon,
      p.hours,
      p.distance_nm,
      IFNULL(p.nnet_score > {fishing_score_threshold}, FALSE) AS is_fishing,
      t.trip_id,
      t.departure_lat,
      t.departure_lon
    FROM
      `{bq_project}.{bq_dataset}.{positions_table}` p
    JOIN
      trips t
    ON
      p.trip_key = t.trip_key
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
