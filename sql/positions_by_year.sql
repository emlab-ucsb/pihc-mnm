-- POSITIONS BY YEAR (download positions_by_year.csv): AIS positions analysed per year, fleet (US / non-US) and gear
--
-- From fleet_years (one row per vessel and year, with its number of positions), so the positions table is not scanned.
-- Vessels with no known flag are in 'Non-US'. Gear: every purse seine class together.
--
-- Parameters: {bq_project}, {bq_dataset}, {fleet_years_table}
SELECT
  year,
  IF(flag = 'USA', 'US', 'Non-US') AS fleet,
  IF(vessel_class = 'drifting_longlines', 'longline', 'purse_seine') AS gear,
  SUM(pings) AS positions
FROM
  `{bq_project}.{bq_dataset}.{fleet_years_table}`
GROUP BY
  year,
  fleet,
  gear
ORDER BY
  year,
  fleet,
  gear
