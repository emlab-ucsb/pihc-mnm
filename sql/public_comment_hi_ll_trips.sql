-- PUBLIC COMMENT: Hawaii longline trips (US drifting longliners, Honolulu to Honolulu), one row per trip
--
-- From the trips table (sql/pihcmnm_trips.sql: ports, times, coverage, distance, fishing) and the trip
-- effort by area table (sql/pihcmnm_trip_effort_by_area.sql), for the Johnston comparison: the 2025
-- reopening trips that fished in the Johnston 50-200 nm band vs the rest of the fleet.
-- Fishing hours by area per trip (fishing_hours_*): the Johnston band (all, while open, while closed), the
-- Johnston core and 0-50 km buffers, any monument area (and while closed), the Papahānaumokuākea expansion,
-- the Hawaii EEZ, the US EEZs, the high seas and other EEZs (region layer: adds up to the trip's fishing
-- hours), and the trip's fishing hours on Honolulu dates of the 2025 reopening.
--
-- Parameters: {bq_project}, {bq_dataset}, {trips_table}, {trip_effort_table}
WITH
  trips AS (
    SELECT
      *
    FROM
      `{bq_project}.{bq_dataset}.{trips_table}`
    WHERE
      flag = 'USA'
      AND vessel_class = 'drifting_longlines'
      AND departure_port = 'HONOLULU'
      AND departure_iso3 = 'USA'
      AND arrival_port = 'HONOLULU'
      AND arrival_iso3 = 'USA'
  ),

  areas AS (
    SELECT
      trip_id,
      SUM(IF(area_id = 'PIHMNM-JO-expansion', fishing_hours, 0)) AS fishing_hours_jo_band,
      SUM(IF(area_id = 'PIHMNM-JO-expansion' AND area_status = 'open', fishing_hours, 0))
        AS fishing_hours_jo_band_open,
      SUM(IF(area_id = 'PIHMNM-JO-expansion' AND area_status = 'closed', fishing_hours, 0))
        AS fishing_hours_jo_band_closed,
      MIN(IF(area_id = 'PIHMNM-JO-expansion', first_fishing_time, NULL)) AS jo_band_first_fishing_time,
      MAX(IF(area_id = 'PIHMNM-JO-expansion', last_fishing_time, NULL)) AS jo_band_last_fishing_time,
      SUM(IF(area_id = 'PIHMNM-JO-core', fishing_hours, 0)) AS fishing_hours_jo_core,
      SUM(IF(area_id IN ('PIHMNM-JO-buf10', 'PIHMNM-JO-buf25', 'PIHMNM-JO-buf50'), fishing_hours, 0))
        AS fishing_hours_jo_buffers,
      SUM(IF(layer = 'monument', fishing_hours, 0)) AS fishing_hours_monuments,
      SUM(IF(layer = 'monument' AND area_status = 'closed', fishing_hours, 0)) AS fishing_hours_monuments_closed,
      SUM(IF(area_id = 'PMNM-PM-expansion', fishing_hours, 0)) AS fishing_hours_pmnm_expansion,
      SUM(IF(area_id = 'EEZ-HI', fishing_hours, 0)) AS fishing_hours_eez_hi,
      SUM(IF(area_id = 'REGION-US', fishing_hours, 0)) AS fishing_hours_us_eez,
      SUM(IF(area_id = 'REGION-HS', fishing_hours, 0)) AS fishing_hours_high_seas,
      SUM(IF(area_id = 'REGION-OTHER', fishing_hours, 0)) AS fishing_hours_other_eez,
      SUM(IF(layer = 'region' AND in_reopening, fishing_hours, 0)) AS fishing_hours_in_reopening
    FROM
      `{bq_project}.{bq_dataset}.{trip_effort_table}`
    WHERE
      trip_id IN (SELECT trip_id FROM trips)
    GROUP BY
      trip_id
  )

SELECT
  t.*,
  a.* EXCEPT (trip_id)
FROM
  trips t
LEFT JOIN
  areas a
USING (trip_id)
