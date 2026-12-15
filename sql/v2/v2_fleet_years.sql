-- V2 FLEET YEARS: the vessels of the AIS positions table and the years they are in it (layer 1)
--
-- One row per ssvid x year with at least one position, with the vessel's flag, class and engine power that year
-- (single-valued per ssvid and year in {ais_messages_table}; as fleet_years in pihcmnm_trips) and its positions.
-- The vessel list of v2_trips_base and the vessel columns of the trips, without reading the positions table again.
--
-- Parameters: {bq_project}, {src_dataset}, {ais_messages_table}
SELECT
  ssvid,
  EXTRACT(YEAR FROM timestamp) AS year,
  ANY_VALUE(flag) AS flag,
  ANY_VALUE(vessel_class) AS vessel_class,
  ANY_VALUE(main_engine_power_kw) AS main_engine_power_kw,
  COUNT(*) AS pings
FROM
  `{bq_project}.{src_dataset}.{ais_messages_table}`
GROUP BY
  ssvid,
  year
