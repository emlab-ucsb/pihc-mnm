-- Q2 PORT TRIPS, ALL VESSELS: every trip of ANY vessel (any class, any flag) that arrives at or departs from one
-- port (Pago Pago)
--
-- For the vessels our fleet tables do not cover: fish carriers (reefers), bunkers, support vessels, cargo, and
-- fishing vessels outside the fleet definition. Fleet vessels are included too, so this table can be checked
-- against sql/q2_port_trips.sql. One row per trip, as GFW gives it: no chaining or classification here (in R).
--
-- Trips: GFW pipe v5 voyages_c3, the same rules as the trips table (sql/pihcmnm_trips.sql): both port visits with
-- confidence >= 3, vessel ids with broadcast identity data, both ends known, durations between
-- {min_trip_duration_minutes} min and {max_trip_duration_days} days, overlapping the analysis period
-- ({date_start} to {date_end}).
-- Ports: names, iso3 and positions from {anchorages_table}. Port = anchorages labelled '{port_label}'.
-- Vessel: class (prod_geartype) and flag (gfw_best_flag) from product_vessel_info_summary, by ssvid and the
-- year of arrival (class: the vessel_id with the most positions that year, as for the fleet). Vessel names:
-- matched later to registry identities by MMSI and time, as in the report tables.
-- Flags: is_port_arrival, is_port_departure.
--
-- Parameters: {date_start}, {date_end} (quoted dates), {anchorages_table}, {port_label},
-- {min_trip_duration_minutes}, {max_trip_duration_days}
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

  port_s2ids AS (
    SELECT
      s2id
    FROM
      anchorages
    WHERE
      label = '{port_label}'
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

  -- Vessel class by ssvid and year: the vessel_id with the most positions that year wins.
  -- Ties: two vessel_ids of one ssvid can have exactly the same positions in a year (one identity
  -- matched to a registry, one not), with different classes, e.g. 'carrier' (registry_is_carrier)
  -- vs 'other_non_fishing' (machine_learning_prediction). About 8,000 ssvid-years in 2015-2026.
  -- Ordering by positions alone then picks one at random, and two queries can disagree. Ties are
  -- broken by the source of the class: GFW's manual override first, then registry-based sources,
  -- then the model, then 'not_applicable', and finally vessel_id, so the pick is deterministic
  -- (checked 2026-12-14).
  vessel_by_year AS (
    SELECT
      ssvid,
      year,
      ARRAY_AGG(prod_geartype IGNORE NULLS
        ORDER BY
          positions DESC,
          CASE prod_geartype_source
            WHEN 'vessel_class_override' THEN 0
            WHEN 'machine_learning_prediction' THEN 2
            WHEN 'not_applicable' THEN 3
            ELSE 1
          END,
          vessel_id
        LIMIT 1)[SAFE_OFFSET(0)] AS vessel_class,
      ANY_VALUE(gfw_best_flag) AS flag
    FROM
      `global-fishing-watch.pipe_ais_identity_v5_partners_published.product_vessel_info_summary`
    GROUP BY
      ssvid,
      year
  ),

  trips AS (
    SELECT
      v.ssvid,
      v.vessel_id,
      v.trip_id,
      v.trip_start AS departure_time,
      v.trip_end AS arrival_time,
      TIMESTAMP_DIFF(v.trip_end, v.trip_start, SECOND) / 3600 AS duration_hours,
      v.trip_start_anchorage_id AS departure_anchorage_id,
      v.trip_start_confidence AS departure_confidence,
      v.trip_end_anchorage_id AS arrival_anchorage_id,
      v.trip_end_confidence AS arrival_confidence,
      v.trip_end_anchorage_id IN (SELECT s2id FROM port_s2ids) AS is_port_arrival,
      v.trip_start_anchorage_id IN (SELECT s2id FROM port_s2ids) AS is_port_departure
    FROM
      `global-fishing-watch.pipe_ais_v5_published.voyages_c3` v
    JOIN
      reliable_vessel_ids
    USING
      (ssvid, vessel_id)
    WHERE
      (v.trip_end_anchorage_id IN (SELECT s2id FROM port_s2ids)
       OR v.trip_start_anchorage_id IN (SELECT s2id FROM port_s2ids))
      AND v.trip_start IS NOT NULL
      AND v.trip_end IS NOT NULL
      AND v.trip_start_confidence >= 3
      AND v.trip_end_confidence >= 3
      AND TIMESTAMP_DIFF(v.trip_end, v.trip_start, MINUTE) >= {min_trip_duration_minutes}
      AND TIMESTAMP_DIFF(v.trip_end, v.trip_start, DAY) <= {max_trip_duration_days}
      AND v.trip_end >= TIMESTAMP({date_start})
      AND v.trip_start < TIMESTAMP_ADD(TIMESTAMP({date_end}), INTERVAL 1 DAY)
  )

SELECT
  t.ssvid,
  t.vessel_id,
  t.trip_id,
  vy.vessel_class,
  vy.flag,
  t.departure_time,
  t.arrival_time,
  t.duration_hours,
  t.departure_anchorage_id,
  dep.label AS departure_port,
  dep.iso3 AS departure_iso3,
  dep.lat AS departure_lat,
  dep.lon AS departure_lon,
  t.departure_confidence,
  t.arrival_anchorage_id,
  arr.label AS arrival_port,
  arr.iso3 AS arrival_iso3,
  arr.lat AS arrival_lat,
  arr.lon AS arrival_lon,
  t.arrival_confidence,
  t.is_port_arrival,
  t.is_port_departure
FROM
  trips t
LEFT JOIN
  vessel_by_year vy
ON
  t.ssvid = vy.ssvid
  AND EXTRACT(YEAR FROM t.arrival_time) = vy.year
LEFT JOIN
  anchorages dep
ON
  t.departure_anchorage_id = dep.s2id
LEFT JOIN
  anchorages arr
ON
  t.arrival_anchorage_id = arr.s2id
ORDER BY
  t.ssvid,
  t.arrival_time
