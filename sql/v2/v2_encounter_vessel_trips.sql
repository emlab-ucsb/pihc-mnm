-- V2 ENCOUNTER VESSEL TRIPS (download encounter_vessel_trips.csv): only the trips of the encounter vessels that the
-- encounter analysis reads (layer 3; replaces the 283 MB download of every trip of every encounter vessel)
--
-- R (r/functions_q2_encounters.R) reads two kinds of trips from that file:
--   - the trip that fully contains each encounter, for both vessels (enc_containing_trip(): start_time >= departure and
--     end_time <= arrival, the shortest one); the carrier and US purse seine trip tables reuse those trips
--   - every arrival at {port_label} of an encounter vessel (the first one after the encounter)
-- So this keeps the trips of {encounter_trips_table} that contain an encounter of that vessel (encounters without
-- fishing gear, either side) or arrive at {port_label}, with the same columns and row order (ssvid, departure time),
-- and R gives the same results. {encounter_trips_table}: the frozen download of the current pipeline
-- (v2_encounter_vessel_trips_frozen, loaded from data/bq_gfw_analysis/encounter_vessel_trips.csv) for the validation;
-- sql/pihcmnm_encounter_vessel_trips.sql builds the same table from today's GFW voyages for a refresh.
--
-- Parameters: {bq_project}, {bq_dataset}, {src_dataset}, {encounter_trips_table}, {encounters_table}, {port_label}
WITH
  enc AS (
    SELECT fleet_ssvid AS ssvid, start_time, end_time FROM `{bq_project}.{src_dataset}.{encounters_table}`
    WHERE IFNULL(partner_class, '') != 'gear'
    UNION ALL
    SELECT partner_ssvid, start_time, end_time FROM `{bq_project}.{src_dataset}.{encounters_table}`
    WHERE IFNULL(partner_class, '') != 'gear'
  ),

  containing AS (
    SELECT DISTINCT
      t.trip_id
    FROM
      `{bq_project}.{bq_dataset}.{encounter_trips_table}` t
    JOIN
      enc e
    ON
      e.ssvid = t.ssvid
      AND e.start_time >= t.departure_time
      AND e.end_time <= t.arrival_time
  )

SELECT
  t.*
FROM
  `{bq_project}.{bq_dataset}.{encounter_trips_table}` t
WHERE
  t.trip_id IN (SELECT trip_id FROM containing)
  OR t.arrival_port = '{port_label}'
ORDER BY
  t.ssvid,
  t.departure_time
