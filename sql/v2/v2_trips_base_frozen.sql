-- V2 TRIPS BASE, FROZEN: the fleet trips of v2_trips_base taken from the current trips table (pihcmnm_trips, built
-- 2026-11-26) instead of today's GFW voyages (layer 1, validation)
--
-- GFW reprocessed voyages_c3 / vessel_info after the current tables were built (2026-12-09 / 2026-12-15): rebuilding
-- the trips from today's voyages adds 153 trips, drops 16 and changes 170 (dates, ports, confidence), and moves
-- positions between overlapping trips of those vessels. sql/v2/v2_trips_base.sql reproduces the current trips exactly
-- apart from those (checked 2026-12-15: zero unexplained differences). To compare the v2 outputs with the current ones
-- value by value, v2 uses the same voyage records as the current tables: this query. sql/v2/v2_trips_base.sql is the
-- version to use when the data are refreshed.
--
-- Same columns as sql/v2/v2_trips_base.sql. Fleet trips only (in_fleet = TRUE): every trip of pihcmnm_trips. Its
-- voyages already follow the rules of v2_trips_base (reliable vessel ids, confidence >= 3, both ends known, duration
-- limits, overlapping the period) plus the fleet vessel-year filter, which never removes a trip that contains a
-- position. Ports: departure_* / arrival_* as stored in pihcmnm_trips (named_anchorages view); *_v2 from
-- {anchorages_v2_table}; named_both = both anchorages in the named_anchorages view (unchanged since 2026-07-03).
--
-- Parameters: {bq_project}, {src_dataset}, {trips_table}, {encounters_table}, {anchorages_v2_table}
WITH
  encounter_ssvids AS (
    SELECT fleet_ssvid AS ssvid FROM `{bq_project}.{src_dataset}.{encounters_table}`
    WHERE IFNULL(partner_class, '') != 'gear'
    UNION DISTINCT
    SELECT partner_ssvid FROM `{bq_project}.{src_dataset}.{encounters_table}`
    WHERE IFNULL(partner_class, '') != 'gear'
  ),

  named AS (
    SELECT s2id FROM `global-fishing-watch.anchorages.named_anchorages`
  ),

  named_v2 AS (
    SELECT s2id, label, iso3, lat, lon FROM `{anchorages_v2_table}`
  )

SELECT
  t.trip_id,
  t.ssvid,
  t.vessel_id,
  TRUE AS in_fleet,
  t.ssvid IN (SELECT ssvid FROM encounter_ssvids) AS in_encounters,
  t.departure_time,
  t.arrival_time,
  TIMESTAMP_DIFF(t.arrival_time, t.departure_time, SECOND) / 3600 AS duration_hours,
  t.departure_anchorage_id,
  t.departure_confidence,
  t.departure_port,
  t.departure_iso3,
  t.departure_lat,
  t.departure_lon,
  dep2.label AS departure_port_v2,
  dep2.iso3 AS departure_iso3_v2,
  dep2.lat AS departure_lat_v2,
  dep2.lon AS departure_lon_v2,
  t.arrival_anchorage_id,
  t.arrival_confidence,
  t.arrival_port,
  t.arrival_iso3,
  t.arrival_lat,
  t.arrival_lon,
  arr2.label AS arrival_port_v2,
  arr2.iso3 AS arrival_iso3_v2,
  arr2.lat AS arrival_lat_v2,
  arr2.lon AS arrival_lon_v2,
  dep.s2id IS NOT NULL AND arr.s2id IS NOT NULL AS named_both
FROM
  `{bq_project}.{src_dataset}.{trips_table}` t
LEFT JOIN named dep ON t.departure_anchorage_id = dep.s2id
LEFT JOIN named arr ON t.arrival_anchorage_id = arr.s2id
LEFT JOIN named_v2 dep2 ON t.departure_anchorage_id = dep2.s2id
LEFT JOIN named_v2 arr2 ON t.arrival_anchorage_id = arr2.s2id
