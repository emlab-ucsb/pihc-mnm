-- PIHCMNM AIS MESSAGES: cleaned ping-level AIS messages of drifting longliners and purse
-- seiners (any flag) inside the WCPFC Convention Area
--
-- One row per AIS ping, fishing or not (transits, distances, speeds and trips are computed
-- downstream). The AIS data is cleaned and filtered as in the emLab ocean-ghg project, but
-- reading GFW pipe v5 directly for both the messages (pipe_ais_v5_published) and the vessel
-- info (pipe_ais_identity_v5_partners_published.product_vessel_info_summary).
--
-- - Fleet: drifting longliners and purse seiners of any flag, by GFW's product gear type
--   (prod_geartype) for each year.
-- - Area: WCPFC Convention Area, from GFW's region tag on each ping (regions.rfmo). Hawaii
--   longline effort east of 150W (north of 4S) is outside WCPFC and is not included.
-- - Fishing: the raw GFW fishing score (nnet_score) is kept. Fishing is defined downstream as
--   IFNULL(nnet_score > 0.5, FALSE).
-- Decisions and checks: notes/2026-11-24-ais-positions-pull.md.
--
-- Built in yearly chunks with create_bq_partitioned_table_in_chunks() (r/functions.R):
-- PARTITION BY DATE(timestamp), CLUSTER BY ssvid.
--
-- Parameters (filled per chunk by create_bq_partitioned_table_in_chunks):
--   {date_start}, {date_end} -- chunk boundaries, quoted dates (e.g. '2025-01-01')
WITH
  -- Water cells (0.05 degree raster). Used to drop pings that fall on land, likely due to GNSS
  -- interference
  water_raster AS (
    SELECT
      lon_index,
      lat_index
    FROM
      `world-fishing-827.proj_ocean_ghg.inland_cell_raster`
    WHERE
      class != 'inland'
  ),

  -- Vessel characteristics, one row per ssvid.
  -- product_vessel_info_summary has one row per vessel_id and year, and one ssvid can map to
  -- many vessel_ids, so it is collapsed to one row per ssvid (joining on ssvid directly would
  -- duplicate pings). Flag, engine power and max speed never take two different non-null values
  -- within an ssvid, so ANY_VALUE (which ignores NULLs) returns the ssvid's single value.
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
        -- noisy_vessel (GFW column description): TRUE if a vessel is "offsetting OR
        -- overlap_hours_multinames >= 24", from GFW's vi_ssvid_by_year table. Meaning:
        --   offsetting = the MMSI was seen broadcasting offset (false) positions at some point
        --     between 2012 and 2019
        --   overlap_hours_multinames = hours of overlap between two segments of the MMSI where 2+
        --     normalized names were each broadcast 10+ times, i.e. likely 2+ vessels on one MMSI
        -- Such MMSIs give unreliable tracks, so the whole vessel is dropped (all years).
        -- LOGICAL_OR flags the ssvid if ANY of its rows (years / vessel_ids) is noisy (NULLs ignored).
        --
        -- Looser than emLab's ocean-ghg (sql/ais/vessel_info.sql), which keeps only
        -- NOT activity.offsetting AND activity.overlap_hours_multinames = 0, from
        -- world-fishing-827.proj_ocean_ghg.vi_ssvid_v20260401 (whole history per MMSI):
        --   - ocean-ghg drops any overlap (0 h); here 1-23 h of overlap in a year is tolerated
        --   - here overlap counts per year: a vessel with < 24 h in each year but >= 24 h over its
        --     history stays in; in ocean-ghg it would be dropped
        --   - different source and version (GFW v5 identity vs emLab's vi_ssvid snapshot), so a vessel
        --     can be flagged in one and not in the other
        -- We use GFW's published flag, as for the other fleet fields taken from this table
        -- (prod_geartype, flag), and so as not to drop more fleet vessels (effort, port visits) than
        -- GFW's own products do. The difference was not quantified on our fleet (as of 2026-12-14).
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

  -- Vessel class by ssvid and YEAR: prod_geartype, the class GFW's own products use (map, API).
  -- It names a specific gear only when GFW is confident (otherwise 'fishing' / 'fixed_gear') and
  -- it can change by year ('inactive', 'insufficient_data' in years with little activity), so it
  -- is joined by year. When an ssvid-year has two values (rare, ~0.07%), the vessel_id with the
  -- most positions that year wins.
  -- KNOWN ISSUE (found 2026-12-14, not fixed in the built table): two vessel_ids of one ssvid can
  -- have exactly the same positions in a year, with different classes (registry 'carrier' vs model
  -- 'drifting_longlines'), and this ORDER BY then picks one at random. In our trips table that is
  -- 62 ssvid-years (24 vessels, 21 IDN, none US, 6,814 fishing hours) that the registry calls
  -- carriers. sql/pihcmnm_encounters.sql breaks ties by prod_geartype_source (override, registry,
  -- model). Apply the same tie-break here at the next rebuild (see report/open_items.qmd).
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
    -- Fleets of interest: drifting longliners and purse seiners, any flag. A vessel only counts
    -- in the years its class is one of these. Left out: 'set_longlines' (in WCPFC the US ones are
    -- the Alaska groundfish fleet), 'seiners' and 'other_seines' (not necessarily purse seines)
    -- and 'purse_seine_support'.
    HAVING
      vessel_class IN (
        'drifting_longlines',
        'tuna_purse_seines',
        'purse_seines',
        'other_purse_seines'
      )
  ),

  -- AIS messages of these vessels inside WCPFC, without unrealistic speeds or zero hours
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
      -- GFW fishing score. Fishing is not flagged here: downstream queries apply the threshold.
      -- (night_loitering, used for squid jiggers, is not needed: they are not in our classes)
      nnet_score,
      -- Not kept, as no question needs them and each adds 5-7% to the scan: receiver_type,
      -- distance_from_shore_m (zones locate pings), distance_from_port_m (in-port time comes
      -- from GFW port visits and trips)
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
      -- Only messages with at least some hours
      AND hours > 0
      AND DATE(timestamp) BETWEEN {date_start} AND {date_end}
      -- Only pings inside the WCPFC Convention Area (GFW region tag)
      AND 'WCPFC' IN UNNEST(regions.rfmo)
  ),

  -- Keep pings on good segments, and drop messages from segments that overlap with others:
  -- proto_non_overlapping_first_timestamp is when a segment becomes the dominant one for its
  -- MMSI, and messages before it are dropped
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
