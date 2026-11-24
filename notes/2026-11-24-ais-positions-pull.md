# AIS ping pull (`sql/pihcmnm_ais_messages.sql`): decisions so far

Draft agreed in the 2026-11-24 discussion. Not run yet: nothing in `emlab-gcp.pihc_mnm` so far.

## Downstream rule: define fishing from `nnet_score`

The table stores the raw GFW fishing score (`nnet_score`) per ping and **no fishing flag**.
Every query that reads the table must define fishing itself:

```sql
IFNULL(nnet_score > {fishing_score_threshold}, FALSE) AS is_fishing   -- threshold = 0.5
```

- **`nnet_score` is binary in GFW's published messages: 0, 1 or NULL, never in between** (checked
  2026-11-24: 5% block sample of our table, and one full day of `pipe_ais_v4_published.messages`,
  2025-05-01, all vessels: 0 = 77.7%, 1 = 18.0%, NULL = 4.3%, 0 pings strictly between 0 and 1).
  GFW publishes the score already classified, not the model's probability, so the threshold value
  does not matter and score bands / quantiles are not possible. Documented in GFW's BigQuery column
  descriptions (pipe v5 and v3 `messages`): "neural net score. The score is 1 if the neural net
  thinks this is a fishing position"; `segs_activity.fishing_hours`: "Sum of hours for positions
  where nnet_score > 0.5". In our table: drifting longlines
  56% of hours fishing, purse seines ~26%, NULL on 1.5% of pings.
- Online references:
  - GFW, "Version 5 Data Pipeline Release" (released 2026-10-21, v4 kept as static until Apr 2027):
    https://globalfishingwatch.org/platform-update/version-5-data-pipeline-release/ . Fishing model
    "more precise and more conservative" (fewer false positives in ports/transits, some false
    negatives), plus a random-forest secondary classifier that labels as fishing many positions in
    poor-reception areas that had no score before. AIS fishing hours v5 vs v4, same gear class:
    drifting longlines +2.5% (setting better identified), tuna purse seines +21%.
  - GFW apparent fishing effort methods: https://globalfishingwatch.org/dataset-and-code-fishing-activity/
    (time since the previous position counts as fishing if the model says fishing at that position).
  - Turner, Joo et al. 2025, ICES J. Mar. Sci. 82(9) fsaf167, "Clarifying uses and misuses of Global Fishing Watch fishing
    data": https://academic.oup.com/icesjms/article/82/9/fsaf167/8264405 (caveats for the report).
  - The gfwr preliminary run (2026-11-17/18) used `public-global-fishing-effort:latest` and
    `public-global-vessel-identity:v5.0`, after the v5 release, so it most likely used the same v5
    fishing model as our BigQuery table.
- 0.5 is the GFW / ocean-ghg threshold. Keep it as one parameter (a targets value passed to the
  SQL templates) so it can change in one place without re-pulling.
- `nnet_score` can be NULL. `NULL > 0.5` is NULL, not FALSE: wrap it in `IFNULL(..., FALSE)` (or
  `COALESCE(nnet_score, 0) > 0.5`) so those pings count as non-fishing.
- Fishing hours = `SUM(IF(is_fishing, hours, 0))`. Transit / non-fishing hours = the rest.
- ocean-ghg uses `night_loitering` instead of `nnet_score` for squid jiggers. Not needed: squid
  jiggers are not in our vessel classes (and not reading the column saves ~5% of the scan).

## What the query does

- **Pings**: GFW **pipe v5**, `global-fishing-watch.pipe_ais_v5_published.messages` (the references
  use `pipe_ais_v4_published`, which is just a view of pipe v3). The v5 view reads
  `gfw-int-ais-datalake.regions_v1.messages`, joins the v5 `segs_activity` for `clean_segs` and
  the v3 `segment_info` on `seg_id` for `vessel_id`. Same columns and ~same cost as v4
  (2025: 4,961 vs 4,956 GB).
  Use the v5 dataset for the event tables too (`voyages_c3`, `port_visits`, `encounters`,
  `product_events_*`). ALL pings are kept (fishing and not), as in ocean-ghg
  `ping_level_emissions.sql`, so transits, distances, speeds and trip durations can be computed.
- **Quality filters** (ocean-ghg `ping_level_emissions.sql`):
  - speed < 2 x design speed, with speed = AIS `speed_knots` for gaps <= 1 h, else `implied_speed_knots`
  - `hours > 0`
  - good segments and no overlapping segments, both from the v5 `segs_activity`: `good_seg AND
    timestamp >= proto_non_overlapping_first_timestamp`. This is the pipe v5 ocean-ghg version
    (origin/main, commits 11704e1 and 92c37c0, Oct-Nov 2026). It replaces the manually updated
    `gfw_research.overlap_segs_daily_*` table (OLAS), which dropped whole overlapping segment-days.
    GFW confirmed the approach; it keeps ~0.1-0.7% more activity than OLAS.
  - Note: the local `~/ocean-ghg` checkout was behind origin/main (still pipe v4 and OLAS) on
    2026-11-24. Read the ocean-ghg SQL from origin/main.
  - pings in water (`world-fishing-827.proj_ocean_ghg.inland_cell_raster`, 0.05 degree cells)
- **Vessel identity**: GFW pipe v5 `pipe_ais_identity_v5_partners_published.product_vessel_info_summary`
  (as in `high_seas_effort_2025.sql`), NOT the ocean-ghg `vessel_info` table.
  - Flag (`gfw_best_flag`), engine power (`rf_best_engine_power_kw`) and design speed
    (`rf_max_speed_kn`) collapsed to one row per ssvid with `ANY_VALUE` (they never vary within
    an ssvid). Vessels need power > 0 and speed > 0, and `noisy_vessel` must be false on all rows.
  - **Vessel class = `prod_geartype`** (the class GFW's map / API / 4Wings use, as in the gfwr
    preliminary analysis), joined **by ssvid and year** because it changes by year. When an
    ssvid-year has two values (10k of 15M), the vessel_id with the most positions wins.
  - Why not `rf_atomic_class`: it is one stable, always specific value per ssvid, but it is a
    model prediction. `prod_geartype` is more conservative (specific gear only when GFW is
    confident, otherwise `fishing` / `fixed_gear`; `inactive` / `insufficient_data` in low-
    activity years). Consequence: ~66 US vessels that rf calls drifting longliners are only
    `fishing` in prod and are left out (they were also left out of the preliminary analysis).
    US vessels by year (2018-2025): ~222-234 by prod vs ~260-271 by rf (DLL + TPS, global).
- **Classes kept**: `drifting_longlines`, `tuna_purse_seines`, `purse_seines`, `other_purse_seines`,
  any flag (Q2 needs foreign vessels arriving in Pago Pago). A vessel only counts in the years
  its class is one of these. Left out: `set_longlines` (US ones are the Alaska groundfish fleet),
  `seiners`, `other_seines`, `purse_seine_support`, and all non-fishing classes.
  The SOW says "purse seine" in general and "tuna purse seine" only in RQ3. All 44 US purse
  seiners are `tuna_purse_seines`.
- **Area**: `'WCPFC' IN UNNEST(regions.rfmo)` on each ping (GFW's region tag, checked on messages
  2026-11-24: the value is exactly `WCPFC`). Nothing uploaded.
  - Hawaii longline effort east of 150W (north of 4S) is IATTC and is NOT pulled. Q4 fleet totals
    therefore cover the WCPFC part only. Adding it later means a new full scan.
  - GFW's WCPFC boundary may differ slightly from the FAO polygon our zones' `region` layer uses
    (`data/boundaries/wcpfc.gpkg`). Only matters at the outer edge of the region totals.
- **Output columns**: `ssvid, seg_id, timestamp, hours, lat, lon, distance_nm, speed_knots,
  nnet_score, flag, vessel_class, main_engine_power_kw`.
  Dropped on purpose (2025 dry run: together 16% of the scan, ~1 TB/yr): `receiver_type`
  (satellite vs terrestrial, only used by ocean-ghg for emissions), `distance_from_shore_m`
  (zones locate every ping), `distance_from_port_m` (in-port time comes from port visits /
  trips; if fishing-effort numbers need to match GFW's near-port handling, use port visits).

## Cost (dry runs, on-demand ~$6.25/TB)

- 2025: 5.0 TB. Jan 2015 - Sep 2026: 26.8 TB (~$170).
- **Period: Jan 1, 2015 - Sep 30, 2026** (`analysis_start` / `analysis_end` in the pipeline). No
  Oct-Dec 2014 lead-in (it would cost only ~0.1 TB but was dropped): trips that arrive in early
  2015 lose the part of their track before Jan 1, 2015. Pre-arrival effort for the first weeks
  of 2015 is therefore incomplete (2015 is caveated anyway).
- 2015 is kept (SOW: "for completeness", cautious use; trends from 2016). US longliners were not
  required to carry AIS until Mar 1, 2016 (33 CFR 164.46, 80 FR 5282): 12 US drifting longliners
  in 2015, 103 in 2016, ~150 from 2017 (preliminary data). Purse seiners already complete in 2015.
- Every query on the `messages` view pays ~28 GB fixed overhead (its joins), so build in **yearly**
  chunks, not monthly (`create_bq_partitioned_table_in_chunks(chunk_by = "year")` from ocean-ghg).
- Fleet and area filters only shrink the stored table, not the scan. Columns drive the cost:
  `regions.rfmo` added ~15%, dropping `night_loitering` saved ~5%, dropping `receiver_type` and
  the two distance columns saved ~16%.

## Linking pings to trips, port visits and encounters (downstream)

GFW pipe v5 event tables are keyed on `vessel_id` (+ `ssvid`, times): `voyages_c3`,
`port_visits` (`vessel_id`, `ssvid`), raw `encounters` (`vessel_1_id`/`vessel_2_id` and
`vessel_1_seg_ids`/`vessel_2_seg_ids`), `product_events_encounter` (`vessel_id`, `seg_id`).

- `vessel_id` is **not** in the ping table, on purpose. It is a function of `seg_id` (the messages
  view itself joins `segment_info` on `seg_id`), so get it later, once, for cheap: build a lookup
  `seg_id -> vessel_id` for the segments in our table from
  `global-fishing-watch.pipe_ais_v5_published.segment_info` (dry run ~27 GB, once) instead of
  adding it to the pull (~160 GB over 12 yearly chunks). Same values as the view's.
- Why `vessel_id` and not only ssvid: one ssvid maps to several vessel_ids (2015-2026: 55% of US
  and 81% of foreign ssvids in our fleet), so ssvid + time can match a ping to another vessel_id's
  trip / port visit (ocean-ghg works around it with `reliable_vessel_ids` and `DISTINCT`).
  Count vessels by ssvid; link to GFW events by vessel_id (or seg_id).
- Ping -> trip / port visit: range join on vessel_id and `timestamp` in (start, end], as in
  ocean-ghg `ping_assignment_to_voyage_monthly.sql` / `ping_assignment_to_port_visit_monthly.sql`
  (materialise the assignment once, partitioned by date and clustered by ssvid).
- Encounters do not need pings (see `notes/2026-11-24-encounters-and-carriers.md`).

## Built (2026-11-24)

`emlab-gcp.pihc_mnm.pihcmnm_ais_messages`, target `pihcmnm_ais_messages_bq`, now with
`cue = tar_cue(mode = "never")`.

- 12 yearly chunks in 12.5 min, **billed 27,296.1 GB (~24.8 TiB, ~$155)**, every year exactly its
  dry run. Log: `~/scratch/tmp/ais_messages_build.log`.
- **950,880,622 pings, 133.7 GB**, all 4,291 days (2015-01-01 to 2026-09-30), partitioned by day,
  clustered by ssvid.
- Pings per day (all longliners + purse seiners in WCPFC): 2015 23k, 2016 49k, 2017 83k, 2018 147k,
  2019 176k, 2020 243k, 2021 287k, 2022 284k, 2023 395k, 2024 343k, 2025 320k, 2026 337k.
- Later queries on it: filter on dates (partitions) and ssvid (clustering) to keep scans small.
  A dry run shows the partition saving, not the clustering saving.

## Decided before the build (2026-11-24)

- **Carriers are NOT in the ping table.** Q2.2 asks where carriers operated before reaching
  Pago Pago: describe it from their port visits and encounters only (see the encounters note).
  Adding them later means a new full scan.
- **`vessel_id` not added** (see above).
- The SQL is final: any edit (comments included) makes the targets build outdated until
  `cue = tar_cue(mode = "never")` is set after the build.
- Test run (2026-11-24, May 1-2, 2025, table `pihc_mnm.test_pihcmnm_ais_messages_20250501_02`):
  billed = dry run (61.4 GB), 623,813 rows, 87.8 MB (~141 bytes/ping). Extrapolated full table:
  ~1.3 billion rows, ~190 GB (upper bound). 10 US longliners fishing around Johnston, as in the
  preliminary analysis. No duplicates, no pings outside WCPFC, nnet_score NULL on 1.5%.
- Full build: dry run 27,296 GB (~24.8 TiB) in 12 yearly chunks (2015: 0.44 TB ... 2025: 4.96 TB),
  ~$155 at $6.25 per TiB. No cost caps in the build (each year's dry-run estimate is logged before
  running, billed GB after). Target built with `resume = TRUE` (tested 2026-11-24 on a throwaway table): if the build
  stops, the next tar_make only runs the missing years; each year is one job, so it is either fully
  in the table or not at all. Before re-running after a crash, check no chunk job is still running
  in BigQuery. To rebuild from scratch, delete the table first.
  Run `tar_make(names = "pihcmnm_ais_messages_bq")`. The `zones_bq` upload target is commented out
  for now, so even a plain `tar_make()` only builds the ping table (plus cheap value targets).
