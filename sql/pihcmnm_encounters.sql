-- PIHCMNM ENCOUNTERS: vessel encounters (potential transshipment, bunkering) of our fleet in WCPFC
--
-- DRAFT (2026-11-24), not run yet. Decisions and context: notes/2026-11-24-encounters-and-carriers.md.
--
-- One row per encounter and FLEET vessel ("fleet perspective", as in GFW's own event tables):
--   - fleet vessel = a vessel in our fleet that year, the same definition as the AIS positions table
--     (sql/pihcmnm_ais_messages.sql): drifting longliners and purse seiners of any flag, by GFW's
--     product gear type for the year (prod_geartype), with engine power and design speed, and not
--     an unreliable identity (noisy_vessel);
--   - partner = the other vessel, of any class and flag (carrier, bunker, support, fishing, ...).
-- An encounter between two fleet vessels appears twice, once from each side (partner_in_fleet =
-- TRUE). Count encounters as COUNT(DISTINCT encounter_id); the partner list is the partner side.
--
-- Encounters: GFW pipe v5 published encounter events. The raw table (pipe_ais_v5_published.encounters)
-- gives times, mean position, distance, speed and both vessel_ids. It is joined to the published
-- product events (product_events_encounter, event_id = encounter_id + '.1') only to:
--   - keep the encounters GFW publishes (at least 2 h together, median speed under 2 knots, more than
--     10 km from a port; the raw table also has shorter ones), and
--   - keep those inside the WCPFC Convention Area, from GFW's region tag at the mean position
--     (regions_mean_position.rfmo), as for the AIS positions.
-- Reading only event_id and the region tag from the product table, and not its JSON columns
-- (vessel names, types, authorization status, next port), keeps the scan to about 1/5.
-- vessel_id -> ssvid (MMSI) from pipe_ais_v5_published.vessel_info. Partner class and flag from
-- product_vessel_info_summary by ssvid and year (prod_geartype, gfw_best_flag), as for the fleet.
-- Vessel names: matched later to registry identities (identity_core) by MMSI and time, as in the
-- report tables. Trips and ports (both vessels): joined later from GFW voyages by vessel and time.
--
-- Areas: one column per layer of the zones table (monument, buffer, eez, as_sector, region) with the
-- area the encounter's mean position falls in (ST_COVERS). Areas never overlap within a layer, so
-- each encounter has at most one area per layer (a position exactly on a shared border goes to the
-- smaller area_id). region_area_id = 'REGION-OTHER' when not in REGION-US or REGION-HS (all
-- encounters are inside WCPFC). NULL = not in any area of that layer.
--
-- Time: start_time, end_time in UTC. in_reopening_dates = the start date in Honolulu time is within
-- the reopening dates ({reopening_start_md} to {reopening_end_md}, month-day) of ANY year, as in the
-- effort table.
--
-- Caveat: an encounter does not confirm a transshipment.
--
-- One query, saved as a table by run_gfw_query_and_save_table() (r/functions.R).
-- Parameters: {date_start}, {date_end} (analysis period, quoted dates), {bq_project}, {bq_dataset},
-- {zones_table}, {reopening_start_md}, {reopening_end_md}
WITH
  -- Vessel characteristics, one row per ssvid (same logic as the AIS positions table: flag, engine
  -- power and max speed take a single non-null value per ssvid, so ANY_VALUE returns it)
  vessel_all AS (
    SELECT
      ssvid,
      ANY_VALUE(gfw_best_flag) AS flag,
      ANY_VALUE(rf_best_engine_power_kw) AS main_engine_power_kw,
      ANY_VALUE(rf_max_speed_kn) AS design_speed_knots,
      LOGICAL_OR(noisy_vessel) AS noisy_vessel
    FROM
      `global-fishing-watch.pipe_ais_identity_v5_partners_published.product_vessel_info_summary`
    GROUP BY
      ssvid
  ),

  -- Vessel class by ssvid and year, for ALL classes (the fleet filter is applied below). When an
  -- ssvid-year has two values, the vessel_id with the most positions that year wins
  vessel_class_by_year AS (
    SELECT
      ssvid,
      year,
      ARRAY_AGG(prod_geartype IGNORE NULLS ORDER BY positions DESC LIMIT 1)[SAFE_OFFSET(0)]
        AS vessel_class
    FROM
      `global-fishing-watch.pipe_ais_identity_v5_partners_published.product_vessel_info_summary`
    GROUP BY
      ssvid,
      year
  ),

  -- Fleet: ssvid-years in our fleet (identical to the AIS positions table)
  fleet AS (
    SELECT
      c.ssvid,
      c.year
    FROM
      vessel_class_by_year c
    JOIN
      vessel_all v
    USING (ssvid)
    WHERE
      c.vessel_class IN (
        'drifting_longlines',
        'tuna_purse_seines',
        'purse_seines',
        'other_purse_seines'
      )
      AND v.main_engine_power_kw > 0
      AND v.design_speed_knots > 0
      AND NOT IFNULL(v.noisy_vessel, FALSE)
  ),

  -- Published encounters inside WCPFC (one product row per encounter: the '.1' side)
  published_wcpfc AS (
    SELECT
      LEFT(event_id, LENGTH(event_id) - 2) AS encounter_id
    FROM
      `global-fishing-watch.pipe_ais_v5_published.product_events_encounter`
    WHERE
      DATE(event_start) BETWEEN {date_start} AND {date_end}
      AND ENDS_WITH(event_id, '.1')
      AND 'WCPFC' IN UNNEST(regions_mean_position.rfmo)
  ),

  encounters AS (
    SELECT
      e.encounter_id,
      e.start_time,
      e.end_time,
      TIMESTAMP_DIFF(e.end_time, e.start_time, SECOND) / 3600 AS duration_hours,
      e.mean_latitude AS lat,
      e.mean_longitude AS lon,
      e.median_distance_km,
      e.median_speed_knots,
      e.vessel_1_id,
      e.vessel_2_id,
      EXTRACT(YEAR FROM e.start_time) AS year
    FROM
      `global-fishing-watch.pipe_ais_v5_published.encounters` e
    JOIN
      published_wcpfc p
    USING (encounter_id)
    WHERE
      DATE(e.start_time) BETWEEN {date_start} AND {date_end}
  ),

  -- vessel_id -> ssvid
  vessel_ids AS (
    SELECT
      vessel_id,
      ssvid
    FROM
      `global-fishing-watch.pipe_ais_v5_published.vessel_info`
  ),

  -- Both vessels with ssvid, flag, class that year, and whether each is in our fleet that year
  encounters_vessels AS (
    SELECT
      e.*,
      i1.ssvid AS ssvid_1,
      v1.flag AS flag_1,
      c1.vessel_class AS class_1,
      f1.ssvid IS NOT NULL AS in_fleet_1,
      i2.ssvid AS ssvid_2,
      v2.flag AS flag_2,
      c2.vessel_class AS class_2,
      f2.ssvid IS NOT NULL AS in_fleet_2
    FROM
      encounters e
    LEFT JOIN vessel_ids i1 ON e.vessel_1_id = i1.vessel_id
    LEFT JOIN vessel_ids i2 ON e.vessel_2_id = i2.vessel_id
    LEFT JOIN vessel_all v1 ON i1.ssvid = v1.ssvid
    LEFT JOIN vessel_all v2 ON i2.ssvid = v2.ssvid
    LEFT JOIN vessel_class_by_year c1 ON i1.ssvid = c1.ssvid AND e.year = c1.year
    LEFT JOIN vessel_class_by_year c2 ON i2.ssvid = c2.ssvid AND e.year = c2.year
    LEFT JOIN fleet f1 ON i1.ssvid = f1.ssvid AND e.year = f1.year
    LEFT JOIN fleet f2 ON i2.ssvid = f2.ssvid AND e.year = f2.year
    WHERE
      f1.ssvid IS NOT NULL
      OR f2.ssvid IS NOT NULL
  ),

  -- Analysis areas of each encounter's mean position, one per layer
  zones AS (
    SELECT
      area_id,
      layer,
      geometry
    FROM
      `{bq_project}.{bq_dataset}.{zones_table}`
  ),

  encounter_areas AS (
    SELECT
      encounter_id,
      MAX(IF(layer = 'monument', area_id, NULL)) AS monument_area_id,
      MAX(IF(layer = 'buffer', area_id, NULL)) AS buffer_area_id,
      MAX(IF(layer = 'eez', area_id, NULL)) AS eez_area_id,
      MAX(IF(layer = 'as_sector', area_id, NULL)) AS as_sector_area_id,
      MAX(IF(layer = 'region', area_id, NULL)) AS region_area_id
    FROM (
      SELECT
        e.encounter_id,
        z.layer,
        z.area_id
      FROM
        encounters_vessels e
      JOIN
        zones z
      ON
        ST_COVERS(z.geometry, ST_GEOGPOINT(e.lon, e.lat))
      QUALIFY
        ROW_NUMBER() OVER (PARTITION BY e.encounter_id, z.layer ORDER BY z.area_id) = 1
    )
    GROUP BY
      encounter_id
  ),

  -- Fleet perspective: one row per encounter and fleet vessel
  fleet_rows AS (
    SELECT
      encounter_id, start_time, end_time, duration_hours, lat, lon, median_distance_km,
      median_speed_knots, year,
      vessel_1_id AS fleet_vessel_id, ssvid_1 AS fleet_ssvid, flag_1 AS fleet_flag,
      class_1 AS fleet_class,
      vessel_2_id AS partner_vessel_id, ssvid_2 AS partner_ssvid, flag_2 AS partner_flag,
      class_2 AS partner_class, in_fleet_2 AS partner_in_fleet
    FROM
      encounters_vessels
    WHERE
      in_fleet_1
    UNION ALL
    SELECT
      encounter_id, start_time, end_time, duration_hours, lat, lon, median_distance_km,
      median_speed_knots, year,
      vessel_2_id, ssvid_2, flag_2, class_2,
      vessel_1_id, ssvid_1, flag_1, class_1, in_fleet_1
    FROM
      encounters_vessels
    WHERE
      in_fleet_2
  )

SELECT
  r.encounter_id,
  r.start_time,
  r.end_time,
  r.duration_hours,
  r.lat,
  r.lon,
  r.median_distance_km,
  r.median_speed_knots,
  FORMAT_DATE('%m-%d', DATE(r.start_time, 'Pacific/Honolulu'))
    BETWEEN '{reopening_start_md}' AND '{reopening_end_md}' AS in_reopening_dates,
  r.fleet_vessel_id,
  r.fleet_ssvid,
  r.fleet_flag,
  r.fleet_class,
  r.partner_vessel_id,
  r.partner_ssvid,
  r.partner_flag,
  r.partner_class,
  r.partner_in_fleet,
  -- Partner group: carrier (potential transshipment), bunker (refuelling), purse seine support,
  -- fleet (another drifting longliner or purse seiner of our fleet), other (other fishing gears,
  -- non-fishing classes, or no class)
  CASE
    WHEN r.partner_in_fleet THEN 'fleet'
    WHEN r.partner_class = 'carrier' THEN 'carrier'
    WHEN r.partner_class = 'bunker' THEN 'bunker'
    WHEN r.partner_class = 'purse_seine_support' THEN 'purse_seine_support'
    ELSE 'other'
  END AS partner_group,
  a.monument_area_id,
  a.buffer_area_id,
  a.eez_area_id,
  a.as_sector_area_id,
  IFNULL(a.region_area_id, 'REGION-OTHER') AS region_area_id
FROM
  fleet_rows r
LEFT JOIN
  encounter_areas a
USING (encounter_id)
