-- V2 MONUMENT FISHING TRIPS (download monument_fishing_trips.csv, public comment): the fishing of every trip that
-- fished inside a monument area, inside vs outside the area (layer 3; replaces sql/public_comment_monument_fishing_trips.sql
-- and its R-built trip list)
--
-- Same rows and columns as sql/public_comment_monument_fishing_trips.sql (see its header). Trips: the distinct trips of
-- v2_monument_fishing (rows with a trip). Fishing positions (US flag, nnet_score > {fishing_score_threshold}) between
-- departure and arrival of these trips; when two of them overlap, the shortest one (as that query, among these trips
-- only). Monument area from v2_positions, status from the same rules; vessel class from v2_fleet_years;
-- is_conservative: speed below the transit speed of the gear ({cut_longline_knots} kn longline,
-- {cut_purse_seine_knots} kn purse seine) and not after a gap longer than {max_gap_hours} h. Duration, coverage and
-- edge-bridged hours from v2_trips.
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {fleet_years_table}, {monument_fishing_table},
-- {trips_table}, {fishing_score_threshold}, {reopening_start}, {reopening_end}, {pmnm_expansion_closed},
-- {max_gap_hours}, {cut_longline_knots}, {cut_purse_seine_knots}
WITH
  trips AS (
    SELECT DISTINCT
      trip_id,
      ssvid,
      departure_time,
      arrival_time
    FROM
      `{bq_project}.{bq_dataset}.{monument_fishing_table}`
    WHERE
      trip_id IS NOT NULL
  ),

  fishing AS (
    SELECT
      t.trip_id,
      p.ssvid,
      p.timestamp,
      p.hours,
      p.speed_knots,
      f.vessel_class,
      p.monument_area_id AS area_id
    FROM
      `{bq_project}.{bq_dataset}.{positions_table}` p
    JOIN
      trips t
    ON
      p.ssvid = t.ssvid
      AND p.timestamp > t.departure_time
      AND p.timestamp <= t.arrival_time
    JOIN
      `{bq_project}.{bq_dataset}.{fleet_years_table}` f
    ON
      p.ssvid = f.ssvid
      AND EXTRACT(YEAR FROM p.timestamp) = f.year
    WHERE
      p.flag = 'USA'
      AND IFNULL(p.nnet_score > {fishing_score_threshold}, FALSE)
    QUALIFY
      ROW_NUMBER() OVER (
        PARTITION BY p.ssvid, p.timestamp
        ORDER BY TIMESTAMP_DIFF(t.arrival_time, t.departure_time, SECOND), t.trip_id
      ) = 1
  ),

  labelled AS (
    SELECT
      trip_id,
      timestamp,
      hours,
      area_id,
      CASE
        WHEN area_id IS NULL THEN NULL
        WHEN area_id LIKE 'PIHMNM-%-expansion'
             AND DATE(timestamp, 'Pacific/Honolulu') BETWEEN '{reopening_start}' AND '{reopening_end}'
          THEN 'open'
        WHEN area_id = 'PMNM-PM-expansion'
             AND DATE(timestamp, 'Pacific/Honolulu') < '{pmnm_expansion_closed}'
          THEN 'open'
        ELSE 'closed'
      END AS area_status,
      speed_knots IS NOT NULL
        AND hours > 0
        AND hours <= {max_gap_hours}
        AND speed_knots < IF(vessel_class LIKE '%longline%', {cut_longline_knots}, {cut_purse_seine_knots})
        AS is_conservative
    FROM
      fishing
  ),

  by_area AS (
    SELECT
      trip_id,
      area_id,
      area_status,
      COUNT(*) AS fishing_pings,
      SUM(hours) AS fishing_hours,
      COUNTIF(is_conservative) AS fishing_pings_conservative,
      SUM(IF(is_conservative, hours, 0)) AS fishing_hours_conservative,
      MIN(timestamp) AS first_fishing,
      MAX(timestamp) AS last_fishing
    FROM
      labelled
    GROUP BY
      trip_id,
      area_id,
      area_status
  )

SELECT
  b.*,
  tr.duration_hours,
  tr.coverage,
  tr.edge_bridged_hours
FROM
  by_area b
LEFT JOIN
  `{bq_project}.{bq_dataset}.{trips_table}` tr
USING
  (trip_id)
ORDER BY
  trip_id,
  area_id,
  area_status
