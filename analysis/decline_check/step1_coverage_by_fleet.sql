-- AIS coverage of trips by year, gear and US / non-US (our trips table, read only). Trips longer than 5 days with at
-- least one position in the Convention Area; "in_area" = both ports inside the area's longitudes (130E to 150W), to
-- limit trips that are low-coverage only because the vessel fished in another ocean.
SELECT
  IF(flag = 'USA', 'US', 'Non-US') AS fleet,
  IF(vessel_class = 'drifting_longlines', 'longline', 'purse_seine') AS gear,
  EXTRACT(YEAR FROM arrival_time) AS year,
  (departure_lon >= 130 OR departure_lon <= -150) AND (arrival_lon >= 130 OR arrival_lon <= -150) AS in_area,
  COUNT(*) AS trips,
  COUNT(DISTINCT ssvid) AS vessels,
  SUM(duration_hours) AS trip_hours,
  SUM(IFNULL(fishing_hours, 0)) AS fishing_hours,
  SUM(IFNULL(coverage, 0) * duration_hours) AS covered_hours,
  SUM(IFNULL(bridged_hours, 0) - IFNULL(edge_bridged_hours, 0)) AS inner_gap_hours,
  APPROX_QUANTILES(IFNULL(coverage, 0), 100)[OFFSET(50)] AS median_coverage,
  AVG(IF(IFNULL(fishing_hours, 0) = 0, 1, 0)) AS share_no_fishing
FROM `emlab-gcp.pihc_mnm.trips`
WHERE duration_hours > 120 AND pings > 0
GROUP BY 1, 2, 3, 4
ORDER BY 1, 2, 4, 3
