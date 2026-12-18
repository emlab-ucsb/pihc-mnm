-- Gear type source and registry match for the whole fleet (US and non-US) and the carriers met (pipe v5).
-- Per vessel: A = any year of prod_geartype from a registry / override (prod_geartype_source); B = identity_core lists
-- a registry gear type, and it equals our class (exact) or is the same family. Carriers: partners of published
-- encounters with partner_class 'carrier'.
WITH
  fleet AS (
    SELECT ssvid, IF(flag = 'USA', 'US', 'Non-US') AS fleet, LOWER(vessel_class) AS cls
    FROM `emlab-gcp.pihc_mnm.fleet_years`
    WHERE LOWER(vessel_class) IN ('drifting_longlines', 'tuna_purse_seines', 'purse_seines', 'other_purse_seines')
    GROUP BY ssvid, fleet, cls
    UNION DISTINCT
    SELECT DISTINCT partner_ssvid, 'Carrier', 'carrier'
    FROM `emlab-gcp.pihc_mnm.pihcmnm_encounters`
    WHERE is_published AND partner_class = 'carrier'
  ),
  src AS (
    SELECT ssvid, LOGICAL_OR(prod_geartype_source NOT IN ('machine_learning_prediction', 'not_applicable')) AS a_registry
    FROM `global-fishing-watch.pipe_ais_identity_v5_partners_published.product_vessel_info_summary`
    WHERE ssvid IN (SELECT ssvid FROM fleet) AND year BETWEEN 2015 AND 2026
    GROUP BY ssvid
  ),
  reg AS (
    SELECT ssvid, LOWER(g) AS g
    FROM `global-fishing-watch.pipe_ais_identity_v5_partners_published.identity_core`, UNNEST(SPLIT(geartype, '|')) AS g
    WHERE ssvid IN (SELECT ssvid FROM fleet) AND g != ''
  ),
  per_vessel AS (
    SELECT f.fleet, f.cls, f.ssvid,
      IFNULL(ANY_VALUE(s.a_registry), FALSE) AS a_registry,
      COUNT(r.g) > 0 AS has_registry,
      IFNULL(LOGICAL_OR(r.g = f.cls), FALSE) AS exact,
      IFNULL(LOGICAL_OR(
        (f.cls LIKE '%longline%' AND r.g LIKE '%longline%') OR (f.cls LIKE '%purse%' AND r.g LIKE '%purse%') OR
        (f.cls = 'carrier' AND (r.g LIKE '%carrier%' OR r.g LIKE '%reefer%'))), FALSE) AS family
    FROM fleet f LEFT JOIN src s USING (ssvid) LEFT JOIN reg r USING (ssvid)
    GROUP BY f.fleet, f.cls, f.ssvid
  )
SELECT fleet, cls, COUNT(*) AS vessels, COUNTIF(a_registry) AS a_registry_source, COUNTIF(has_registry) AS has_registry_gear,
  COUNTIF(exact) AS exact_match, COUNTIF(family) AS same_family
FROM per_vessel GROUP BY fleet, cls ORDER BY fleet, cls
