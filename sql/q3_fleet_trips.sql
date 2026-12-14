-- Q3 FLEET TRIPS: every trip of one fleet (the US purse seiners), whatever the port
--
-- One row per trip, from the trips table (sql/pihcmnm_trips.sql) as it is, for the vessels and years of the fleet
-- ({fleet_filter} on the trips table columns flag and vessel_class): no merging, chaining or other classification here
-- (done in R, with the rules of the Pago Pago section, r/functions_q2.R). Same columns as sql/q2_port_trips.sql:
--   - port names, iso3 and anchorage positions re-joined from the current anchorage table
--   - previous and next trip of the same vessel (same ssvid and GFW vessel_id, by arrival time): trip_id, ports,
--     departure / arrival times, duration and fishing hours (the previous / next trip within the fleet filter)
--
-- Parameters: {bq_project}, {bq_dataset}, {trips_table}, {anchorages_table}, {fleet_filter}
WITH
  anchorages AS (
    SELECT
      s2id,
      label,
      iso3,
      lat,
      lon
    FROM
      `{anchorages_table}`
  ),

  -- All trips, with the port names of the current anchorage table
  trips AS (
    SELECT
      t.* REPLACE (
        dep.label AS departure_port,
        dep.iso3 AS departure_iso3,
        dep.lat AS departure_lat,
        dep.lon AS departure_lon,
        arr.label AS arrival_port,
        arr.iso3 AS arrival_iso3,
        arr.lat AS arrival_lat,
        arr.lon AS arrival_lon
      )
    FROM
      `{bq_project}.{bq_dataset}.{trips_table}` t
    LEFT JOIN
      anchorages dep
    ON
      t.departure_anchorage_id = dep.s2id
    LEFT JOIN
      anchorages arr
    ON
      t.arrival_anchorage_id = arr.s2id
    WHERE
      {fleet_filter}
  ),

  -- Previous and next trip of the same vessel
  trips_seq AS (
    SELECT
      *,
      LAG(trip_id) OVER w AS prev_trip_id,
      LAG(departure_port) OVER w AS prev_departure_port,
      LAG(departure_time) OVER w AS prev_departure_time,
      LAG(arrival_port) OVER w AS prev_arrival_port,
      LAG(arrival_time) OVER w AS prev_arrival_time,
      LAG(duration_hours) OVER w AS prev_duration_hours,
      LAG(fishing_hours) OVER w AS prev_fishing_hours,
      LEAD(trip_id) OVER w AS next_trip_id,
      LEAD(departure_time) OVER w AS next_departure_time,
      LEAD(arrival_port) OVER w AS next_arrival_port,
      LEAD(arrival_time) OVER w AS next_arrival_time,
      LEAD(duration_hours) OVER w AS next_duration_hours,
      LEAD(fishing_hours) OVER w AS next_fishing_hours
    FROM
      trips
    WINDOW
      w AS (PARTITION BY ssvid, vessel_id ORDER BY arrival_time)
  )

SELECT
  *
FROM
  trips_seq
ORDER BY
  ssvid,
  arrival_time
