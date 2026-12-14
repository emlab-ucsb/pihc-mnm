# Encounters at sea and fish carriers (Q2 carriers, Q3 potential transshipment), 2026-12-14

## Data (all run 2026-12-14)

- Pipeline 01 `pihcmnm_encounters_bq` -> `emlab-gcp.pihc_mnm.pihcmnm_encounters` (sql/pihcmnm_encounters.sql, 32.7 GB,
  49 s): raw GFW pipe v5 encounters (`pipe_ais_v5_published.encounters`), one row per encounter x fleet vessel, any
  partner class, WCPFC bounding box (98E-130W, 60S-55N; exact WCPFC test in R), `is_published` flag
  (> 2 h, median speed < 2 kn, not at 0,0: GFW's encounter-events filter). 3,347,705 rows, 0.82 GB.
- Check (sql/check_encounters_raw_vs_published.sql, June 2024, 0.17 GB): is_published = TRUE 738,146, all in
  `product_events_encounter`; FALSE 632,847, none in it. Exact match.
- Raw encounters all last >= 2 h (the raw table's own minimum), so raw vs published differs on speed mainly.
- Pipeline 02 downloads (data/bq_gfw_analysis/, gitignored):
  - `encounters.csv` (55 MB): the table without partner_class 'gear' (3.18 M gear rows = AIS buoys, 95%).
  - `encounters_gear_summary.csv`: gear encounters per year x fleet class x flag x published.
  - `encounter_vessel_trips.csv` (290 MB, ~43 GB scan): all voyages_c3 trips of both vessels (no gear partners).
  - `q2_pago_pago_trips_all_vessels.csv` (3.3 MB, 47 GB scan): trips of ANY vessel arriving at / departing from
    Pago Pago, with GFW class and flag by year.
  - `carrier_identity.csv` (0.03 GB): identity_core records of the carriers arriving at Pago Pago.
- R: r/functions_q2_encounters.R, targets enc, pp_carriers, pp_classes, q2.8-q2.15 figures and tables.

## Decisions

- Keep any partner class (grouped in R: carrier / bunker or tanker / fishing vessel / other or unknown).
- Raw table + is_published flag (not GFW's product table); report the published ones, show raw-only in figures.
- No authorization / potential-risk columns (event_info) on purpose.
- No AIS pings: encounter mean position + trips only.
- Next port = arrival port of the vessel's trip containing the encounter (shortest if overlapping); also "arrived at
  Pago Pago within 30 days" (`enc_pp_days`).

## Findings (published, inside WCPFC, Jan 2015 - Sep 2026; after the class tie fix below)

- 56,583 published of 117,689 raw encounters (no gear). Carriers 6,945 (164 carriers), bunkers/tankers 10,461,
  fishing vessels 30,012, other/unknown 9,165.
- US longliners: 0 carrier encounters. US purse seiners: 66 carrier (12 vessels, 2017-2023, 42 in 2020), 411 bunker
  or tanker. None inside a monument or US EEZ with a carrier, bunker or tanker.
- Purse seine carrier encounters spike in 2020 (781 non-US, 42 US) and 2021 (409, 10): COVID-19 years (reference
  needed).
- Carriers' next port: 66% Asian ports (Kaohsiung, Busan, Bangkok), 33% Pacific Island ports, 0.7% Pago Pago
  (51 encounters, 4 carriers): KHANA (PAN, 352796000, arr. Aug 2021), BOYANG BERING (PAN, 352274000, arr. Sep 2021)
  and MONONOK (KOR, 440101000, arr. Nov 2021) after 9 purse seiners (KOR 5, TUV 3, KIR 1), 32 encounters Jul-Nov
  2021 in other EEZs 1,200-3,700 km NW of Pago Pago, 4-50 days before arrival; MYLO (PAN, 352894000, arr. Feb 2026)
  after 19 longliners (16 TWN), high seas 4,000-4,400 km E.
- Pago Pago carrier arrivals: 64 (30 MMSIs), 18 in 2015 then 2-7/yr; only 4 met the fleets on the trip (3 non-US
  purse seine 2021, 1 non-US longline 2026). The other 60: from Pacific Island ports 30, Asian 15, Americas 10,
  Pago Pago round trips 5.
- Non-US longline fishing trips arriving at Pago Pago with a carrier encounter on the trip: 245 / 569 (43%), 6% in
  2016, 28-42% in 2017-2021, 46-68% in 2022-2026; 244 of 471 Taiwanese, 0 of 75 Cook Islands. Encounters on the
  high seas, median 77 days before arrival; 85% of those carriers next called at Asian ports (mostly Kaohsiung).
- Context: Pago Pago arrivals (all vessels, no harbour moves) 2015-Sep 2026: cargo 1,397, longliners 1,362,
  passenger 1,095, purse seiners 522, bunkers/tankers 320, carriers 64.

## Vessel class ties (found and fixed 2026-12-14)

Pol asked whether only 2 carriers really arrived at Pago Pago after meeting the fleets. Checks:
- Pago Pago is the only port label in American Samoa (8 anchorages), so no arrivals were missed there.
- gfwr check of the Pago Pago carriers (check only, not used for numbers): a few more cases. TALOFA and part of MYLO
  met vessels east of the WCPFC area (out of scope). KHANA (352796000) met KOR/TUV purse seiners in 2021, but our
  encounters table classed it `other_non_fishing`, while the Pago Pago query classed it `carrier`.
- Root cause: in `product_vessel_info_summary`, two vessel_ids of one ssvid can have exactly the same `positions` in a
  year with different `prod_geartype` (e.g. `carrier` / registry_is_carrier vs `other_non_fishing` /
  machine_learning_prediction). About 8,000 ssvid-years in 2015-2026 (3,237 carrier vs other_non_fishing,
  1,325 bunker vs tanker, 1,116 cargo vs carrier, ...). `ARRAY_AGG(... ORDER BY positions DESC LIMIT 1)` then
  picks at random, and two queries can disagree.
- Fix (encounters, Pago Pago all vessels): tie-break by `prod_geartype_source` (vessel_class_override, then
  registry sources, then machine_learning_prediction, then not_applicable), then vessel_id. Both rebuilt
  (BQ table 33.8 GB, downloads 48.2 and 42.8 GB).
- Effect: carrier encounters 5,863 -> 6,945, carriers 135 -> 164, Pago Pago carrier arrivals 53 -> 64, linked
  arrivals 2 -> 4 (KHANA and BOYANG BERING added). The "model reefers not counted" caveat (33 vessels,
  1,076 encounters, 24 followed by Pago Pago) was almost all this tie: now 1 vessel, 33 encounters, none to Pago Pago.
- Fleet table `pihcmnm_ais_messages` (cue "never") is NOT rebuilt: 62 tied ssvid-years there (24 vessels, 21 IDN,
  none US, 350 trips, 6,814 fishing hours) count as drifting longliners but are registry carriers. Fix at its next
  rebuild. Scripts: ~/scratch/tmp/tie_check.R, tie_fleet.R, model_reefer.R, enc_nums3.R (scratch).

## To check later

See report/open_items.qmd, "Data checks from the encounters work".

## Check against the GFW API (gfwr::gfw_event, 2026-12-14)

Sample: up to 8 fleet vessels per fleet group (US / non-US longline / purse seine) with published encounters in 2017,
2020 and 2024 (92 vessel-years), API events per vessel and year inside the same WCPFC bounding box. API eventId =
encounter_id + ".1" / ".2". Script: ~/scratch/tmp/gfwr_enc_check.R (scratch).
- Every API encounter is in our published set: 377 of 377, none only in the API.
- Carriers 40 / 40 matched, bunkers and tankers 154 / 156.
- Our published set has 459 more, which the API does not serve: fishing gear partners 379, insufficient_data 58,
  other_non_fishing 15, passenger 3, and 4 edge cases (2 longliner pairs at the Taiwan coast, 23.1N 121.4E, 2 tankers).
- The API only serves encounter pairs of its public vessel types: fishing-fishing, fishing-bunker, fishing-carrier
  (types seen in the sample). Our "Other or unknown" group is therefore not in the API / GFW map.

## Decision (2026-12-14, after the API check)

- Main text: published encounters only (= GFW's product table) with GFW's `carrier` class (prod_geartype, the class
  used everywhere in the project). Encounters with bunkers/tankers (fuel), other fishing vessels (ambiguous) and
  other/unknown vessels are not used for Q2/Q3, only described in the appendix (`#sec-app-pago-pago-encounters`,
  figure q2.8 with raw vs published by vessel type).
- Model reefers not counted: before the tie fix, 33 vessels with `rf_atomic_class` = specialized_reefer but
  prod_geartype = other_non_fishing (1,076 published encounters, 24 followed by Pago Pago). After the fix: 1 vessel,
  33 encounters, none followed by Pago Pago (see "Vessel class ties").

## Carrier trips of interest (decision, 2026-12-14, later)

Pol: the whole report is only about carriers that might carry catch from the vessels of interest, so the carrier
side mirrors the fishing side: first select the carrier trips of interest, then look at their ports. The earlier
figure of all carrier arrivals at Pago Pago (q2.11_carrier_arrivals, 60 of 64 arrivals grey = no encounter with
the fleet) started from the port side and was dropped.
- Carrier trip of interest = a carrier trip (voyages_c3, as for the fleet) with at least one published encounter
  with a fleet vessel inside WCPFC. Target `carrier_trips` (`prep_carrier_trips()`): 947 trips, 164 carriers.
  8 encounters on carrier trips not complete in the data are left out.
- Fleets met: non-US longliners 636 trips, non-US purse seiners 311, US purse seiners 23, US longliners 0.
- Trip ended at: Asian ports 54%, Pacific Island ports 45%, Americas 0.7%, Pago Pago 4 (0.4%: 3 after non-US
  purse seiners in 2021, 1 after non-US longliners in 2026, none after US purse seiners).
- Longline carriers: Kaohsiung 26%, Busan 19%, Papeete and Majuro 8%. Asian share 50% (2015-19) -> 73% (2022-26).
- Purse seine carriers: Tarawa, Bangkok, Funafuti, Rabaul, Pohnpei, Majuro. Peak 2020-21 (Asian 55% vs 9% before).
- US purse seine carriers: 12 vessels, 10 carriers, 66 encounters, 23 trips (2017-2023), to Pohnpei, Majuro, and
  Bangkok / Songkhla in 2020-21. None to Pago Pago.
- Outputs: q2.11_carrier_trips_ports.png (per year by port region, by fleet met), q2.10_carrier_next_port.png (now
  trip level, top 10 ports by fleet met), q2.14_carrier_trips_pago_pago.csv (the 4 trips), q2.17_carrier_trip_ports.csv
  (appendix, ports with >= 5 trips), q2.16 map unchanged. The 64 carrier arrivals at Pago Pago remain as one number
  for scale (to discuss).
