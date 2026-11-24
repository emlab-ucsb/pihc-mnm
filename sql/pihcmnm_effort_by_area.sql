-- PIHCMNM EFFORT BY AREA: hours, fishing hours and distance per vessel, analysis area and month
--
-- One row per vessel (ssvid) x area x month x reopening-dates flag, from the AIS ping table.
-- Used for the time series, shares and vessel counts (as in the gfwr preliminary analysis):
-- hours add up across rows; vessels are counted as distinct ssvid (e.g. with fishing_hours > 0).
--
-- Areas: every analysis area a ping falls in (ST_COVERS on the zones table: monument, buffer, eez,
-- as_sector, region layers), plus:
--   - area_id 'WCPFC' (layer 'total'): all pings of the vessel that month (denominator for shares);
--   - area_id 'REGION-OTHER' (layer 'region'): WCPFC minus REGION-US minus REGION-HS. All pings are
--     already inside WCPFC (GFW region tag), so it is computed by elimination (no polygon).
-- Areas never overlap within a layer; a ping exactly on a shared border of two areas of the same
-- layer counts in the one with the smaller area_id, so each ping counts once per layer.
-- Only add up or take shares within one layer.
--
-- Time: month = calendar month in UTC (as GFW). in_reopening_dates = the ping's date in Honolulu
-- time is within the reopening dates ({reopening_start_md} to {reopening_end_md}, month-day) of ANY
-- year: the 2025 reopening and the same window in other years. April and August are split.
--
-- Per row:
--   pings, hours            all pings and their hours (presence)
--   fishing_pings,
--   fishing_hours           nnet_score > {fishing_score_threshold} (GFW publishes it as 0/1)
--   no_score_hours          hours of pings with no fishing score (NULL)
--   gap_hours               hours of pings that come after an AIS gap > {gap_hours} h (the whole
--                           gap is assigned to that ping; exclude to avoid inflating presence)
--   distance_nm,
--   fishing_distance_nm     distance from the previous ping (GFW meters_to_prev), total and fishing
-- Non-fishing hours / distance (e.g. transits) = total - fishing - no score.
--
-- One query, saved as a table by run_gfw_query_and_save_table() (r/functions.R).
-- Parameters: {date_start}, {date_end} (analysis period, quoted dates), {bq_project}, {bq_dataset}, {ais_messages_table},
-- {zones_table}, {fishing_score_threshold}, {gap_hours}, {reopening_start_md}, {reopening_end_md}
WITH
  pings AS (
    SELECT
      ssvid,
      seg_id,
      timestamp,
      lat,
      lon,
      flag,
      vessel_class,
      hours,
      distance_nm,
      DATE_TRUNC(DATE(timestamp), MONTH) AS month,
      FORMAT_DATE('%m-%d', DATE(timestamp, 'Pacific/Honolulu'))
        BETWEEN '{reopening_start_md}' AND '{reopening_end_md}' AS in_reopening_dates,
      IFNULL(nnet_score > {fishing_score_threshold}, FALSE) AS is_fishing,
      nnet_score IS NULL AS no_score,
      hours > {gap_hours} AS after_gap
    FROM
      `{bq_project}.{bq_dataset}.{ais_messages_table}`
    WHERE
      DATE(timestamp) BETWEEN {date_start} AND {date_end}
  ),

  zones AS (
    SELECT
      area_id,
      layer,
      geometry
    FROM
      `{bq_project}.{bq_dataset}.{zones_table}`
  ),

  -- Pings in each analysis area, one area per ping and layer
  in_areas AS (
    SELECT
      p.*,
      z.layer,
      z.area_id
    FROM
      pings p
    JOIN
      zones z
    ON
      ST_COVERS(z.geometry, ST_GEOGPOINT(p.lon, p.lat))
    QUALIFY
      ROW_NUMBER() OVER (
        PARTITION BY p.ssvid, p.seg_id, p.timestamp, z.layer
        ORDER BY z.area_id
      ) = 1
  ),

  -- Areas + the whole WCPFC
  all_rows AS (
    SELECT * FROM in_areas
    UNION ALL
    SELECT p.*, 'total' AS layer, 'WCPFC' AS area_id FROM pings p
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

  -- REGION-OTHER = WCPFC total - REGION-US - REGION-HS (each ping is in at most one region)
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

SELECT * FROM by_area
UNION ALL
SELECT * FROM region_other WHERE pings > 0
