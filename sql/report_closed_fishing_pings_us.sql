-- REPORT: ping-level tracks around the US fishing inside monument areas while they were closed (pipeline 02)
--
-- Windows come from the trip-level table of fishing inside the monuments (sql/report_monument_fishing_us.sql,
-- rows with area_status = 'closed'): per vessel x area x trip, the first and last closed-area fishing position.
-- For each window, all of that vessel's positions (fishing or not) from window_hours h before the first to
-- window_hours h after the last one. The windows and their dates are passed in as constants (windows_sql,
-- dates_sql), so only those days of the partitioned AIS table are read.
--
-- (Placeholders in this header are written without braces: glue would fill them here too.)
--
-- Per position: window id, unit, time, lat / lon, hours, speed (knots), nnet_score, is_fishing
-- (nnet_score > fishing_score_threshold), the monument area it is in (if any) and whether that area was
-- closed at that moment (same rules as sql/report_monument_fishing_us.sql: PIHMNM 50-200 nm band closed except
-- reopening_start to reopening_end, Papahanaumokuakea 2016 expansion closed from pmnm_expansion_closed,
-- all other monument areas always closed; dates in Honolulu time), and the signed distance (km) to the outer
-- boundary of the window's monument unit (core + expansion together): positive inside, negative outside.
-- Parameters: bq_project, bq_dataset, ais_messages_table, zones_table, fishing_score_threshold,
-- reopening_start, reopening_end, pmnm_expansion_closed, window_hours, windows_sql, dates_sql
WITH
  windows AS (
    SELECT * FROM UNNEST({windows_sql})
  ),

  monuments AS (
    SELECT
      area_id,
      REGEXP_EXTRACT(area_id, r'^([A-Z]+-[A-Z]{{2}})') AS unit,
      geometry
    FROM
      `{bq_project}.{bq_dataset}.{zones_table}`
    WHERE
      layer = 'monument'
  ),

  units AS (
    SELECT
      unit,
      ST_UNION_AGG(geometry) AS geometry
    FROM
      monuments
    GROUP BY
      unit
  ),

  pings AS (
    SELECT
      w.window_id,
      w.unit,
      w.first_closed_fishing,
      w.last_closed_fishing,
      p.ssvid,
      p.vessel_class,
      p.seg_id,
      p.timestamp,
      p.lat,
      p.lon,
      p.hours,
      p.speed_knots,
      p.nnet_score,
      IFNULL(p.nnet_score > {fishing_score_threshold}, FALSE) AS is_fishing
    FROM
      `{bq_project}.{bq_dataset}.{ais_messages_table}` p
    JOIN
      windows w
    ON
      p.ssvid = w.ssvid
      AND p.timestamp BETWEEN TIMESTAMP_SUB(w.first_closed_fishing, INTERVAL {window_hours} HOUR)
                          AND TIMESTAMP_ADD(w.last_closed_fishing, INTERVAL {window_hours} HOUR)
    WHERE
      -- constant list of dates: partition pruning
      DATE(p.timestamp) IN UNNEST({dates_sql})
      AND p.flag = 'USA'
  ),

  inside AS (
    SELECT
      p.window_id,
      p.timestamp,
      m.area_id,
      CASE
        WHEN m.area_id LIKE 'PIHMNM-%-expansion'
             AND DATE(p.timestamp, 'Pacific/Honolulu') BETWEEN '{reopening_start}' AND '{reopening_end}'
          THEN 'open'
        WHEN m.area_id = 'PMNM-PM-expansion'
             AND DATE(p.timestamp, 'Pacific/Honolulu') < '{pmnm_expansion_closed}'
          THEN 'open'
        ELSE 'closed'
      END AS area_status
    FROM
      pings p
    JOIN
      monuments m
    ON
      ST_COVERS(m.geometry, ST_GEOGPOINT(p.lon, p.lat))
    QUALIFY
      ROW_NUMBER() OVER (PARTITION BY p.window_id, p.timestamp ORDER BY m.area_id) = 1
  )

SELECT
  p.*,
  i.area_id,
  i.area_status,
  -- signed distance to the unit's outer boundary: positive inside, negative outside
  IF(ST_COVERS(u.geometry, ST_GEOGPOINT(p.lon, p.lat)), 1, -1)
    * ST_DISTANCE(ST_BOUNDARY(u.geometry), ST_GEOGPOINT(p.lon, p.lat)) / 1000 AS dist_boundary_km
FROM
  pings p
JOIN
  units u
USING
  (unit)
LEFT JOIN
  inside i
USING
  (window_id, timestamp)
ORDER BY
  p.window_id,
  p.timestamp
