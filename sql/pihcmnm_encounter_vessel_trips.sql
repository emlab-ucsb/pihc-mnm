-- ENCOUNTER VESSEL TRIPS: every trip (port to port) of the vessels in the encounters table, both sides
--
-- For following an encounter to the next port of each vessel (Q2: carriers and other partners arriving at Pago
-- Pago after meeting our fleet; Q3: encounters of the US purse seine fleet). One row per trip, as GFW gives it:
-- no matching to encounters, chaining of short port-to-port hops or other classification here (done in R, by
-- ssvid and time: the trip whose departure < encounter start and arrival >= encounter end).
--
-- Vessels: every ssvid of the encounters table ({encounters_table}), fleet and partner side, except encounters with
-- fishing gear (AIS buoys). All their trips are kept, not only the trips with an encounter, so the next ports
-- after the first stop can be followed.
-- Trips: GFW pipe v5 voyages_c3, the same rules as the trips table (sql/pihcmnm_trips.sql): both port visits with
-- confidence >= 3, vessel ids with broadcast identity data, both ends known (each vessel's last, still open
-- voyage is left out), durations between {min_trip_duration_minutes} min and {max_trip_duration_days} days,
-- overlapping the analysis period ({date_start} to {date_end}). A trip may end after {date_end}.
-- Ports: names, iso3 and positions from {anchorages_table}. Unnamed anchorages are kept (port NULL).
--
-- Parameters: {date_start}, {date_end} (quoted dates), {bq_project}, {bq_dataset}, {encounters_table},
-- {anchorages_table}, {min_trip_duration_minutes}, {max_trip_duration_days}
WITH
  -- Encounters with fishing gear (AIS buoys, partner_class 'gear', ~95% of the table) are left out: buoys make no trips
  encounter_ssvids AS (
    SELECT fleet_ssvid AS ssvid FROM `{bq_project}.{bq_dataset}.{encounters_table}`
    WHERE IFNULL(partner_class, '') != 'gear'
    UNION DISTINCT
    SELECT partner_ssvid FROM `{bq_project}.{bq_dataset}.{encounters_table}`
    WHERE IFNULL(partner_class, '') != 'gear'
  ),

  reliable_vessel_ids AS (
    SELECT
      ssvid,
      vessel_id
    FROM
      `global-fishing-watch.pipe_ais_v5_published.vessel_info`
    WHERE
      COALESCE(shipname.count, callsign.count, imo.count, n_shipname.count, n_callsign.count,
               n_imo.count, length.count, width.count) IS NOT NULL
  ),

  anchorages AS (
    SELECT
      s2id,
      label,
      iso3,
      lat,
      lon
    FROM
      `{anchorages_table}`
  )

SELECT
  v.ssvid,
  v.vessel_id,
  v.trip_id,
  v.trip_start AS departure_time,
  v.trip_end AS arrival_time,
  TIMESTAMP_DIFF(v.trip_end, v.trip_start, SECOND) / 3600 AS duration_hours,
  v.trip_start_anchorage_id AS departure_anchorage_id,
  dep.label AS departure_port,
  dep.iso3 AS departure_iso3,
  dep.lat AS departure_lat,
  dep.lon AS departure_lon,
  v.trip_start_confidence AS departure_confidence,
  v.trip_end_anchorage_id AS arrival_anchorage_id,
  arr.label AS arrival_port,
  arr.iso3 AS arrival_iso3,
  arr.lat AS arrival_lat,
  arr.lon AS arrival_lon,
  v.trip_end_confidence AS arrival_confidence
FROM
  `global-fishing-watch.pipe_ais_v5_published.voyages_c3` v
JOIN
  reliable_vessel_ids
USING
  (ssvid, vessel_id)
LEFT JOIN
  anchorages dep
ON
  v.trip_start_anchorage_id = dep.s2id
LEFT JOIN
  anchorages arr
ON
  v.trip_end_anchorage_id = arr.s2id
WHERE
  v.ssvid IN (SELECT ssvid FROM encounter_ssvids)
  AND v.trip_start IS NOT NULL
  AND v.trip_end IS NOT NULL
  AND v.trip_start_confidence >= 3
  AND v.trip_end_confidence >= 3
  AND TIMESTAMP_DIFF(v.trip_end, v.trip_start, MINUTE) >= {min_trip_duration_minutes}
  AND TIMESTAMP_DIFF(v.trip_end, v.trip_start, DAY) <= {max_trip_duration_days}
  AND v.trip_end >= TIMESTAMP({date_start})
  AND v.trip_start < TIMESTAMP_ADD(TIMESTAMP({date_end}), INTERVAL 1 DAY)
ORDER BY
  v.ssvid,
  v.trip_start
