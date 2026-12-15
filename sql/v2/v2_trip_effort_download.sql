-- V2 TRIP EFFORT DOWNLOAD (trip_effort_by_area.csv.gz): the trip effort by area rows of the trips of trips.csv.gz
-- (layer 3)
--
-- Replaces 4 downloads: sql/q2_port_trip_effort_by_area.sql, sql/q3_fleet_trip_effort_by_area.sql and the area columns
-- of sql/report_hi_ll_trip_effort_us.sql and sql/public_comment_hi_ll_trips.sql, rebuilt in R (r/functions_v2.R).
-- Rows of v2_trip_effort_by_area as they are, for the trips of US-flagged vessels and the Pago Pago trips (same rule as
-- sql/v2/v2_trips_download.sql). Only add up within one layer.
--
-- Parameters: {bq_project}, {bq_dataset}, {trip_effort_table}, {trips_table}, {trips_base_table}, {port_label}
WITH
  seq AS (
    SELECT
      t.trip_id,
      t.flag,
      b.arrival_port_v2,
      b.departure_port_v2,
      LAG(t.trip_id) OVER (PARTITION BY t.ssvid, t.vessel_id ORDER BY t.arrival_time) AS prev_trip_id
    FROM
      `{bq_project}.{bq_dataset}.{trips_table}` t
    JOIN
      `{bq_project}.{bq_dataset}.{trips_base_table}` b
    USING (trip_id)
  ),

  keep AS (
    SELECT trip_id FROM seq
    WHERE flag = 'USA' OR arrival_port_v2 = '{port_label}' OR departure_port_v2 = '{port_label}'
    UNION DISTINCT
    SELECT prev_trip_id FROM seq WHERE arrival_port_v2 = '{port_label}' AND prev_trip_id IS NOT NULL
  )

SELECT
  e.*
FROM
  `{bq_project}.{bq_dataset}.{trip_effort_table}` e
WHERE
  e.trip_id IN (SELECT trip_id FROM keep)
ORDER BY
  e.trip_id,
  e.layer,
  e.area_id
