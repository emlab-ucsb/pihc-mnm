-- PIHCMNM AIS MESSAGES: cleaned ping-level AIS messages of drifting longliners and purse
-- seiners (any flag) inside the WCPFC Convention Area (DRAFT)
--
-- One row per AIS ping. Source: GFW pipe v5 (pipe_ais_v5_published.messages and
-- segs_activity), as in the latest ocean-ghg (origin/main, Nov 2026).
-- First draft, following the references as they are:
--   - Ping filters: ocean-ghg sql/ais/ping_level_emissions.sql, pipe v5 version (speed noise
--     filter, hours > 0, good segments, overlapping segments dropped with
--     proto_non_overlapping_first_timestamp, pings in water).
--     Unlike high_seas_effort_2025.sql, ALL pings are kept (not only fishing ones). The raw
--     nnet_score is stored and fishing (nnet_score > 0.5) is defined downstream, not here.
--   - Vessel identity: GFW pipe v5 product_vessel_info_summary (not the ocean-ghg
--     vessel_info table). Flag, engine power and max speed collapsed to one row per ssvid as
--     in high_seas_effort_2025.sql. Vessel class = prod_geartype by ssvid and year (the GFW
--     product class, as in the gfwr preliminary analysis), not rf_atomic_class.
-- Fleet: drifting longliners and purse seiners of any flag (prod_geartype by year).
-- Area: WCPFC Convention Area, from GFW's region tag on each ping (regions.rfmo). Note:
-- Hawaii longline effort east of 150W (north of 4S) is outside WCPFC and is not pulled.
--
-- Built in date chunks with create_bq_partitioned_table_in_chunks() (ocean-ghg r/functions.R):
-- PARTITION BY DATE(timestamp), CLUSTER BY ssvid.
--
-- Parameters (resolved per chunk by create_bq_partitioned_table_in_chunks):
--   {date_start}, {date_end} -- chunk boundaries, quoted dates (e.g. '2025-01-01')
WITH
  -- Get raster of water cells. Pull all cells that are not inland
  water_raster AS (
    SELECT
      lon_index,
      lat_index
    FROM
      `world-fishing-827.proj_ocean_ghg.inland_cell_raster`
    WHERE
      class != 'inland'
  ),

  -- Get pipe v5 vessel characteristics, one row per ssvid.
  -- product_vessel_info_summary has one row per vessel_id and year, and one ssvid can map to
  -- many vessel_ids, so it is collapsed to one row per ssvid BEFORE filtering (joining on
  -- ssvid directly would duplicate pings). ANY_VALUE ignores NULLs and returns the ssvid's
  -- single non-null value (checked in high_seas_effort_2025.sql, 2026-09-30: flag, rf class,
  -- engine power and max speed never take two different non-null values within an ssvid).
  -- The vessel class is NOT taken from here: see vessel_class_by_year.
  vessel_data AS (
    SELECT
      -- noisy_vessel is only needed for the WHERE filter below
      * EXCEPT(noisy_vessel)
    FROM (
      SELECT
        ssvid,
        ANY_VALUE(gfw_best_flag) AS flag,
        ANY_VALUE(rf_best_engine_power_kw) AS main_engine_power_kw,
        ANY_VALUE(rf_max_speed_kn) AS design_speed_knots,
        -- noisy_vessel = offsetting OR overlap_hours_multinames >= 24. LOGICAL_OR flags the
        -- ssvid if ANY of its rows is noisy (NULLs ignored)
        LOGICAL_OR(noisy_vessel) AS noisy_vessel
      FROM
        `global-fishing-watch.pipe_ais_identity_v5_partners_published.product_vessel_info_summary`
      GROUP BY
        ssvid
    )
    WHERE
      main_engine_power_kw > 0
      AND design_speed_knots > 0
      -- Drop unreliable identities (offsetting / several vessels on one MMSI)
      AND NOT IFNULL(noisy_vessel, FALSE)
  ),

  -- Vessel class by ssvid and YEAR: prod_geartype, the class GFW's own products use (map,
  -- API, 4Wings; as in the gfwr preliminary analysis). Unlike rf_atomic_class it is only
  -- specific when GFW is confident (else 'fishing' / 'fixed_gear') and it changes by year
  -- ('inactive', 'insufficient_data' in years with too little activity), so it is joined by
  -- year, not collapsed per ssvid.
  -- CHECKED (2026-11-24): 10,027 of 14,968,282 ssvid-years have two different values (mostly
  -- carrier vs another class). For those, take the value of the vessel_id with the most
  -- positions that year, so the choice is deterministic.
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
    -- Fleets of interest (SOW Q1-Q4): drifting longliners and purse seiners, any flag (Q2
    -- includes foreign vessels arriving in Pago Pago). A vessel only counts in the years
    -- prod_geartype gives one of these classes: years labelled 'fishing', 'fixed_gear', 'gear',
    -- 'inactive' or 'insufficient_data' are dropped. Left out: 'set_longlines' (US set
    -- longliners are the Alaska groundfish fleet, dropped in the preliminary analysis too),
    -- 'seiners' and 'other_seines' (not necessarily purse seines) and 'purse_seine_support'.
    HAVING
      vessel_class IN (
        'drifting_longlines',
        'tuna_purse_seines',
        'purse_seines',
        'other_purse_seines'
      )
  ),

  -- Get AIS messages for these vessels inside WCPFC, and apply the initial filter of
  -- erroneously high speeds and zero hours
  ais_data AS (
    SELECT
      m.ssvid,
      seg_id,
      timestamp,
      hours,
      lat,
      lon,
      meters_to_prev / 1852 AS distance_nm,
      -- If it's been less than an hour since the previous AIS ping, use the instantaneously
      -- transmitted AIS speed. For longer gaps, the implied speed is more reliable
      IF(hours <= 1, speed_knots, implied_speed_knots) AS speed_knots,
      -- GFW fishing score. Fishing is NOT flagged here: downstream queries apply the threshold
      -- (IFNULL(nnet_score > 0.5, FALSE), see notes/2026-11-24-ais-positions-pull.md).
      -- ocean-ghg uses night_loitering for squid jiggers, but they are not in our classes
      nnet_score,
      -- Not kept (each costs 5-7% of the scan and no question needs it): receiver_type,
      -- distance_from_shore_m (zones locate pings), distance_from_port_m (in-port time comes
      -- from GFW port visits / trips)
      flag,
      vessel_class,
      main_engine_power_kw
    FROM
      `global-fishing-watch.pipe_ais_v5_published.messages` m
    JOIN
      vessel_data
    USING(ssvid)
    JOIN
      vessel_class_by_year y
    ON
      m.ssvid = y.ssvid
      AND EXTRACT(YEAR FROM m.timestamp) = y.year
    -- Noise filter to remove pings with unrealistic speeds, which can result from GNSS
    -- interference. Filter on the SELECTED speed (AIS speed for <=1h gaps, implied otherwise)
    WHERE
      IF(hours <= 1, speed_knots, implied_speed_knots) < 2 * design_speed_knots
      -- Only care about messages with at least some hours
      AND hours > 0
      AND DATE(timestamp) BETWEEN {date_start} AND {date_end}
      -- Only pings inside the WCPFC Convention Area (GFW region tag). Reading regions.rfmo
      -- adds ~15% to the scan (2025: 5.4 -> 6.2 TB, dry run 2026-11-24)
      AND 'WCPFC' IN UNNEST(regions.rfmo)
  ),

  -- Keep pings on good segments, dropping messages from segments that overlap with others.
  -- As in ocean-ghg (pipe v5, commit 11704e1): replaces the manually updated OLAS table
  -- (gfw_research.overlap_segs_daily_*), which dropped whole overlapping segment-days.
  -- proto_non_overlapping_first_timestamp is when a segment becomes the "dominant" one for its
  -- MMSI; messages before it are dropped (confirmed by GFW, Oct 2026; keeps ~0.1-0.7% more
  -- activity than OLAS)
  ais_data_good_segments AS (
    SELECT
      a.*
    FROM
      ais_data a
    JOIN
      `global-fishing-watch.pipe_ais_v5_published.segs_activity` s
    ON
      a.seg_id = s.seg_id
    WHERE
      s.good_seg
      AND a.timestamp >= s.proto_non_overlapping_first_timestamp
  )

-- Only keep pings in water, to avoid pings that are likely on land due to GNSS interference
SELECT
  a.*
FROM
  ais_data_good_segments a
JOIN
  water_raster w
ON
  FLOOR(a.lon * 20) = w.lon_index
  AND FLOOR(a.lat * 20) = w.lat_index
