-- V2 EFFORT BY AREA, US VESSELS (download effort_by_area_us.csv): the US rows of pihcmnm_effort_by_area, from
-- v2_positions (layer 3; replaces pihcmnm_effort_by_area + sql/report_effort_by_area_us.sql)
--
-- Same grain, columns, rules and row order as sql/report_effort_by_area_us.sql on sql/pihcmnm_effort_by_area.sql (one row per vessel x area x month x
-- reopening-dates flag; layer 'total' / area 'WCPFC' = all positions; REGION-OTHER = WCPFC - REGION-US - REGION-HS,
-- computed by subtraction as there), but the area of each position comes from v2_positions instead of a new spatial
-- join, and the vessel class from v2_fleet_years. US-flagged positions only (flag is single-valued per vessel, so
-- filtering positions or rows is the same). Only add up or take shares within one layer.
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {fleet_years_table}, {fishing_score_threshold},
-- {gap_hours}, {reopening_start_md}, {reopening_end_md}
WITH
  pings AS (
    SELECT
      p.ssvid,
      p.flag,
      f.vessel_class,
      hours,
      distance_nm,
      DATE_TRUNC(DATE(timestamp), MONTH) AS month,
      FORMAT_DATE('%m-%d', DATE(timestamp, 'Pacific/Honolulu'))
        BETWEEN '{reopening_start_md}' AND '{reopening_end_md}' AS in_reopening_dates,
      IFNULL(nnet_score > {fishing_score_threshold}, FALSE) AS is_fishing,
      nnet_score IS NULL AS no_score,
      hours > {gap_hours} AS after_gap,
      monument_area_id,
      buffer_area_id,
      eez_area_id,
      as_sector_area_id,
      region_area_id
    FROM
      `{bq_project}.{bq_dataset}.{positions_table}` p
    JOIN
      `{bq_project}.{bq_dataset}.{fleet_years_table}` f
    ON
      p.ssvid = f.ssvid
      AND EXTRACT(YEAR FROM p.timestamp) = f.year
    WHERE
      p.flag = 'USA'
  ),

  -- Positions in each analysis area, one area per position and layer (from v2_positions)
  in_areas AS (
    SELECT
      p.* EXCEPT (monument_area_id, buffer_area_id, eez_area_id, as_sector_area_id, region_area_id),
      a.layer,
      a.area_id
    FROM
      pings p,
      UNNEST([
        STRUCT('monument' AS layer, p.monument_area_id AS area_id),
        STRUCT('buffer' AS layer, p.buffer_area_id AS area_id),
        STRUCT('eez' AS layer, p.eez_area_id AS area_id),
        STRUCT('as_sector' AS layer, p.as_sector_area_id AS area_id),
        STRUCT('region' AS layer, p.region_area_id AS area_id)
      ]) a
    WHERE
      a.area_id IS NOT NULL
  ),

  -- Areas + the whole WCPFC
  all_rows AS (
    SELECT * FROM in_areas
    UNION ALL
    SELECT
      p.* EXCEPT (monument_area_id, buffer_area_id, eez_area_id, as_sector_area_id, region_area_id),
      'total' AS layer,
      'WCPFC' AS area_id
    FROM
      pings p
  ),

  by_area AS (
    SELECT
      ssvid,
      flag,
      vessel_class,
      month,
      in_reopening_dates,
      layer,
      area_id,
      COUNT(*) AS pings,
      SUM(hours) AS hours,
      COUNTIF(is_fishing) AS fishing_pings,
      SUM(IF(is_fishing, hours, 0)) AS fishing_hours,
      SUM(IF(no_score, hours, 0)) AS no_score_hours,
      SUM(IF(after_gap, hours, 0)) AS gap_hours,
      SUM(distance_nm) AS distance_nm,
      SUM(IF(is_fishing, distance_nm, 0)) AS fishing_distance_nm
    FROM
      all_rows
    GROUP BY
      ssvid,
      flag,
      vessel_class,
      month,
      in_reopening_dates,
      layer,
      area_id
  ),

  -- REGION-OTHER = WCPFC total - REGION-US - REGION-HS (each position is in at most one region)
  -- Known issue: the subtraction leaves float residues (up to ~1e-13 h) where the true value is 0;
  -- R filters them (fishing_hours > 1e-6). At the next update of this query, set values below 1e-6
  -- to 0 here (or sum REGION-OTHER directly) and drop that R filter. See notes/2026-12-15-sql-pipeline-plan.md.
  region_other AS (
    SELECT
      t.ssvid,
      t.flag,
      t.vessel_class,
      t.month,
      t.in_reopening_dates,
      'region' AS layer,
      'REGION-OTHER' AS area_id,
      t.pings - IFNULL(us.pings, 0) - IFNULL(hs.pings, 0) AS pings,
      GREATEST(t.hours - IFNULL(us.hours, 0) - IFNULL(hs.hours, 0), 0) AS hours,
      t.fishing_pings - IFNULL(us.fishing_pings, 0) - IFNULL(hs.fishing_pings, 0) AS fishing_pings,
      GREATEST(t.fishing_hours - IFNULL(us.fishing_hours, 0) - IFNULL(hs.fishing_hours, 0), 0)
        AS fishing_hours,
      GREATEST(t.no_score_hours - IFNULL(us.no_score_hours, 0) - IFNULL(hs.no_score_hours, 0), 0)
        AS no_score_hours,
      GREATEST(t.gap_hours - IFNULL(us.gap_hours, 0) - IFNULL(hs.gap_hours, 0), 0) AS gap_hours,
      GREATEST(t.distance_nm - IFNULL(us.distance_nm, 0) - IFNULL(hs.distance_nm, 0), 0)
        AS distance_nm,
      GREATEST(
        t.fishing_distance_nm - IFNULL(us.fishing_distance_nm, 0) - IFNULL(hs.fishing_distance_nm, 0),
        0
      ) AS fishing_distance_nm
    FROM
      by_area t
    LEFT JOIN
      by_area us
    ON
      us.area_id = 'REGION-US'
      AND t.ssvid = us.ssvid
      AND t.flag IS NOT DISTINCT FROM us.flag
      AND t.vessel_class = us.vessel_class
      AND t.month = us.month
      AND t.in_reopening_dates = us.in_reopening_dates
    LEFT JOIN
      by_area hs
    ON
      hs.area_id = 'REGION-HS'
      AND t.ssvid = hs.ssvid
      AND t.flag IS NOT DISTINCT FROM hs.flag
      AND t.vessel_class = hs.vessel_class
      AND t.month = hs.month
      AND t.in_reopening_dates = hs.in_reopening_dates
    WHERE
      t.area_id = 'WCPFC'
  )

SELECT * FROM (
  SELECT * FROM by_area
  UNION ALL
  SELECT * FROM region_other WHERE pings > 0
)
ORDER BY
  month,
  layer,
  area_id,
  ssvid
