-- REPORT: registry-matched identities of the vessels in the report tables (pipeline 02)
--
-- All identity periods in GFW pipe v5 identity_core (vessel identities matched between AIS and public
-- vessel registries, with the time range each was in use on AIS) for the MMSIs listed in {ssvid_list}
-- (the vessels of the monument fishing and transit tables). Matched in R to each row by time: the
-- identity whose first_timestamp - last_timestamp covers the vessel's activity.
-- Parameters: {ssvid_list}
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
  `global-fishing-watch.pipe_ais_identity_v5_partners_published.identity_core`
WHERE
  ssvid IN UNNEST({ssvid_list})
ORDER BY
  ssvid,
  first_timestamp
