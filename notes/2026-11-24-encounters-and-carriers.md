# Encounters (potential transshipment) and fish carriers

Notes from the 2026-11-24 discussion while drafting the ping pull (`sql/pihcmnm_ais_messages.sql`).
Nothing here is built yet. Use it when we get to the encounter part of Q3.

## What we answer

SOW Q3, component 4: **potential transshipment by the US-flagged purse seine fleet**.

- Maps of where vessel-to-vessel encounters happened.
- Counts and time series by location: inside the monuments (PIHMNM, RAMNM), elsewhere in the US
  EEZ, high seas (other EEZs come for free with our zones).
- Caveat in every output: an encounter does not confirm a transshipment.

Possible additions (not promised to PIHC, raise them first):

- **US longliners as well.** At-sea transshipment is common for longliners (incl. the Hawaiʻi
  fleet), while WCPFC rules generally ban at-sea transshipment by purse seiners in the
  Convention Area (check the current CMM before writing this up). With the US purse seine fleet
  down to 2 vessels by 2026, the purse seine result may be close to empty. Same table, no extra cost.
- **Where carriers go after an encounter** (see below). Links Q3 to the port questions
  (Q2 Pago Pago, Q3 other ports). The earlier PRI report did the reverse: carrier trips ending
  in Pago Pago and the encounters on those trips.

## Key decision: encounters do NOT go in the ping pull

- The encounter tables already give where and when (mean lat/lon, start/end time) and both
  vessels. We do not locate encounters through our pings.
- What we reuse from the ping pull is the **fleet definition** (same vessel list: flag,
  `prod_geartype` by year, noisy-vessel filter), so effort and encounters describe the same vessels.
- Encounter positions are joined to `zones` with `ST_COVERS`, like the pings.
- Next ports come from trip and port tables, also without pings.
- Pings would only matter for the track around an encounter (speed before/after). Not needed.
- Carriers are also left out of the ping pull: their port visits and encounters come from event tables.

## How the reference repos used encounters

Both used them only as an **exclusion filter** for loitering emissions (drop loitering that
overlaps an encounter), never as an analysis object:

- `emlab-ucsb/ocean-ghg-ct-ers`, `sql/loitering_sql/loitering_events_with_voyage_info_filtered.sql`:
  `global-fishing-watch.pipe_ais_v4_published.encounters`.
- `emlab-ucsb/proj-ocean-ghg-port-loitering`, `sql/loitering_events_with_voyage_info_unfiltered.sql`:
  `world-fishing-827.pipe_ais_v3_published.encounters`.
- Columns used: `encounter_id, vessel_1_id, vessel_2_id, start_time, end_time`.
- Join pattern (reusable for "which trip contains this encounter"): event to event by `vessel_id`
  and time overlap, e.g.
  ```sql
  LEFT JOIN encounters
    ON (encounters.vessel_1_id = voyages.vessel_id OR encounters.vessel_2_id = voyages.vessel_id)
    AND event_start <= encounters.encounter_end_time
    AND event_end >= encounters.encounter_start_time
  ```
- Trips: `voyages_c3` filtered to `trip_start_confidence >= 3 AND trip_end_confidence >= 3`
  (c3 includes c4), with `reliable_vessel_ids` (vessel_info rows with any identity field) and
  `anchorages.named_anchorages` for port names (see ocean-ghg `sql/ais/voyage_info.sql`).
  ct-ers later switched to its own frozen `voyage_info` table so upstream changes do not shift results.
- ct-ers excluded `specialized_reefer` from loitering because those vessels are strongly tied
  to encounters with fishing vessels, i.e. transshipment. Supports treating carriers as the
  transshipment side here.
- Their methods also note GFW's known limit: single-vessel loitering (one vessel broadcasting)
  can hide a transshipment that never shows up as an encounter. Worth a line in our caveats.

## Which encounter table

| Table | Dry run (2015 - Sep 2026, needed columns) | Has |
|---|---|---|
| `pipe_ais_v4_published.encounters` (raw) | ~24 GB | ids, times, mean position, distance, speed, `vessel_1_id`, `vessel_2_id` only |
| `pipe_ais_v4_published.product_events_encounter` | ~129 GB | what GFW's API/map shows: `event_vessels` (ssvid, name, flag, type, RFMO authorisation per vessel), `event_info` (`vessel_classes` e.g. `carrier-fishing`, `potential_risk`, `main_vessel_destination_port`), `regions_mean_position` |

- Product table: less work and matches GFW's public numbers. Raw table: cheaper, but we look up
  ssvid/flag/class ourselves (vessel_id -> ssvid via `vessel_info` / `segment_info`).
- Both are views over `pipe_ais_v3_published`. Filter on the partition column
  (`event_start` / `start_time`) to keep scans down.

## Who counts as a carrier

From `product_vessel_info_summary` (pipe v5), `prod_geartype` (checked 2026-11-24, 2014-2026):

- **`carrier`**: ~2,670 ssvids, all with `registry_is_carrier = TRUE`. By `rf_atomic_class`:
  ~900 reefers (`specialized_reefer` + `container_reefer`), 927 `cargo`, 342 no class, and ~400
  fishing types (trawlers, 89 `drifting_longlines`, 18 `tuna_purse_seines`, squid jiggers),
  likely motherships or vessels also licensed to carry fish.
- **`bunker`** (~1,800, fuel tankers): an encounter with a bunker is refuelling, not transshipment.
  Keep as a separate category or drop.
- **`purse_seine_support`** (30): support vessels, not carriers.
- In the encounter table, use `event_info.vessel_classes`: `carrier-fishing` for potential
  transshipment, `support-fishing` (bunkers) apart, `fishing-fishing` apart.

## Steps when we build it

1. **Encounters**: product (or raw) encounters 2015-01-01 to 2026-09-30 where one vessel is in our
   fleet (same vessel list as the ping pull, by ssvid and year). Keep partner ssvid, flag,
   class, `vessel_classes`, duration, median distance and speed.
2. **Zones**: `ST_COVERS(z.geometry, ST_GEOGPOINT(lon_mean, lat_mean))` against `pihc_mnm.zones`,
   all matching areas (layers overlap across, not within: only add up within one layer).
3. **Outputs**: maps (0.1 degree or points), counts by zone, layer, year/month, partner type and
   flag. Mark the 2025 reopening window (Apr 25 - Aug 8, 2025).
4. **Extra, ports after the encounter**: the carrier's trip containing the encounter
   (`voyages_c3`, confidence >= 3, `trip_start <= event_start AND trip_end >= event_end`), its
   `trip_end_anchorage_id` -> `named_anchorages` (label, iso3). Cross-check with
   `event_info.main_vessel_destination_port`. The same works for the fishing vessel's own next port.
   Summarise destination ports (share to Pago Pago), time from encounter to arrival, by year and flag.
   Pago Pago anchorages: `label = 'PAGO PAGO HARBOR'`, `iso3 = 'ASM'` (8 s2ids).

## Caveats to carry

- An encounter does not confirm a transshipment. A port visit does not confirm a landing.
- A carrier meets several vessels per trip: catch cannot be traced to a port. At most: "a carrier
  that met a US vessel in X then went to Y".
- AIS undercounts (switched off, poor reception). Single-vessel loitering can hide transfers.
- No catch, revenue or species claims.
