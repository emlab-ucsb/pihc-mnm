-- PIHCMNM TRIP EFFORT BY AREA: hours, fishing hours and distance per trip and analysis area
--
-- One row per trip x area, for the trips of the trips table with positions (sql/pihcmnm_trips.sql).
-- E.g. where vessels fished before arriving at a port (Q2, Q3), whether a trip fished in the Johnston
-- band during the 2025 reopening (first / last fishing time in the area), or near Papahānaumokuākea (Q4).
--
-- Positions are assigned to trips exactly as in the trips table (timestamp > departure and <= arrival,
-- the shortest trip when one MMSI has overlapping trips), so the rows of a trip add up to its totals
-- within one layer.
-- Areas: every analysis area a position falls in (ST_COVERS on the zones table: monument, buffer, eez,
-- as_sector, region layers). Region: REGION-US, REGION-HS, or REGION-OTHER when in neither (all positions
-- are inside WCPFC), so the region rows of a trip add up to the whole trip. Areas never overlap within a
-- layer; a position exactly on a shared border counts in the area with the smaller area_id.
-- Only add up within one layer.
--
-- Split of each trip x area by:
--   area_status (monument areas only, NULL elsewhere): the area's status at the moment of the position, as
--     in the report's monument fishing tables. Open = PIHMNM 50-200 nm bands during the 2025 reopening
--     ({reopening_start} to {reopening_end}, Honolulu dates) and the 2016 Papahānaumokuākea expansion before
--     its proclamation ({pmnm_expansion_closed}). Closed = everything else (PIHMNM cores, Rose Atoll, the
--     2006 Papahānaumokuākea monument, the bands outside the reopening).
--   in_reopening (all areas): the position's Honolulu date is within the 2025 reopening.
--
-- Per row: pings, hours (presence), distance_km (GFW distance from the previous position), fishing_pings,
-- fishing_hours (nnet_score > {fishing_score_threshold}), gap_hours (positions after an AIS gap >
-- {gap_hours} h), first_time / last_time (any position) and first_fishing_time / last_fishing_time in
-- the area.
--
-- One query, saved as a table by run_gfw_query_and_save_table() (r/functions.R).
-- Parameters: {date_start}, {date_end} (quoted dates), {bq_project}, {bq_dataset}, {ais_messages_table},
-- {trips_table}, {zones_table}, {fishing_score_threshold}, {gap_hours}, {reopening_start}, {reopening_end},
-- {pmnm_expansion_closed}
WITH
  trips AS (
    SELECT
      trip_id,
      ssvid,
      departure_time,
      arrival_time
    FROM
      `{bq_project}.{bq_dataset}.{trips_table}`
    WHERE
      pings > 0
  ),

  trip_days AS (
    SELECT
      t.trip_id,
      t.ssvid,
      t.departure_time,
      t.arrival_time,
      day
    FROM
      trips t,
      UNNEST(GENERATE_DATE_ARRAY(
        GREATEST(DATE(t.departure_time), DATE({date_start})),
        LEAST(DATE(t.arrival_time), DATE({date_end}))
      )) AS day
  ),

  positions AS (
    SELECT
      ssvid,
      timestamp,
      lat,
      lon,
      hours,
      distance_nm,
      IFNULL(nnet_score > {fishing_score_threshold}, FALSE) AS is_fishing
    FROM
      `{bq_project}.{bq_dataset}.{ais_messages_table}`
    WHERE
      DATE(timestamp) BETWEEN {date_start} AND {date_end}
  ),

  with_trip AS (
    SELECT
      p.*,
      d.trip_id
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

  zones AS (
    SELECT
      area_id,
      layer,
      geometry
    FROM
      `{bq_project}.{bq_dataset}.{zones_table}`
  ),

  -- Positions in each area, one area per position and layer
  in_areas AS (
    SELECT
      w.*,
      z.layer,
      z.area_id
    FROM
      with_trip w
    JOIN
      zones z
    ON
      ST_COVERS(z.geometry, ST_GEOGPOINT(w.lon, w.lat))
    QUALIFY
      ROW_NUMBER() OVER (PARTITION BY w.ssvid, w.timestamp, z.layer ORDER BY z.area_id) = 1
  ),

  -- Every position in one region: REGION-US / REGION-HS from in_areas, else REGION-OTHER
  -- (an equality LEFT JOIN, since BigQuery does not allow outer joins on a spatial condition alone)
  in_region AS (
    SELECT
      w.*,
      'region' AS layer,
      IFNULL(r.area_id, 'REGION-OTHER') AS area_id
    FROM
      with_trip w
    LEFT JOIN (
      SELECT ssvid, timestamp, area_id FROM in_areas WHERE layer = 'region'
    ) r
    USING (ssvid, timestamp)
  ),

  all_rows AS (
    SELECT * FROM in_areas WHERE layer != 'region'
    UNION ALL
    SELECT * FROM in_region
  ),

  with_status AS (
    SELECT
      *,
      CASE
        WHEN layer != 'monument' THEN NULL
        WHEN area_id LIKE 'PIHMNM-%-expansion'
             AND DATE(timestamp, 'Pacific/Honolulu') BETWEEN '{reopening_start}' AND '{reopening_end}'
          THEN 'open'
        WHEN area_id = 'PMNM-PM-expansion'
             AND DATE(timestamp, 'Pacific/Honolulu') < '{pmnm_expansion_closed}'
          THEN 'open'
        ELSE 'closed'
      END AS area_status,
      DATE(timestamp, 'Pacific/Honolulu') BETWEEN '{reopening_start}' AND '{reopening_end}' AS in_reopening
    FROM
      all_rows
  )

SELECT
  trip_id,
  ssvid,
  layer,
  area_id,
  area_status,
  in_reopening,
  COUNT(*) AS pings,
  SUM(hours) AS hours,
  SUM(distance_nm) * 1.852 AS distance_km,
  COUNTIF(is_fishing) AS fishing_pings,
  SUM(IF(is_fishing, hours, 0)) AS fishing_hours,
  SUM(IF(hours > {gap_hours}, hours, 0)) AS gap_hours,
  MIN(timestamp) AS first_time,
  MAX(timestamp) AS last_time,
  MIN(IF(is_fishing, timestamp, NULL)) AS first_fishing_time,
  MAX(IF(is_fishing, timestamp, NULL)) AS last_fishing_time
FROM
  with_status
GROUP BY
  trip_id,
  ssvid,
  layer,
  area_id,
  area_status,
  in_reopening
