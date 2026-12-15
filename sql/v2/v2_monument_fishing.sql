-- V2 MONUMENT FISHING: US fishing inside the monument areas, by vessel, area, trip and closure status (layer 2)
--
-- Same rows and columns as sql/report_monument_fishing_us.sql (see its header), from v2_positions: US-flagged
-- positions with nnet_score > {fishing_score_threshold} inside a monument area (v2_positions.monument_area_id: the
-- same ST_COVERS match and smaller-area_id rule), the trip from v2_positions.trip_key_named (the trips with both ports
-- in the named_anchorages view, shortest first, as that query) and v2_trips_base (ports from the named_anchorages
-- view), the vessel class from v2_fleet_years. Positions with no trip: grouped by the vessel's Honolulu month.
-- Public identifiers (name, callsign, IMO): GFW pipe v5 vessel identity of the year of the first fishing position.
-- Kept as a table: the closed-area pings and the public comment trip table read it (no R round trip).
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {trips_base_table}, {fleet_years_table},
-- {fishing_score_threshold}, {reopening_start}, {reopening_end}, {pmnm_expansion_closed}
WITH
  inside AS (
    SELECT
      p.ssvid,
      p.timestamp,
      p.hours,
      f.vessel_class,
      p.monument_area_id AS area_id,
      p.trip_key_named,
      DATE(p.timestamp, 'Pacific/Honolulu') AS local_date,
      CASE
        WHEN p.monument_area_id LIKE 'PIHMNM-%-expansion'
             AND DATE(p.timestamp, 'Pacific/Honolulu') BETWEEN '{reopening_start}' AND '{reopening_end}'
          THEN 'open'
        WHEN p.monument_area_id = 'PMNM-PM-expansion'
             AND DATE(p.timestamp, 'Pacific/Honolulu') < '{pmnm_expansion_closed}'
          THEN 'open'
        ELSE 'closed'
      END AS area_status
    FROM
      `{bq_project}.{bq_dataset}.{positions_table}` p
    JOIN
      `{bq_project}.{bq_dataset}.{fleet_years_table}` f
    ON
      p.ssvid = f.ssvid
      AND EXTRACT(YEAR FROM p.timestamp) = f.year
    WHERE
      p.flag = 'USA'
      AND p.monument_area_id IS NOT NULL
      AND IFNULL(p.nnet_score > {fishing_score_threshold}, FALSE)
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
      t.arrival_iso3,
      COALESCE(t.trip_id, CONCAT('no_trip_', FORMAT_DATE('%Y-%m', i.local_date))) AS trip_key
    FROM
      inside i
    LEFT JOIN
      (SELECT *, FARM_FINGERPRINT(trip_id) AS k FROM `{bq_project}.{bq_dataset}.{trips_base_table}`) t
    ON
      i.trip_key_named = t.k
  ),

  by_trip AS (
    SELECT
      ssvid,
      area_id,
      area_status,
      trip_key,
      ANY_VALUE(trip_id) AS trip_id,
      ANY_VALUE(vessel_id) AS vessel_id,
      ANY_VALUE(vessel_class) AS vessel_class,
      MIN(timestamp) AS first_fishing_ping,
      MAX(timestamp) AS last_fishing_ping,
      TIMESTAMP_DIFF(MAX(timestamp), MIN(timestamp), SECOND) / 3600 AS span_hours,
      COUNT(DISTINCT local_date) AS fishing_days,
      COUNT(*) AS fishing_pings,
      SUM(hours) AS fishing_hours,
      ANY_VALUE(trip_start) AS departure_time,
      ANY_VALUE(departure_port) AS departure_port,
      ANY_VALUE(departure_iso3) AS departure_iso3,
      ANY_VALUE(trip_end) AS arrival_time,
      ANY_VALUE(arrival_port) AS arrival_port,
      ANY_VALUE(arrival_iso3) AS arrival_iso3
    FROM
      with_trip
    GROUP BY
      ssvid,
      area_id,
      area_status,
      trip_key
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
      ssvid IN (SELECT DISTINCT ssvid FROM inside)
    GROUP BY
      ssvid,
      year
  )

SELECT
  t.area_id,
  t.area_status,
  t.ssvid,
  t.vessel_id,
  i.id.shipname AS shipname,
  i.id.callsign AS callsign,
  i.id.imo AS imo,
  t.vessel_class,
  t.first_fishing_ping,
  t.last_fishing_ping,
  t.span_hours,
  t.fishing_days,
  t.fishing_pings,
  t.fishing_hours,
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
  AND EXTRACT(YEAR FROM t.first_fishing_ping) = i.year
