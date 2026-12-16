-- CARRIER FLEET FISHING (download carrier_fleet_fishing_positions.csv.gz): the fishing positions of the fleet
-- vessels on their trips with a carrier encounter (layer 3; replaces sql/q2_carrier_pp_fleet_effort.sql (run twice) and
-- sql/q3_carrier_fleet_fishing_hourly.sql and their R-built trip literals)
--
-- One row per fishing position (nnet_score > {fishing_score_threshold}): ssvid, timestamp, hours and the {pixel_size}
-- degree cell (lower-left corner, rounded as in pihcmnm_effort_grid). R (r/functions_derived.R, carrier_fleet_cells() and
-- carrier_fleet_hourly()) builds the three per-question tables from it with the report's own trip lists (carrier_pp_fleet_trips, q3_enc_fleet_trips) and the
-- same joins and time filters as those queries, so the results are the same.
-- Positions kept: of the fleet vessels, between departure and arrival of a trip of {encounter_trips_table} that fully
-- contains a published encounter with a carrier (partner_class 'carrier') where
--   - the carrier's trip containing the encounter ends at {port_label} (the carriers that went on to Pago Pago), or
--   - the fleet vessel is a US purse seiner (fleet_flag USA, not a drifting longliner)
-- This is a superset of the trips of both trip lists (which add the WCPFC area, the shortest containing trip and the
-- other R rules).
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {encounter_trips_table},
-- {encounters_table}, {port_label}, {pixel_size}, {fishing_score_threshold}
WITH
  trips AS (
    SELECT ssvid, trip_id, departure_time, arrival_time, arrival_port
    FROM `{bq_project}.{bq_dataset}.{encounter_trips_table}`
  ),

  carrier_enc AS (
    SELECT encounter_id, fleet_ssvid, fleet_flag, fleet_class, partner_ssvid, start_time, end_time
    FROM `{bq_project}.{bq_dataset}.{encounters_table}`
    WHERE is_published AND partner_class = 'carrier'
  ),

  -- encounters whose carrier trip (any trip of the carrier containing it) ends at the port
  carrier_to_port AS (
    SELECT DISTINCT e.encounter_id
    FROM carrier_enc e
    JOIN trips t
    ON t.ssvid = e.partner_ssvid AND e.start_time >= t.departure_time AND e.end_time <= t.arrival_time
    WHERE t.arrival_port = '{port_label}'
  ),

  fleet_trips AS (
    SELECT DISTINCT t.ssvid, t.departure_time, t.arrival_time
    FROM carrier_enc e
    JOIN trips t
    ON t.ssvid = e.fleet_ssvid AND e.start_time >= t.departure_time AND e.end_time <= t.arrival_time
    WHERE e.encounter_id IN (SELECT encounter_id FROM carrier_to_port)
      OR (e.fleet_flag = 'USA' AND e.fleet_class != 'drifting_longlines')
  )

SELECT DISTINCT
  p.ssvid,
  p.timestamp,
  p.hours,
  ROUND(FLOOR(ROUND(p.lon / {pixel_size}, 6)) * {pixel_size}, 6) AS lon_bin,
  ROUND(FLOOR(ROUND(p.lat / {pixel_size}, 6)) * {pixel_size}, 6) AS lat_bin
FROM
  `{bq_project}.{bq_dataset}.{positions_table}` p
JOIN
  fleet_trips t
ON
  p.ssvid = t.ssvid
  AND p.timestamp > t.departure_time
  AND p.timestamp <= t.arrival_time
WHERE
  p.nnet_score > {fishing_score_threshold}
ORDER BY
  p.ssvid,
  p.timestamp
