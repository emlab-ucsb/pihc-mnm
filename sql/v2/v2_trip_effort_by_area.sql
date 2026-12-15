-- V2 TRIP EFFORT BY AREA: the rows of pihcmnm_trip_effort_by_area, from v2_positions and v2_trips (layer 2)
--
-- Same grain, columns and rules as sql/pihcmnm_trip_effort_by_area.sql (one row per trip x area x area status x
-- reopening flag; the region rows of a trip add up to the whole trip, REGION-OTHER when in neither US EEZs nor high
-- seas), but the trip and the areas of each position come from v2_positions. Trips with positions (pings > 0) only
-- (no position shares its ssvid and timestamp with another: v2_positions.n_same_key = 1). Only add up within one layer.
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {trips_table}, {fishing_score_threshold}, {gap_hours},
-- {reopening_start}, {reopening_end}, {pmnm_expansion_closed}
WITH
  with_trip AS (
    SELECT
      t.trip_id,
      p.ssvid,
      p.timestamp,
      p.hours,
      p.distance_nm,
      IFNULL(p.nnet_score > {fishing_score_threshold}, FALSE) AS is_fishing,
      p.monument_area_id,
      p.buffer_area_id,
      p.eez_area_id,
      p.as_sector_area_id,
      p.region_area_id
    FROM
      `{bq_project}.{bq_dataset}.{positions_table}` p
    JOIN
      (SELECT trip_id, FARM_FINGERPRINT(trip_id) AS trip_key FROM `{bq_project}.{bq_dataset}.{trips_table}` WHERE pings > 0) t
    ON
      p.trip_key = t.trip_key
  ),

  -- One row per position and layer it is in; every position in one region (REGION-OTHER when in no region polygon)
  all_rows AS (
    SELECT
      w.* EXCEPT (monument_area_id, buffer_area_id, eez_area_id, as_sector_area_id, region_area_id),
      a.layer,
      a.area_id
    FROM
      with_trip w,
      UNNEST([
        STRUCT('monument' AS layer, w.monument_area_id AS area_id),
        STRUCT('buffer' AS layer, w.buffer_area_id AS area_id),
        STRUCT('eez' AS layer, w.eez_area_id AS area_id),
        STRUCT('as_sector' AS layer, w.as_sector_area_id AS area_id),
        STRUCT('region' AS layer, IFNULL(w.region_area_id, 'REGION-OTHER') AS area_id)
      ]) a
    WHERE
      a.area_id IS NOT NULL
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
