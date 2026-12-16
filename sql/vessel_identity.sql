-- VESSEL IDENTITY (download vessel_identity.csv): registry-matched identities of the vessels in the report tables
-- (layer 3; replaces the two runs of sql/report_vessel_identity.sql and their R-built MMSI lists)
--
-- Same columns as sql/report_vessel_identity.sql: all identity periods in GFW pipe v5 identity_core for a list of MMSIs,
-- now built here instead of in R:
--   - the vessels of monument_fishing (fishing inside the monuments)
--   - the vessels of the transits table (US positions with nnet_score = 0 and hours <= {gap_hours} inside a monument area
--     or buffer ring, inside a trip with both ports named: as sql/transits_by_area_us.sql)
--   - every carrier of a published encounter with the fleet (partner_class 'carrier'): a superset of the carriers of the
--     carrier trips; identities are matched to vessels by MMSI, so the extra MMSIs change nothing
-- R reads the rows of its own vessels (read_vessel_identity_for()).
-- {identity_table}: vessel_identity_frozen, the identity_core rows downloaded on 2026-11-25 and 12-14 (loaded with bq
-- load: GFW updated identities since); GFW's identity_core view for a refresh.
--
-- Parameters: {bq_project}, {bq_dataset}, {positions_table}, {monument_fishing_table},
-- {encounters_table}, {gap_hours}, {identity_table}
WITH
  vessels AS (
    SELECT ssvid FROM `{bq_project}.{bq_dataset}.{monument_fishing_table}`
    UNION DISTINCT
    SELECT ssvid FROM `{bq_project}.{bq_dataset}.{positions_table}`
    WHERE flag = 'USA' AND nnet_score = 0 AND hours <= {gap_hours} AND trip_key_named IS NOT NULL
      AND (monument_area_id IS NOT NULL OR buffer_area_id IS NOT NULL)
    UNION DISTINCT
    SELECT partner_ssvid FROM `{bq_project}.{bq_dataset}.{encounters_table}`
    WHERE is_published AND partner_class = 'carrier'
  )

SELECT
  ssvid,
  vessel_record_id,
  shipname,
  n_shipname,
  n_callsign,
  imo,
  flag,
  first_timestamp,
  last_timestamp,
  geartype,
  length_m,
  tonnage_gt,
  is_fishing,
  is_carrier,
  source_code,
  multi_identity,
  timestamp_overlap
FROM
  `{identity_table}`
WHERE
  ssvid IN (SELECT ssvid FROM vessels)
ORDER BY
  ssvid,
  first_timestamp
