-- One row per GFW v5 AIS segment of the US fleet and the non-US purse seiners since 2016, with the fields our cleaning
-- uses (good_seg, proto_non_overlapping_first_timestamp) and the reception type. Read only.
WITH fleet AS (
  SELECT DISTINCT ssvid
  FROM `emlab-gcp.pihc_mnm.trips`
  WHERE flag = 'USA' OR vessel_class != 'drifting_longlines'
)
SELECT
  s.ssvid,
  s.first_timestamp,
  s.last_timestamp,
  s.hours,
  s.positions,
  s.satellite_positions,
  s.terrestrial_positions,
  s.good_seg,
  s.good_seg2,
  s.overlapping_and_short,
  s.is_offsetting,
  s.proto_non_overlapping_first_timestamp AS pnoft
FROM `global-fishing-watch.pipe_ais_v5_published.segs_activity` s
JOIN fleet USING (ssvid)
WHERE s.last_timestamp >= '2016-01-01'
