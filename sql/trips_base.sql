-- TRIPS BASE: every voyage of the vessels we follow, with both port lookups (layer 1, built once)
--
-- Plan: notes/2026-12-15-sql-pipeline-plan.md. Replaces the six trip builds of the current SQL (pihcmnm_trips,
-- pihcmnm_encounter_vessel_trips and the inline ones of the monument fishing and transit queries).
--
-- Vessels: the fleet (every ssvid of the AIS positions table, from fleet_years) and every vessel on either side of an encounter of the
-- encounters table, except encounters with fishing gear (AIS buoys make no trips). in_fleet / in_encounters say which.
-- Trips: GFW pipe v5 voyages_c3 with the rules shared by every current trip query: vessel ids with broadcast identity
-- data, both port visits with confidence >= 3, both ends known (each vessel's last, still open voyage is left out),
-- duration between {min_trip_duration_minutes} min and {max_trip_duration_days} days, overlapping {date_start} to
-- {date_end} (a trip may end after it). Every position of the AIS table is inside that period, so the period filter
-- never removes a trip that contains a position.
-- Ports, from both anchorage tables because the current queries use both:
--   departure_* / arrival_*: the named_anchorages view (pihcmnm_trips, monument fishing, transits)
--   departure_*_v2 / arrival_*_v2 ("v2": GFW's anchorage table named_anchorages_v20260302): {anchorages_table} (Pago Pago, US purse seine and encounter trip queries)
-- named_both: both anchorages are in the named_anchorages view. The monument fishing and transit queries inner-join
-- that view, so they only match positions to these trips.
-- No position-based columns here: they are added from positions (trips, built after it).
--
-- Parameters: {bq_project}, {bq_dataset}, {fleet_years_table}, {encounters_table}, {anchorages_table},
-- {date_start}, {date_end} (quoted dates), {min_trip_duration_minutes}, {max_trip_duration_days}
WITH
  fleet_ssvids AS (
    SELECT DISTINCT ssvid FROM `{bq_project}.{bq_dataset}.{fleet_years_table}`
  ),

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

  named AS (
    SELECT s2id, label, iso3, lat, lon FROM `global-fishing-watch.anchorages.named_anchorages`
  ),

  named_v2 AS (
    SELECT s2id, label, iso3, lat, lon FROM `{anchorages_table}`
  )

SELECT
  v.trip_id,
  v.ssvid,
  v.vessel_id,
  v.ssvid IN (SELECT ssvid FROM fleet_ssvids) AS in_fleet,
  v.ssvid IN (SELECT ssvid FROM encounter_ssvids) AS in_encounters,
  v.trip_start AS departure_time,
  v.trip_end AS arrival_time,
  TIMESTAMP_DIFF(v.trip_end, v.trip_start, SECOND) / 3600 AS duration_hours,
  v.trip_start_anchorage_id AS departure_anchorage_id,
  v.trip_start_confidence AS departure_confidence,
  dep.label AS departure_port,
  dep.iso3 AS departure_iso3,
  dep.lat AS departure_lat,
  dep.lon AS departure_lon,
  dep2.label AS departure_port_v2,
  dep2.iso3 AS departure_iso3_v2,
  dep2.lat AS departure_lat_v2,
  dep2.lon AS departure_lon_v2,
  v.trip_end_anchorage_id AS arrival_anchorage_id,
  v.trip_end_confidence AS arrival_confidence,
  arr.label AS arrival_port,
  arr.iso3 AS arrival_iso3,
  arr.lat AS arrival_lat,
  arr.lon AS arrival_lon,
  arr2.label AS arrival_port_v2,
  arr2.iso3 AS arrival_iso3_v2,
  arr2.lat AS arrival_lat_v2,
  arr2.lon AS arrival_lon_v2,
  dep.s2id IS NOT NULL AND arr.s2id IS NOT NULL AS named_both
FROM
  `global-fishing-watch.pipe_ais_v5_published.voyages_c3` v
JOIN
  reliable_vessel_ids
USING
  (ssvid, vessel_id)
LEFT JOIN named dep ON v.trip_start_anchorage_id = dep.s2id
LEFT JOIN named arr ON v.trip_end_anchorage_id = arr.s2id
LEFT JOIN named_v2 dep2 ON v.trip_start_anchorage_id = dep2.s2id
LEFT JOIN named_v2 arr2 ON v.trip_end_anchorage_id = arr2.s2id
WHERE
  (v.ssvid IN (SELECT ssvid FROM fleet_ssvids) OR v.ssvid IN (SELECT ssvid FROM encounter_ssvids))
  AND v.trip_start IS NOT NULL
  AND v.trip_end IS NOT NULL
  AND v.trip_start_confidence >= 3
  AND v.trip_end_confidence >= 3
  AND TIMESTAMP_DIFF(v.trip_end, v.trip_start, MINUTE) >= {min_trip_duration_minutes}
  AND TIMESTAMP_DIFF(v.trip_end, v.trip_start, DAY) <= {max_trip_duration_days}
  AND v.trip_end >= TIMESTAMP({date_start})
  AND v.trip_start < TIMESTAMP_ADD(TIMESTAMP({date_end}), INTERVAL 1 DAY)
