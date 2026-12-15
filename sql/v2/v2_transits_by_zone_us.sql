-- V2 TRANSITS BY ZONE, US (download transits_by_zone_us.csv): US non-fishing presence by vessel, vessel class and zone
-- (layer 3; replaces sql/report_transits_by_zone_us.sql)
--
-- Same rows and columns as sql/report_transits_by_zone_us.sql: US-flagged positions with nnet_score = 0 and
-- hours <= {gap_hours} inside a trip with both ports in the named_anchorages view (v2_positions.trip_key_named), in each
-- zone of the eez, as_sector and region layers (v2_positions; one zone per layer) and in 'WCPFC' (every position). The
-- vessel class from v2_fleet_years.
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {fleet_years_table}, {gap_hours}, {transit_speed_knots}
WITH
  in_trip AS (
    SELECT
      p.ssvid,
      f.vessel_class,
      p.hours,
      p.distance_nm,
      p.speed_knots,
      p.eez_area_id,
      p.as_sector_area_id,
      p.region_area_id
    FROM
      `{bq_project}.{bq_dataset}.{positions_table}` p
    JOIN
      `{bq_project}.{bq_dataset}.{fleet_years_table}` f
    ON
      p.ssvid = f.ssvid
      AND EXTRACT(YEAR FROM p.timestamp) = f.year
    WHERE
      p.flag = 'USA'
      AND p.nnet_score = 0
      AND p.hours <= {gap_hours}
      AND p.trip_key_named IS NOT NULL
  ),

  zoned AS (
    SELECT
      p.* EXCEPT (eez_area_id, as_sector_area_id, region_area_id),
      a AS area_id
    FROM
      in_trip p,
      UNNEST([p.eez_area_id, p.as_sector_area_id, p.region_area_id, 'WCPFC']) a
    WHERE
      a IS NOT NULL
  )

SELECT
  ssvid,
  vessel_class,
  area_id,
  COUNT(*) AS pings,
  SUM(hours) AS hours,
  SUM(distance_nm) AS distance_nm,
  SUM(IF(speed_knots > {transit_speed_knots}, hours, 0)) AS hours_moving,
  SUM(IF(speed_knots > {transit_speed_knots}, distance_nm, 0)) AS distance_nm_moving
FROM
  zoned
GROUP BY
  ssvid,
  vessel_class,
  area_id
ORDER BY
  area_id,
  ssvid
