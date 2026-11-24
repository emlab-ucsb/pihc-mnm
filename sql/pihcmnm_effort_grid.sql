-- PIHCMNM EFFORT GRID: hours and fishing hours per grid cell and month, for maps
--
-- One row per grid cell x month x reopening-dates flag x vessel class x flag group x monument area,
-- from the AIS ping table. Used for the maps (as in the gfwr preliminary analysis): hours add up
-- across rows (e.g. sum months for a period, or classes / flag groups).
--
-- - Grid: cells of {pixel_size} degree (temp function pixel_size(), as in the ocean-ghg gridded
--   queries), identified by their lower-left corner (lon_bin, lat_bin), as the preliminary 0.1
--   degree bins. Bins are rounded before and after FLOOR (see the comment in the query and
--   notes/2026-11-24-effort-queries.md) so cells are exact keys.
-- - Time: month = calendar month in UTC (as GFW). in_reopening_dates = the ping's date in Honolulu
--   time is within the reopening dates ({reopening_start_md} to {reopening_end_md}, month-day) of
--   ANY year. April and August are split. Months allow any period (e.g. Johnston closed = 2015-2024
--   + Jan-Mar 2025; Papahanaumokuakea before = Jan 2015 - Aug 2016).
-- - flag_group: 'USA', 'foreign' or 'unknown' (no flag).
-- - monument_area_id: the monument area the ping is in (core / expansion), NULL outside monuments
--   (e.g. the "red" cells of fishing inside the reopened band). A cell crossing a monument
--   boundary has one row inside and one outside.
--
-- Per row: pings, hours (presence), fishing_hours (nnet_score > {fishing_score_threshold}; GFW
-- publishes it as 0/1), no_score_hours (NULL score), gap_hours (pings after an AIS gap > {gap_hours}
-- h), vessels (distinct ssvid in that row only: NOT additive across rows).
--
-- One query, saved as a table by run_gfw_query_and_save_table() (r/functions.R).
-- Parameters: {date_start}, {date_end} (analysis period, quoted dates), {bq_project}, {bq_dataset}, {ais_messages_table},
-- {zones_table}, {pixel_size}, {fishing_score_threshold}, {gap_hours}, {reopening_start_md},
-- {reopening_end_md}

-- Define our pixel size for aggregation
CREATE TEMP FUNCTION
  pixel_size() AS ({pixel_size});

WITH
  pings AS (
    SELECT
      ssvid,
      seg_id,
      timestamp,
      lat,
      lon,
      hours,
      vessel_class,
      CASE
        WHEN flag = 'USA' THEN 'USA'
        WHEN flag IS NULL THEN 'unknown'
        ELSE 'foreign'
      END AS flag_group,
      -- Round before FLOOR (a ping exactly on a cell edge stays in its cell: 12.3 / 0.1 is
      -- 122.99999999999999 in floating point) and round the result (no float tails such as
      -- 12.300000000000001, so cells match exactly across tables and in R)
      ROUND(FLOOR(ROUND(lon / pixel_size(), 6)) * pixel_size(), 6) AS lon_bin,
      ROUND(FLOOR(ROUND(lat / pixel_size(), 6)) * pixel_size(), 6) AS lat_bin,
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

  monuments AS (
    SELECT
      area_id,
      geometry
    FROM
      `{bq_project}.{bq_dataset}.{zones_table}`
    WHERE
      layer = 'monument'
  ),

  -- Monument area of each ping inside a monument (one per ping; core / expansion never overlap)
  in_monument AS (
    SELECT
      p.ssvid,
      p.seg_id,
      p.timestamp,
      m.area_id AS monument_area_id
    FROM
      pings p
    JOIN
      monuments m
    ON
      ST_COVERS(m.geometry, ST_GEOGPOINT(p.lon, p.lat))
    QUALIFY
      ROW_NUMBER() OVER (
        PARTITION BY p.ssvid, p.seg_id, p.timestamp
        ORDER BY m.area_id
      ) = 1
  )

SELECT
  p.month,
  p.in_reopening_dates,
  p.lon_bin,
  p.lat_bin,
  p.vessel_class,
  p.flag_group,
  im.monument_area_id,
  COUNT(*) AS pings,
  SUM(p.hours) AS hours,
  SUM(IF(p.is_fishing, p.hours, 0)) AS fishing_hours,
  SUM(IF(p.no_score, p.hours, 0)) AS no_score_hours,
  SUM(IF(p.after_gap, p.hours, 0)) AS gap_hours,
  COUNT(DISTINCT p.ssvid) AS vessels
FROM
  pings p
LEFT JOIN
  in_monument im
USING
  (ssvid, seg_id, timestamp)
GROUP BY
  p.month,
  p.in_reopening_dates,
  p.lon_bin,
  p.lat_bin,
  p.vessel_class,
  p.flag_group,
  im.monument_area_id
