-- REPORT: US non-fishing presence (transits) inside the monuments and their buffer areas, by vessel,
-- area and trip (pipeline 02)
--
-- US-flagged AIS positions NOT classified as fishing (nnet_score = 0; positions with no score are left
-- out), not following an AIS gap longer than {gap_hours} h (such a position carries the whole gap),
-- inside each monument area (core / expansion) and buffer ring. Each position counts in one area (core,
-- expansion and rings never overlap; on a shared border, the smaller area_id).
-- Positions are matched to the trip that contains them (GFW pipe v5 voyages, built as in ocean-ghg /
-- ocean-ghg-ct-ers), and only positions inside a trip are kept: a trip runs from the end of one port
-- visit to the start of the next, so time in port is excluded. Public identifiers (name, callsign, IMO)
-- come from GFW pipe v5 vessel identity in the year the trip started.
-- One row per vessel x area x trip: first / last non-fishing position in the area (UTC), positions, hours, distance (nm), and
-- the hours / distance of positions moving faster than {transit_speed_knots} knots (transiting, as
-- opposed to drifting or stopped).
-- Parameters: {bq_project}, {bq_dataset}, {ais_messages_table}, {zones_table}, {gap_hours},
-- {transit_speed_knots}, {min_trip_duration_minutes}, {max_trip_duration_days}
WITH
  pings AS (
    SELECT
      ssvid,
      seg_id,
      timestamp,
      lat,
      lon,
      hours,
      distance_nm,
      speed_knots,
      vessel_class
    FROM
      `{bq_project}.{bq_dataset}.{ais_messages_table}`
    WHERE
      flag = 'USA'
      AND nnet_score = 0
      AND hours <= {gap_hours}
  ),

  areas AS (
    SELECT
      area_id,
      geometry
    FROM
      `{bq_project}.{bq_dataset}.{zones_table}`
    WHERE
      layer IN ('monument', 'buffer')
  ),

  -- Non-fishing positions inside a monument area or buffer ring (one area per position)
  inside AS (
    SELECT
      p.*,
      a.area_id
    FROM
      pings p
    JOIN
      areas a
    ON
      ST_COVERS(a.geometry, ST_GEOGPOINT(p.lon, p.lat))
    QUALIFY
      ROW_NUMBER() OVER (PARTITION BY p.ssvid, p.seg_id, p.timestamp ORDER BY a.area_id) = 1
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

  -- Positions inside a trip (if one MMSI has overlapping trips under several vessel_ids, keep the
  -- shortest trip). Positions in no trip (in port, or before / after the known trips) are dropped.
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
      t.arrival_iso3
    FROM
      inside i
    JOIN
      trips t
    ON
      i.ssvid = t.ssvid
      AND i.timestamp > t.trip_start
      AND i.timestamp <= t.trip_end
    QUALIFY
      ROW_NUMBER() OVER (
        PARTITION BY i.ssvid, i.seg_id, i.timestamp
        ORDER BY TIMESTAMP_DIFF(t.trip_end, t.trip_start, SECOND)
      ) = 1
  ),

  by_trip AS (
    SELECT
      ssvid,
      area_id,
      trip_id,
      ANY_VALUE(vessel_id) AS vessel_id,
      ANY_VALUE(vessel_class) AS vessel_class,
      -- First and last non-fishing position inside the area on that trip (UTC)
      MIN(timestamp) AS first_ping,
      MAX(timestamp) AS last_ping,
      COUNT(*) AS pings,
      SUM(hours) AS hours,
      SUM(distance_nm) AS distance_nm,
      SUM(IF(speed_knots > {transit_speed_knots}, hours, 0)) AS hours_moving,
      SUM(IF(speed_knots > {transit_speed_knots}, distance_nm, 0)) AS distance_nm_moving,
      ANY_VALUE(trip_start) AS departure_time,
      ANY_VALUE(trip_end) AS arrival_time,
      ANY_VALUE(departure_port) AS departure_port,
      ANY_VALUE(departure_iso3) AS departure_iso3,
      ANY_VALUE(arrival_port) AS arrival_port,
      ANY_VALUE(arrival_iso3) AS arrival_iso3
    FROM
      with_trip
    GROUP BY
      ssvid,
      area_id,
      trip_id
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
      ssvid IN (SELECT DISTINCT ssvid FROM by_trip)
    GROUP BY
      ssvid,
      year
  )

SELECT
  t.area_id,
  t.ssvid,
  t.vessel_id,
  i.id.shipname AS shipname,
  i.id.callsign AS callsign,
  i.id.imo AS imo,
  t.vessel_class,
  t.first_ping,
  t.last_ping,
  t.pings,
  t.hours,
  t.distance_nm,
  t.hours_moving,
  t.distance_nm_moving,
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
  AND EXTRACT(YEAR FROM t.departure_time) = i.year
ORDER BY
  t.area_id,
  t.first_ping,
  t.ssvid
