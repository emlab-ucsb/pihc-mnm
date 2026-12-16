-- TRIPS DOWNLOAD (trips.csv.gz): the trips the report and the public comment use, in one file (layer 3)
--
-- Replaces 5 trip downloads: sql/q2_port_trips.sql (Pago Pago), sql/q3_fleet_trips.sql (US purse seiners),
-- sql/report_ll_trip_ports_us.sql (US longliners by port pair), and the trip columns of sql/report_hi_ll_trip_effort_us.sql
-- and sql/public_comment_hi_ll_trips.sql (Hawaiʻi longline trips). Their row sets and columns are rebuilt in R
-- (r/functions_derived.R, trips_*()).
--
-- Rows: every trip of trips of a US-flagged vessel, plus every trip that arrives at or departs from {port_label}
-- and the trip before each such arrival (any flag), as in sql/q2_port_trips.sql.
-- Columns: all columns of trips (ports from the named_anchorages view, as pihcmnm_trips), plus:
--   departure_port_v2 ... arrival_lon_v2: ports from named_anchorages_v20260302 (the Pago Pago and US purse seine queries
--     re-join them)
--   prev_* / next_*: the previous / next trip of the same vessel (ssvid and vessel_id, by arrival time) among ALL its
--     trips, with the *_v2 ports (as sql/q2_port_trips.sql; the US purse seine query recomputes them within its fleet, in R)
--   is_port_arrival, is_port_departure, is_prev_of_arrival: as sql/q2_port_trips.sql (*_v2 port labels)
--
-- Parameters: {bq_project}, {bq_dataset}, {trips_table}, {trips_base_table}, {port_label}
WITH
  trips AS (
    SELECT
      t.*,
      b.departure_port_v2,
      b.departure_iso3_v2,
      b.departure_lat_v2,
      b.departure_lon_v2,
      b.arrival_port_v2,
      b.arrival_iso3_v2,
      b.arrival_lat_v2,
      b.arrival_lon_v2
    FROM
      `{bq_project}.{bq_dataset}.{trips_table}` t
    JOIN
      `{bq_project}.{bq_dataset}.{trips_base_table}` b
    USING (trip_id)
  ),

  trips_seq AS (
    SELECT
      *,
      LAG(trip_id) OVER w AS prev_trip_id,
      LAG(departure_port_v2) OVER w AS prev_departure_port,
      LAG(departure_time) OVER w AS prev_departure_time,
      LAG(arrival_port_v2) OVER w AS prev_arrival_port,
      LAG(arrival_time) OVER w AS prev_arrival_time,
      LAG(duration_hours) OVER w AS prev_duration_hours,
      LAG(fishing_hours) OVER w AS prev_fishing_hours,
      LEAD(trip_id) OVER w AS next_trip_id,
      LEAD(departure_time) OVER w AS next_departure_time,
      LEAD(arrival_port_v2) OVER w AS next_arrival_port,
      LEAD(arrival_time) OVER w AS next_arrival_time,
      LEAD(duration_hours) OVER w AS next_duration_hours,
      LEAD(fishing_hours) OVER w AS next_fishing_hours
    FROM
      trips
    WINDOW
      w AS (PARTITION BY ssvid, vessel_id ORDER BY arrival_time)
  ),

  flagged AS (
    SELECT
      *,
      IFNULL(arrival_port_v2 = '{port_label}', FALSE) AS is_port_arrival,
      IFNULL(departure_port_v2 = '{port_label}', FALSE) AS is_port_departure,
      trip_id IN (SELECT prev_trip_id FROM trips_seq WHERE arrival_port_v2 = '{port_label}' AND prev_trip_id IS NOT NULL)
        AS is_prev_of_arrival
    FROM
      trips_seq
  )

SELECT
  *
FROM
  flagged
WHERE
  flag = 'USA'
  OR is_port_arrival
  OR is_port_departure
  OR is_prev_of_arrival
ORDER BY
  ssvid,
  arrival_time
