-- REPORT: daily US fishing hours per vessel inside the PIHMNM 50-200 nm band (pipeline 02)
--
-- For the daily chart of the 2025 reopening (preliminary slide "Johnston Atoll"): US-flagged pings in
-- the PIHMNM expansion areas between {date_from} and {date_to}, by vessel, area and UTC day.
-- Reads only those days of the ping table (partitions) and joins the pings to the band polygons.
-- Parameters: {bq_project}, {bq_dataset}, {ais_messages_table}, {zones_table}, {date_from},
-- {date_to}, {fishing_score_threshold}
WITH
  pings AS (
    SELECT
      ssvid,
      timestamp,
      lat,
      lon,
      hours,
      nnet_score
    FROM
      `{bq_project}.{bq_dataset}.{ais_messages_table}`
    WHERE
      DATE(timestamp) BETWEEN '{date_from}' AND '{date_to}'
      AND flag = 'USA'
  ),

  band AS (
    SELECT
      area_id,
      geometry
    FROM
      `{bq_project}.{bq_dataset}.{zones_table}`
    WHERE
      area_id LIKE 'PIHMNM-%-expansion'
  )

SELECT
  p.ssvid,
  b.area_id,
  DATE(p.timestamp) AS date,
  SUM(IF(IFNULL(p.nnet_score > {fishing_score_threshold}, FALSE), p.hours, 0)) AS fishing_hours,
  SUM(p.hours) AS hours
FROM
  pings p
JOIN
  band b
ON
  ST_COVERS(b.geometry, ST_GEOGPOINT(p.lon, p.lat))
GROUP BY
  p.ssvid,
  b.area_id,
  date
ORDER BY
  b.area_id,
  date,
  p.ssvid
