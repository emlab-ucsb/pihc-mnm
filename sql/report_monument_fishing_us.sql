-- REPORT: US fishing inside the monument areas, by vessel, area, trip and closure status (pipeline 02)
--
-- Every US-flagged AIS position classified as fishing (nnet_score > {fishing_score_threshold}) that
-- falls inside a monument area (position-level: the exact coordinates, not a grid cell), with whether the
-- area was CLOSED or OPEN to commercial fishing at that moment (area_status):
--   - PIHMNM cores (Howland & Baker, Kingman & Palmyra, Jarvis, Johnston, Wake), Rose Atoll and the
--     Papahanaumokuakea 2006 monument: closed during the whole period;
--   - PIHMNM 50-200 nm band (2014 expansion): closed, except open during the 2025 reopening
--     ({reopening_start} to {reopening_end}, dates in Honolulu time);
--   - Papahanaumokuakea 2016 expansion: open until the proclamation, closed from {pmnm_expansion_closed}.
-- Positions are matched to the trip that contains them (GFW pipe v5 voyages, built as in ocean-ghg /
-- ocean-ghg-ct-ers) with its departure / arrival times and ports; positions with no matching trip are
-- kept with empty trip columns. Public identifiers (name, callsign, IMO) come from GFW pipe v5 vessel
-- identity in the year of the fishing.
-- One row per vessel x area x trip x area_status (positions with no matching trip: per month instead of
-- trip), with the first and last fishing position inside the area (UTC timestamps), the time between them
-- (span_hours), the fishing days (Honolulu dates), positions and hours. Fishing while closed is apparent
-- fishing from AIS and GFW's fishing model, not a confirmed violation.
-- Parameters: {bq_project}, {bq_dataset}, {ais_messages_table}, {zones_table}, {fishing_score_threshold},
-- {reopening_start}, {reopening_end}, {pmnm_expansion_closed}, {min_trip_duration_minutes},
-- {max_trip_duration_days}
WITH
  fishing_pings AS (
    SELECT
      ssvid,
      timestamp,
      lat,
      lon,
      hours,
      vessel_class
    FROM
      `{bq_project}.{bq_dataset}.{ais_messages_table}`
    WHERE
      flag = 'USA'
      AND IFNULL(nnet_score > {fishing_score_threshold}, FALSE)
  ),

  monuments AS (
    SELECT
      area_id,
      geometry
    FROM
      `{bq_project}.{bq_dataset}.{zones_table}`
    WHERE
      layer = 'monument'
  ),

  -- Fishing positions inside a monument area, with the area's status at that moment
  inside AS (
    SELECT
      p.*,
      m.area_id,
      DATE(p.timestamp, 'Pacific/Honolulu') AS local_date,
      CASE
        WHEN m.area_id LIKE 'PIHMNM-%-expansion'
             AND DATE(p.timestamp, 'Pacific/Honolulu') BETWEEN '{reopening_start}' AND '{reopening_end}'
          THEN 'open'
        WHEN m.area_id = 'PMNM-PM-expansion'
             AND DATE(p.timestamp, 'Pacific/Honolulu') < '{pmnm_expansion_closed}'
          THEN 'open'
        ELSE 'closed'
      END AS area_status
    FROM
      fishing_pings p
    JOIN
      monuments m
    ON
      ST_COVERS(m.geometry, ST_GEOGPOINT(p.lon, p.lat))
    -- Monument areas never overlap: a position exactly on a shared border (e.g. core / expansion)
    -- counts in one area only (the smaller area_id), as in the other queries
    QUALIFY
      ROW_NUMBER() OVER (PARTITION BY p.ssvid, p.timestamp ORDER BY m.area_id) = 1
  ),

  -- Trips (port to port) of these vessels, as in ocean-ghg sql/ais/voyage_info.sql (used by
  -- ocean-ghg-ct-ers): GFW pipe v5 voyages with confidence >= 3 at both ends, only vessel_ids with some
  -- broadcast identity (no "ghost" vessel_ids, which give overlapping trips), both ports resolved in
  -- named_anchorages, and durations between {min_trip_duration_minutes} min and {max_trip_duration_days} days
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

  trips AS (
    SELECT
      v.ssvid,
      v.vessel_id,
      v.trip_id,
      v.trip_start,
      v.trip_end,
      dep.label AS departure_port,
      dep.iso3 AS departure_iso3,
      arr.label AS arrival_port,
      arr.iso3 AS arrival_iso3
    FROM
      `global-fishing-watch.pipe_ais_v5_published.voyages_c3` v
    JOIN
      reliable_vessel_ids
    USING
      (ssvid, vessel_id)
    JOIN
      `global-fishing-watch.anchorages.named_anchorages` dep
    ON
      v.trip_start_anchorage_id = dep.s2id
    JOIN
      `global-fishing-watch.anchorages.named_anchorages` arr
    ON
      v.trip_end_anchorage_id = arr.s2id
    WHERE
      v.ssvid IN (SELECT DISTINCT ssvid FROM inside)
      AND v.trip_start_confidence >= 3
      AND v.trip_end_confidence >= 3
      AND TIMESTAMP_DIFF(v.trip_end, v.trip_start, MINUTE) >= {min_trip_duration_minutes}
      AND TIMESTAMP_DIFF(v.trip_end, v.trip_start, DAY) <= {max_trip_duration_days}
  ),

  -- Each position matched to the trip that contains it (positions with no matching trip are kept,
  -- with empty trip columns). If one MMSI has overlapping trips under several vessel_ids, keep the
  -- shortest trip.
  with_trip AS (
    SELECT
      i.*,
      t.vessel_id,
      t.trip_id,
      t.trip_start,
      t.trip_end,
      t.departure_port,
      t.departure_iso3,
      t.arrival_port,
      t.arrival_iso3,
      -- Grouping key: the trip, or (no matching trip) the vessel's month, so rows never span years
      COALESCE(t.trip_id, CONCAT('no_trip_', FORMAT_DATE('%Y-%m', i.local_date))) AS trip_key
    FROM
      inside i
    LEFT JOIN
      trips t
    ON
      i.ssvid = t.ssvid
      AND i.timestamp > t.trip_start
      AND i.timestamp <= t.trip_end
    QUALIFY
      ROW_NUMBER() OVER (
        PARTITION BY i.ssvid, i.timestamp
        ORDER BY TIMESTAMP_DIFF(t.trip_end, t.trip_start, SECOND)
      ) = 1
  ),

  by_trip AS (
    SELECT
      ssvid,
      area_id,
      area_status,
      trip_key,
      ANY_VALUE(trip_id) AS trip_id,
      ANY_VALUE(vessel_id) AS vessel_id,
      ANY_VALUE(vessel_class) AS vessel_class,
      -- First and last fishing position inside the area on that trip (UTC), and the time between them
      MIN(timestamp) AS first_fishing_ping,
      MAX(timestamp) AS last_fishing_ping,
      TIMESTAMP_DIFF(MAX(timestamp), MIN(timestamp), SECOND) / 3600 AS span_hours,
      COUNT(DISTINCT local_date) AS fishing_days,
      COUNT(*) AS fishing_pings,
      SUM(hours) AS fishing_hours,
      ANY_VALUE(trip_start) AS departure_time,
      ANY_VALUE(departure_port) AS departure_port,
      ANY_VALUE(departure_iso3) AS departure_iso3,
      ANY_VALUE(trip_end) AS arrival_time,
      ANY_VALUE(arrival_port) AS arrival_port,
      ANY_VALUE(arrival_iso3) AS arrival_iso3
    FROM
      with_trip
    GROUP BY
      ssvid,
      area_id,
      area_status,
      trip_key
  ),

  -- Public identifiers (name, callsign, IMO) by ssvid and year, from GFW pipe v5 vessel identity (the
  -- vessel_id with most positions that year)
  identity AS (
    SELECT
      ssvid,
      year,
      ARRAY_AGG(STRUCT(self_reported_shipname AS shipname, self_reported_callsign AS callsign,
                       self_reported_imo AS imo) ORDER BY positions DESC LIMIT 1)[OFFSET(0)] AS id
    FROM
      `global-fishing-watch.pipe_ais_identity_v5_partners_published.product_vessel_info_summary`
    WHERE
      ssvid IN (SELECT DISTINCT ssvid FROM inside)
    GROUP BY
      ssvid,
      year
  )

SELECT
  t.area_id,
  t.area_status,
  t.ssvid,
  t.vessel_id,
  i.id.shipname AS shipname,
  i.id.callsign AS callsign,
  i.id.imo AS imo,
  t.vessel_class,
  t.first_fishing_ping,
  t.last_fishing_ping,
  t.span_hours,
  t.fishing_days,
  t.fishing_pings,
  t.fishing_hours,
  t.trip_id,
  t.departure_time,
  t.departure_port,
  t.departure_iso3,
  t.arrival_time,
  t.arrival_port,
  t.arrival_iso3
FROM
  by_trip t
LEFT JOIN
  identity i
ON
  t.ssvid = i.ssvid
  AND EXTRACT(YEAR FROM t.first_fishing_ping) = i.year
ORDER BY
  t.area_id,
  t.first_fishing_ping,
  t.ssvid
