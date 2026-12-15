-- V2 TRANSITS BY AREA, US (download transits_by_area_us.csv): US non-fishing presence inside the monuments and their
-- buffer rings, by vessel, area and trip (layer 3; replaces sql/report_transits_by_area_us.sql)
--
-- Same rows and columns as sql/report_transits_by_area_us.sql (see its header), from v2_positions: US-flagged positions
-- with nnet_score = 0 and hours <= {gap_hours}, inside a monument area or buffer ring (one area per position: the
-- smaller area_id of v2_positions.monument_area_id and buffer_area_id, as that query's single join on both layers),
-- inside a trip with both ports in the named_anchorages view (v2_positions.trip_key_named, shortest trip), the vessel
-- class from v2_fleet_years. Identity of the trip's departure year: ties broken by vessel_id (GFW has ties).
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {trips_base_table}, {fleet_years_table}, {gap_hours},
-- {transit_speed_knots}
WITH
  inside AS (
    SELECT
      p.ssvid,
      p.timestamp,
      p.hours,
      p.distance_nm,
      p.speed_knots,
      f.vessel_class,
      IF(p.monument_area_id IS NOT NULL AND p.buffer_area_id IS NOT NULL,
         LEAST(p.monument_area_id, p.buffer_area_id), COALESCE(p.monument_area_id, p.buffer_area_id)) AS area_id,
      p.trip_key_named
    FROM
      `{bq_project}.{bq_dataset}.{positions_table}` p
    JOIN
      `{bq_project}.{bq_dataset}.{fleet_years_table}` f
    ON
      p.ssvid = f.ssvid
      AND EXTRACT(YEAR FROM p.timestamp) = f.year
    WHERE
      p.flag = 'USA'
      AND p.nnet_score = 0
      AND p.hours <= {gap_hours}
      AND (p.monument_area_id IS NOT NULL OR p.buffer_area_id IS NOT NULL)
      AND p.trip_key_named IS NOT NULL
  ),

  with_trip AS (
    SELECT
      i.*,
      t.vessel_id,
      t.trip_id,
      t.departure_time AS trip_start,
      t.arrival_time AS trip_end,
      t.departure_port,
      t.departure_iso3,
      t.arrival_port,
      t.arrival_iso3
    FROM
      inside i
    JOIN
      (SELECT *, FARM_FINGERPRINT(trip_id) AS k FROM `{bq_project}.{bq_dataset}.{trips_base_table}`) t
    ON
      i.trip_key_named = t.k
  ),

  by_trip AS (
    SELECT
      ssvid,
      area_id,
      trip_id,
      ANY_VALUE(vessel_id) AS vessel_id,
      ANY_VALUE(vessel_class) AS vessel_class,
      MIN(timestamp) AS first_ping,
      MAX(timestamp) AS last_ping,
      COUNT(*) AS pings,
      SUM(hours) AS hours,
      SUM(distance_nm) AS distance_nm,
      SUM(IF(speed_knots > {transit_speed_knots}, hours, 0)) AS hours_moving,
      SUM(IF(speed_knots > {transit_speed_knots}, distance_nm, 0)) AS distance_nm_moving,
      ANY_VALUE(trip_start) AS departure_time,
      ANY_VALUE(trip_end) AS arrival_time,
      ANY_VALUE(departure_port) AS departure_port,
      ANY_VALUE(departure_iso3) AS departure_iso3,
      ANY_VALUE(arrival_port) AS arrival_port,
      ANY_VALUE(arrival_iso3) AS arrival_iso3
    FROM
      with_trip
    GROUP BY
      ssvid,
      area_id,
      trip_id
  ),

  identity AS (
    SELECT
      ssvid,
      year,
      ARRAY_AGG(STRUCT(self_reported_shipname AS shipname, self_reported_callsign AS callsign,
                       self_reported_imo AS imo) ORDER BY positions DESC, vessel_id LIMIT 1)[OFFSET(0)] AS id
    FROM
      `global-fishing-watch.pipe_ais_identity_v5_partners_published.product_vessel_info_summary`
    WHERE
      ssvid IN (SELECT DISTINCT ssvid FROM by_trip)
    GROUP BY
      ssvid,
      year
  )

SELECT
  t.area_id,
  t.ssvid,
  t.vessel_id,
  i.id.shipname AS shipname,
  i.id.callsign AS callsign,
  i.id.imo AS imo,
  t.vessel_class,
  t.first_ping,
  t.last_ping,
  t.pings,
  t.hours,
  t.distance_nm,
  t.hours_moving,
  t.distance_nm_moving,
  t.trip_id,
  t.departure_time,
  t.departure_port,
  t.departure_iso3,
  t.arrival_time,
  t.arrival_port,
  t.arrival_iso3
FROM
  by_trip t
LEFT JOIN
  identity i
ON
  t.ssvid = i.ssvid
  AND EXTRACT(YEAR FROM t.departure_time) = i.year
ORDER BY
  t.area_id,
  t.first_ping,
  t.ssvid
