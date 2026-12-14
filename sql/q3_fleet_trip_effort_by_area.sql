-- Q3 FLEET TRIP EFFORT BY AREA: hours and fishing by analysis area for the trips of sql/q3_fleet_trips.sql
--
-- One row per trip x area x area status x reopening flag, the rows of the trip effort by area table
-- (sql/pihcmnm_trip_effort_by_area.sql) as they are, for every trip of the fleet ({fleet_filter} on the trips table).
-- Areas overlap across layers: only add up within one layer (the region layer adds up to the whole trip).
-- Trips without positions have no rows here.
--
-- Parameters: {bq_project}, {bq_dataset}, {trips_table}, {trip_effort_table}, {fleet_filter}
SELECT
  e.*
FROM
  `{bq_project}.{bq_dataset}.{trip_effort_table}` e
WHERE
  e.trip_id IN (
    SELECT
      trip_id
    FROM
      `{bq_project}.{bq_dataset}.{trips_table}` t
    WHERE
      {fleet_filter}
  )
ORDER BY
  e.trip_id,
  e.layer,
  e.area_id
