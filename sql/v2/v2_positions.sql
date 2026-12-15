-- V2 POSITIONS: every AIS position of the positions table, with its analysis areas and trips (layer 1)
--
-- Plan: notes/2026-12-15-sql-pipeline-plan.md. The only full read of {ais_messages_table} after its own build: the
-- spatial join to the analysis areas and the matching of positions to trips, which the current SQL repeats in each
-- query, are done once here. Built one year at a time (create_bq_partitioned_table_in_chunks), partitioned by
-- DATE(timestamp) and clustered by flag, ssvid.
--
-- One row per row of {ais_messages_table} (nothing dropped or merged). No two rows share ssvid and timestamp (checked
-- 2026-12-15 on all 950,880,622), so (ssvid, timestamp) is the key and seg_id is not kept.
-- Kept narrow, since every later query pays for the bytes it reads:
--   - vessel_class and main_engine_power_kw are single-valued per ssvid and year: join v2_fleet_years (ssvid, year)
--   - trips as INT64 keys (FARM_FINGERPRINT(trip_id), unique over v2_trips_base): join v2_trips_base on
--     FARM_FINGERPRINT(trip_id) = trip_key
--   - grid cell and Honolulu date are computed where needed (from lon / lat and timestamp)
-- Columns: ssvid, timestamp, lat, lon, hours, distance_nm, speed_knots, nnet_score, flag (as in {ais_messages_table}),
--   monument_area_id, buffer_area_id, eez_area_id, as_sector_area_id, region_area_id: the area of each layer of
--     {zones_table} the position falls in (ST_COVERS), NULL when none. Areas never overlap within a layer; on a shared
--     border the smaller area_id, as in every current query. region_area_id NULL = other EEZs (REGION-OTHER)
--   trip_key: the trip that contains the position (departure_time < timestamp <= arrival_time) among the fleet trips of
--     v2_trips_base, the shortest one when one MMSI has overlapping trips (then the smaller trip_id), as in
--     pihcmnm_trips and pihcmnm_trip_effort_by_area. NULL when no trip contains it (e.g. in port)
--   trip_key_named: the same among the trips with both ports in the named_anchorages view, as in the monument fishing
--     and transit queries (they order by duration only; the trip_id tie-break makes the choice reproducible)
--
-- Parameters: {bq_project}, {src_dataset}, {bq_dataset}, {ais_messages_table}, {zones_table}, {trips_base_table},
-- and {date_start}, {date_end} (quoted dates, filled per chunk)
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
      nnet_score,
      flag
    FROM
      `{bq_project}.{src_dataset}.{ais_messages_table}`
    WHERE
      DATE(timestamp) BETWEEN {date_start} AND {date_end}
  ),

  zones AS (
    SELECT
      area_id,
      layer,
      geometry
    FROM
      `{bq_project}.{src_dataset}.{zones_table}`
  ),

  -- One row per position with the area of each layer (smallest area_id on a shared border)
  areas AS (
    SELECT
      p.ssvid,
      p.timestamp,
      MIN(IF(z.layer = 'monument', z.area_id, NULL)) AS monument_area_id,
      MIN(IF(z.layer = 'buffer', z.area_id, NULL)) AS buffer_area_id,
      MIN(IF(z.layer = 'eez', z.area_id, NULL)) AS eez_area_id,
      MIN(IF(z.layer = 'as_sector', z.area_id, NULL)) AS as_sector_area_id,
      MIN(IF(z.layer = 'region', z.area_id, NULL)) AS region_area_id
    FROM
      pings p
    JOIN
      zones z
    ON
      ST_COVERS(z.geometry, ST_GEOGPOINT(p.lon, p.lat))
    GROUP BY
      p.ssvid,
      p.timestamp
  ),

  -- Fleet trips by vessel and day of this chunk, so positions join them on an equality (ssvid, day)
  trip_days AS (
    SELECT
      t.ssvid,
      day,
      ARRAY_AGG(STRUCT(t.trip_id, t.departure_time, t.arrival_time, t.named_both)) AS trips
    FROM
      `{bq_project}.{bq_dataset}.{trips_base_table}` t,
      UNNEST(GENERATE_DATE_ARRAY(
        GREATEST(DATE(t.departure_time), DATE({date_start})),
        LEAST(DATE(t.arrival_time), DATE({date_end}))
      )) AS day
    WHERE
      t.in_fleet
    GROUP BY
      t.ssvid,
      day
  )

SELECT
  p.* EXCEPT (seg_id),
  a.monument_area_id,
  a.buffer_area_id,
  a.eez_area_id,
  a.as_sector_area_id,
  a.region_area_id,
  FARM_FINGERPRINT((
    SELECT t.trip_id
    FROM UNNEST(d.trips) t
    WHERE p.timestamp > t.departure_time AND p.timestamp <= t.arrival_time
    ORDER BY TIMESTAMP_DIFF(t.arrival_time, t.departure_time, SECOND), t.trip_id
    LIMIT 1
  )) AS trip_key,
  FARM_FINGERPRINT((
    SELECT t.trip_id
    FROM UNNEST(d.trips) t
    WHERE t.named_both AND p.timestamp > t.departure_time AND p.timestamp <= t.arrival_time
    ORDER BY TIMESTAMP_DIFF(t.arrival_time, t.departure_time, SECOND), t.trip_id
    LIMIT 1
  )) AS trip_key_named
FROM
  pings p
LEFT JOIN
  areas a
USING
  (ssvid, timestamp)
LEFT JOIN
  trip_days d
ON
  p.ssvid = d.ssvid
  AND DATE(p.timestamp) = d.day
