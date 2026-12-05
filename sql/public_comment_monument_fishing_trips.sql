-- PUBLIC COMMENT: fishing of the trips that fished inside a monument area, inside vs outside the area (pipeline 03)
--
-- Trips come from the trip-level table of US fishing inside the monuments (sql/report_monument_fishing_us.sql,
-- pipeline 02 download data/bq_gfw_analysis/monument_fishing_us.csv): every trip with a trip_id. They are passed
-- in as constants (trips_sql: ARRAY<STRUCT<trip_id, ssvid, departure_time, arrival_time>>), with the constant
-- list of dates they cover (dates_sql), so only those days of the partitioned AIS table are read.
--
-- (Placeholders in this header are written without braces: glue would fill them here too.)
--
-- Every US-flagged AIS position classified as fishing (nnet_score > fishing_score_threshold) during these trips
-- (timestamp > departure and <= arrival, as in the monument fishing table) is labelled with the monument area it
-- falls in, if any, and whether that area was closed or open at that moment (same rules as
-- sql/report_monument_fishing_us.sql: PIHMNM 50-200 nm band closed except reopening_start to reopening_end,
-- Papahanaumokuakea 2016 expansion closed from pmnm_expansion_closed, all other monument areas always closed;
-- dates in Honolulu time). Positions outside every monument area get area_id and area_status NULL.
--
-- One row per trip x area_id x area_status (NULL: fishing outside all monument areas), with fishing positions,
-- hours, the first and last fishing position (UTC), and the conservative hours: positions with a speed, no AIS
-- gap (hours) over max_gap_hours and a speed below the transit cut of the vessel's gear (drifting longline
-- cut_longline_knots, purse seine cut_purse_seine_knots), the same rule as the speed figures of the fishing
-- inside closed areas (fig_bq_closed_fishing_speed(), r/functions_report.R). Per trip (repeated on each row):
-- duration, coverage and edge_bridged_hours from the trips table (sql/pihcmnm_trips.sql, pipeline 01).
-- Parameters: bq_project, bq_dataset, ais_messages_table, zones_table, trips_table, fishing_score_threshold,
-- reopening_start, reopening_end, pmnm_expansion_closed, max_gap_hours, cut_longline_knots,
-- cut_purse_seine_knots, trips_sql, dates_sql
WITH
  trips AS (
    SELECT * FROM UNNEST({trips_sql})
  ),

  -- Fishing positions of these trips. If two listed trips of one MMSI overlap, the position goes to the
  -- shortest one (as in the monument fishing table).
  fishing AS (
    SELECT
      t.trip_id,
      p.ssvid,
      p.timestamp,
      p.lat,
      p.lon,
      p.hours,
      p.speed_knots,
      p.vessel_class
    FROM
      `{bq_project}.{bq_dataset}.{ais_messages_table}` p
    JOIN
      trips t
    ON
      p.ssvid = t.ssvid
      AND p.timestamp > t.departure_time
      AND p.timestamp <= t.arrival_time
    WHERE
      -- constant list of dates: partition pruning
      DATE(p.timestamp) IN UNNEST({dates_sql})
      AND p.flag = 'USA'
      AND IFNULL(p.nnet_score > {fishing_score_threshold}, FALSE)
    QUALIFY
      ROW_NUMBER() OVER (
        PARTITION BY p.ssvid, p.timestamp
        ORDER BY TIMESTAMP_DIFF(t.arrival_time, t.departure_time, SECOND)
      ) = 1
  ),

  monuments AS (
    SELECT
      area_id,
      geometry
    FROM
      `{bq_project}.{bq_dataset}.{zones_table}`
    WHERE
      layer = 'monument'
  ),

  -- Monument area of each fishing position inside one, with its status at that moment. Monument areas never
  -- overlap: a position exactly on a shared border counts in one area only (the smaller area_id).
  inside AS (
    SELECT
      f.trip_id,
      f.timestamp,
      m.area_id,
      CASE
        WHEN m.area_id LIKE 'PIHMNM-%-expansion'
             AND DATE(f.timestamp, 'Pacific/Honolulu') BETWEEN '{reopening_start}' AND '{reopening_end}'
          THEN 'open'
        WHEN m.area_id = 'PMNM-PM-expansion'
             AND DATE(f.timestamp, 'Pacific/Honolulu') < '{pmnm_expansion_closed}'
          THEN 'open'
        ELSE 'closed'
      END AS area_status
    FROM
      fishing f
    JOIN
      monuments m
    ON
      ST_COVERS(m.geometry, ST_GEOGPOINT(f.lon, f.lat))
    QUALIFY
      ROW_NUMBER() OVER (PARTITION BY f.trip_id, f.timestamp ORDER BY m.area_id) = 1
  ),

  labelled AS (
    SELECT
      f.*,
      i.area_id,
      i.area_status,
      f.speed_knots IS NOT NULL
        AND f.hours > 0
        AND f.hours <= {max_gap_hours}
        AND f.speed_knots < IF(f.vessel_class LIKE '%longline%', {cut_longline_knots}, {cut_purse_seine_knots})
        AS is_conservative
    FROM
      fishing f
    LEFT JOIN
      inside i
    USING
      (trip_id, timestamp)
  ),

  by_area AS (
    SELECT
      trip_id,
      area_id,
      area_status,
      COUNT(*) AS fishing_pings,
      SUM(hours) AS fishing_hours,
      COUNTIF(is_conservative) AS fishing_pings_conservative,
      SUM(IF(is_conservative, hours, 0)) AS fishing_hours_conservative,
      MIN(timestamp) AS first_fishing,
      MAX(timestamp) AS last_fishing
    FROM
      labelled
    GROUP BY
      trip_id,
      area_id,
      area_status
  )

SELECT
  b.*,
  tr.duration_hours,
  tr.coverage,
  tr.edge_bridged_hours
FROM
  by_area b
LEFT JOIN
  `{bq_project}.{bq_dataset}.{trips_table}` tr
USING
  (trip_id)
ORDER BY
  trip_id,
  area_id,
  area_status
