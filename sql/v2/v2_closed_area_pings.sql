-- V2 CLOSED-AREA PINGS (download closed_fishing_pings_us.csv): every US position around each case of fishing inside a
-- monument area while closed (layer 3; replaces sql/report_closed_fishing_pings_us.sql and its R-built windows)
--
-- Same rows and columns as sql/report_closed_fishing_pings_us.sql except seg_id (not used; v2_positions has no
-- seg_id). Windows: the closed rows of v2_monument_fishing, numbered w01, w02 ... in order of area, vessel and first
-- fishing position (as closed_fishing_windows_sql() in R), from {window_hours} h before the first to {window_hours} h
-- after the last closed-area fishing position. The monument area of each position comes from v2_positions, its
-- status from the same rules; dist_boundary_km = signed distance to the unit's outer boundary (+ inside, - outside).
--
-- Parameters: {bq_project}, {bq_dataset}, {src_dataset}, {zones_table}, {positions_table}, {fleet_years_table},
-- {monument_fishing_table}, {window_hours}, {fishing_score_threshold}, {reopening_start}, {reopening_end},
-- {pmnm_expansion_closed}
WITH
  windows AS (
    SELECT
      FORMAT('w%02d', ROW_NUMBER() OVER (ORDER BY area_id, ssvid, first_fishing_ping)) AS window_id,
      ssvid,
      REGEXP_EXTRACT(area_id, r'^([A-Z]+-[A-Z]{{2}})') AS unit,
      first_fishing_ping AS first_closed_fishing,
      last_fishing_ping AS last_closed_fishing
    FROM
      `{bq_project}.{bq_dataset}.{monument_fishing_table}`
    WHERE
      area_status = 'closed'
  ),

  units AS (
    SELECT
      REGEXP_EXTRACT(area_id, r'^([A-Z]+-[A-Z]{{2}})') AS unit,
      ST_UNION_AGG(geometry) AS geometry
    FROM
      `{bq_project}.{src_dataset}.{zones_table}`
    WHERE
      layer = 'monument'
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
      f.vessel_class,
      p.timestamp,
      p.lat,
      p.lon,
      p.hours,
      p.speed_knots,
      p.nnet_score,
      IFNULL(p.nnet_score > {fishing_score_threshold}, FALSE) AS is_fishing,
      p.monument_area_id AS area_id
    FROM
      `{bq_project}.{bq_dataset}.{positions_table}` p
    JOIN
      windows w
    ON
      p.ssvid = w.ssvid
      AND p.timestamp BETWEEN TIMESTAMP_SUB(w.first_closed_fishing, INTERVAL {window_hours} HOUR)
                          AND TIMESTAMP_ADD(w.last_closed_fishing, INTERVAL {window_hours} HOUR)
    JOIN
      `{bq_project}.{bq_dataset}.{fleet_years_table}` f
    ON
      p.ssvid = f.ssvid
      AND EXTRACT(YEAR FROM p.timestamp) = f.year
    WHERE
      p.flag = 'USA'
  )

SELECT
  p.* EXCEPT (area_id),
  p.area_id,
  CASE
    WHEN p.area_id IS NULL THEN NULL
    WHEN p.area_id LIKE 'PIHMNM-%-expansion'
         AND DATE(p.timestamp, 'Pacific/Honolulu') BETWEEN '{reopening_start}' AND '{reopening_end}'
      THEN 'open'
    WHEN p.area_id = 'PMNM-PM-expansion'
         AND DATE(p.timestamp, 'Pacific/Honolulu') < '{pmnm_expansion_closed}'
      THEN 'open'
    ELSE 'closed'
  END AS area_status,
  IF(ST_COVERS(u.geometry, ST_GEOGPOINT(p.lon, p.lat)), 1, -1)
    * ST_DISTANCE(ST_BOUNDARY(u.geometry), ST_GEOGPOINT(p.lon, p.lat)) / 1000 AS dist_boundary_km
FROM
  pings p
JOIN
  units u
USING
  (unit)
ORDER BY
  p.window_id,
  p.timestamp
