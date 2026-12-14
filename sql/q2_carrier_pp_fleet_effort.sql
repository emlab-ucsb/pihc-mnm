-- Q2 CARRIER TRIPS TO PAGO PAGO: fishing of the fishing vessels on the trips in which they met those carriers
--
-- One row per fishing vessel trip x grid cell, fishing positions only, for the trips of the fishing vessels (longliners
-- and purse seiners of the fleet) that held a published encounter with a carrier whose trip ended at the port. The trips
-- (and, per trip, the end of the vessel's last encounter with such a carrier) come from R (target
-- carrier_pp_fleet_trips) as a literal array. Fishing is split into before and after that last encounter: only the
-- fishing before it can have been transferred to that carrier.
-- Positions: the AIS positions table, timestamp > departure and <= arrival of the trip.
-- Fishing as in the trip tables: nnet_score > {fishing_score_threshold}, hours of the position (gaps included).
-- Grid: cells of {pixel_size} degree, lower-left corner (lon_bin, lat_bin), rounded as in sql/pihcmnm_effort_grid.sql.
--
-- Parameters: {bq_project}, {bq_dataset}, {ais_messages_table}, {pixel_size}, {fishing_score_threshold}, and
-- trips_array, ssvid_list and time_filter (literals built in R, so not written in braces here)
CREATE TEMP FUNCTION pixel_size() AS ({pixel_size});

WITH
  trips AS (
    SELECT
      *
    FROM
      UNNEST({trips_array})
  ),

  positions AS (
    SELECT
      t.trip_id,
      m.timestamp <= t.last_encounter_time AS before_encounter,
      m.hours,
      ROUND(FLOOR(ROUND(m.lon / pixel_size(), 6)) * pixel_size(), 6) AS lon_bin,
      ROUND(FLOOR(ROUND(m.lat / pixel_size(), 6)) * pixel_size(), 6) AS lat_bin
    FROM
      `{bq_project}.{bq_dataset}.{ais_messages_table}` m
    JOIN
      trips t
    ON
      m.ssvid = t.ssvid
      AND m.timestamp > t.departure_time
      AND m.timestamp <= t.arrival_time
    WHERE
      -- literal time windows (one per group of overlapping trips) so that only the needed partitions are read
      ({time_filter})
      AND m.ssvid IN UNNEST({ssvid_list})
      AND m.nnet_score > {fishing_score_threshold}
  )

SELECT
  trip_id,
  lon_bin,
  lat_bin,
  SUM(IF(before_encounter, hours, 0)) AS fishing_hours_before,
  SUM(IF(before_encounter, 0, hours)) AS fishing_hours_after
FROM
  positions
GROUP BY
  trip_id,
  lon_bin,
  lat_bin
