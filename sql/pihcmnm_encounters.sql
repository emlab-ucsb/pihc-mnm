-- PIHCMNM ENCOUNTERS: vessel encounters (potential transshipment, bunkering) of our fleet in and around WCPFC
--
-- Decisions and context: notes/2026-11-24-encounters-and-carriers.md (first draft) and the 2026-12-14 update
-- (raw GFW encounters with a published flag, any partner class, no authorization columns).
--
-- One row per encounter and FLEET vessel ("fleet perspective", as in GFW's own event tables):
--   - fleet vessel = a vessel in our fleet that year, the same definition as the AIS positions table
--     (sql/pihcmnm_ais_messages.sql): drifting longliners and purse seiners of any flag, by GFW's
--     product gear type for the year (prod_geartype), with engine power and design speed, and not
--     an unreliable identity (noisy_vessel);
--   - partner = the other vessel, of ANY class and flag (carrier, bunker, support, fishing, none, ...).
--     The partner class is classified downstream (R).
-- An encounter between two fleet vessels appears twice, once from each side (partner_in_fleet =
-- TRUE). Count encounters as COUNT(DISTINCT encounter_id).
--
-- Encounters: the RAW GFW pipe v5 encounters (pipe_ais_v5_published.encounters, pipe-encounters v5): the two
-- vessels within 0.5 km of each other, the same pair merged when less than 4 h apart, and none within 10 km of
-- a port. No duration or speed filter. This is the table emLab's ocean-ghg-ct-ers pipeline reads.
-- is_published = the encounter passes GFW's filter for its published encounter events (product_events_encounter,
-- pipe-events encounter-events.sql.j2): together for more than 2 h, median speed under 2 knots, and not at
-- exactly (0, 0). Compare raw vs published downstream (sql/checks_encounters_raw_vs_published.sql checks one
-- month against the product table). No authorization or "potential risk" columns (left out on purpose).
--
-- Area: the mean position is within the bounding box of the WCPFC Convention Area (data/boundaries/wcpfc.gpkg:
-- 98.8E to 130W, 60S to 55N, rounded outwards). The exact WCPFC test is done downstream (R, sf), because the
-- raw table has no region tags.
-- vessel_id -> ssvid (MMSI) from pipe_ais_v5_published.vessel_info. Class and flag of both vessels from
-- product_vessel_info_summary by ssvid and year (prod_geartype, gfw_best_flag), as for the fleet.
-- Trips and ports of both vessels: sql/pihcmnm_encounter_vessel_trips.sql (matched by vessel and time in R).
--
-- Analysis areas: one column per layer of the zones table (monument, buffer, eez, as_sector, region) with the
-- area the encounter's mean position falls in (ST_COVERS). Areas never overlap within a layer, so each
-- encounter has at most one area per layer (a position exactly on a shared border goes to the smaller
-- area_id). region_area_id is REGION-US, REGION-HS or NULL (other EEZs, or outside WCPFC: decided in R).
-- NULL = not in any area of that layer.
--
-- Time: start_time, end_time in UTC. in_reopening_dates = the start date in Honolulu time is within the
-- reopening dates ({reopening_start_md} to {reopening_end_md}, month-day) of ANY year, as in the effort table.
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
  -- ssvid-year has two values, the vessel_id with the most positions that year wins.
  -- Ties: two vessel_ids of one ssvid can have exactly the same positions in a year (one identity
  -- matched to a registry, one not), with different classes, e.g. 'carrier' (registry_is_carrier)
  -- vs 'other_non_fishing' (machine_learning_prediction). About 8,000 ssvid-years in 2015-2026.
  -- Ordering by positions alone then picks one at random, and two queries can disagree. Ties are
  -- broken by the source of the class: GFW's manual override first, then registry-based sources,
  -- then the model, then 'not_applicable', and finally vessel_id, so the pick is deterministic
  -- (checked 2026-12-14).
  vessel_class_by_year AS (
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
        LIMIT 1)[SAFE_OFFSET(0)]
        AS vessel_class
    FROM
      `global-fishing-watch.pipe_ais_identity_v5_partners_published.product_vessel_info_summary`
    GROUP BY
      ssvid,
      year
  ),

  -- Fleet: ssvid-years in our fleet (same rules as the AIS positions table). Difference: that table
  -- was built before the tie-break above, so 62 tied ssvid-years (24 vessels, 21 IDN, none US,
  -- 6,814 fishing hours) are drifting longliners there and carriers here (registry_is_carrier).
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

  -- Raw encounters in the period, inside the WCPFC bounding box
  encounters AS (
    SELECT
      encounter_id,
      start_time,
      end_time,
      TIMESTAMP_DIFF(end_time, start_time, SECOND) / 3600 AS duration_hours,
      mean_latitude AS lat,
      mean_longitude AS lon,
      median_distance_km,
      median_speed_knots,
      TIMESTAMP_DIFF(end_time, start_time, SECOND) > 3600 * 2
        AND median_speed_knots < 2
        AND NOT (mean_latitude = 0 AND mean_longitude = 0) AS is_published,
      vessel_1_id,
      vessel_1_point_count,
      vessel_2_id,
      vessel_2_point_count,
      EXTRACT(YEAR FROM start_time) AS year
    FROM
      `global-fishing-watch.pipe_ais_v5_published.encounters`
    WHERE
      DATE(start_time) BETWEEN {date_start} AND {date_end}
      AND mean_latitude BETWEEN -60 AND 55
      AND (mean_longitude >= 98 OR mean_longitude <= -130)
  ),

  -- vessel_id -> ssvid (one row per vessel_id)
  vessel_ids AS (
    SELECT
      vessel_id,
      ANY_VALUE(ssvid) AS ssvid
    FROM
      `global-fishing-watch.pipe_ais_v5_published.vessel_info`
    GROUP BY
      vessel_id
  ),

  -- Both vessels with ssvid, flag, class that year, and whether each is in our fleet that year.
  -- Only encounters with at least one fleet vessel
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
      median_speed_knots, is_published, year,
      vessel_1_id AS fleet_vessel_id, ssvid_1 AS fleet_ssvid, flag_1 AS fleet_flag,
      class_1 AS fleet_class, vessel_1_point_count AS fleet_point_count,
      vessel_2_id AS partner_vessel_id, ssvid_2 AS partner_ssvid, flag_2 AS partner_flag,
      class_2 AS partner_class, vessel_2_point_count AS partner_point_count,
      in_fleet_2 AS partner_in_fleet
    FROM
      encounters_vessels
    WHERE
      in_fleet_1
    UNION ALL
    SELECT
      encounter_id, start_time, end_time, duration_hours, lat, lon, median_distance_km,
      median_speed_knots, is_published, year,
      vessel_2_id, ssvid_2, flag_2, class_2, vessel_2_point_count,
      vessel_1_id, ssvid_1, flag_1, class_1, vessel_1_point_count, in_fleet_1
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
  r.is_published,
  FORMAT_DATE('%m-%d', DATE(r.start_time, 'Pacific/Honolulu'))
    BETWEEN '{reopening_start_md}' AND '{reopening_end_md}' AS in_reopening_dates,
  r.fleet_vessel_id,
  r.fleet_ssvid,
  r.fleet_flag,
  r.fleet_class,
  r.fleet_point_count,
  r.partner_vessel_id,
  r.partner_ssvid,
  r.partner_flag,
  r.partner_class,
  r.partner_point_count,
  r.partner_in_fleet,
  a.monument_area_id,
  a.buffer_area_id,
  a.eez_area_id,
  a.as_sector_area_id,
  a.region_area_id
FROM
  fleet_rows r
LEFT JOIN
  encounter_areas a
USING (encounter_id)
