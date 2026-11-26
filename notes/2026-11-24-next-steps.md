# Next steps (list from 2026-11-24)

Open work after the report additions for the public comment (monument fishing tables, buffer density,
transits, non-US fleet map). Nothing below has been run. Any BigQuery query: dry-run first and ask.

## 1. Encounters (draft ready, not run)

- Draft: `sql/pihcmnm_encounters.sql`. One row per encounter and fleet vessel, WCPFC, 2015 - Sep 2026,
  fleet = all flags (same vessel list as the AIS positions table). Used both to list the partner vessels
  (carriers, bunkers, support) and to map and count encounters by area.
- Decided: carriers come only from encounters with our fleet. A carrier that never met our fleet is out.
- Option chosen for the draft: raw `encounters` + `vessel_info` + only event_id and the WCPFC tag from
  `product_events_encounter`. Estimate ~42 GB (sum of per-table dry-runs, not a dry-run of the draft).
  The product table with its JSON columns would be ~200 GB.
- To decide:
  - add GFW's authorization status / "potential risk" flag (product `event_info`, +~80 GB, ~124 GB total),
    possibly relevant for the public comment
  - row layout: fleet perspective (as drafted, fleet-fleet encounters twice) or one row per encounter
  - partner groups (carrier, bunker, purse_seine_support, fleet, other)
  - WCPFC filter at the mean position leaves out encounters east of 150W (consistent with effort)
- Then: dry-run the full query, ask, add the target to `_targets_01_data_pull.R`.

## 2. Trips table

- `pihcmnm_trips` (one row per trip) and `pihcmnm_trip_effort_by_area` (trip x area).
- Fleet vessels: trips with AIS aggregates (distance, fishing hours, effort by area, last fishing position
  before arrival) and a coverage column (hours covered by our WCPFC positions / trip duration).
- Encounter partners: all their trips from GFW voyages (ports, times, duration only, no positions).
- Link each encounter to both vessels' trips.
- Keep trips with an unnamed port (flagged) so Pago Pago arrivals are not undercounted. Set a maximum
  trip duration per gear for the trip statistics.
- Serves Q2 (Pago Pago), Q3 (other ports of the US purse seine fleet), trip durations (kickoff) and Q4.

## 3. US vs non-US fleets: spatio-temporal overlap

Goal: a better comparison than the two separate maps in "US Fishing Fleets in the WCPFC" (fig09c):
where and when non-US fleets fish in the same places as the US fleet.

- Now: `effort_grid_foreign.csv.gz` is foreign fishing hours per 0.1 deg cell summed over 2015 - Sep 2026,
  no time component.
- Data: the BigQuery effort grid table (`pihcmnm_effort_grid`) already has month x 0.1 deg cell x gear x
  flag group (US / foreign). A query on it (not on the ping table) gives the foreign grid by month.
  A breakdown by foreign flag (China, Taiwan, ...) is not in the grid table and would need the ping table.
- Ideas:
  - per cell and period (month, quarter or year) and gear: US only / non-US only / both, mapped by period
  - share of US fishing hours in cell-months where non-US vessels also fished (and the reverse), over time
  - an overlap index per year and gear (e.g. Schoener's D on the two effort distributions)
  - around the monuments: non-US effort just outside (buffers, high seas, other EEZs) in the same months the
    US fleet fished inside the band (2025 reopening)

## 4. Apparent fishing in closed areas: edge or inside, and possible transit misclassification

Questions for the closed-period rows of the monument fishing tables:
(a) does the fishing happen at or near the boundary, or well inside?
(b) does it happen on transit routes, which could mean transits misclassified as fishing?

- Needs a ping-level list of the closed-area fishing positions (the current table aggregates them per
  trip), with the neighbouring positions of the same trip (before and after, fishing or not). Small output,
  but it reads the ping table (dry-run and ask).
- Distance inside the boundary per ping: `ST_DISTANCE(point, ST_BOUNDARY(area))`. Classes (e.g. 0-5, 5-10,
  10-25, more than 25 km inside), and per trip the max and median distance inside. Map the pings over the
  boundary.
- Transit indicators, per ping and trip:
  - speed (check typical longline setting / hauling / transit speeds before choosing thresholds)
  - straight track (course changes)
  - isolated fishing pings between non-fishing ones (one-ping incursions)
  - share of the trip's positions inside that are classified as fishing
  - AIS gap before the ping (gap hours inflate fishing hours)
  - overlap with the transit corridors (`transit_grid`, `sql/report_transit_grid_us.sql`)
- References: the same indicators for fishing just outside (buffers) and for open-period fishing (2025 band).
- Output: a class per trip (edge incursion / likely transit misclassified / sustained fishing inside) for the
  vessel tables and the public comment, with caveats.

## 5. Positions dropped by our cleaning (found 2026-11-25)

Exploratory check of the 19 Johnston reopening trips (`~/scratch/tmp/explore_jo_trips_2025*`, ~4.2 GB billed
in total): 5 trips have stretches of 37-538 h with no positions in `pihcmnm_ais_messages`, all around
Johnston (12-19N, 163-169W, inside WCPFC). They are not AIS gaps (the next position has only minutes of
`hours`), so GFW has positions there and one of our cleaning steps dropped them (likely the segment filters:
`good_seg` / `proto_non_overlapping_first_timestamp`, or the speed filter). CAPT K (367699410), Apr 23 trip:
93% of the trip missing. Fishing in those stretches is missing from our effort numbers too (possibly in the
band), although our band total matches GFW's public API (1,165 vs 1,168 h), so GFW's products likely drop
them as well. To do: find which filter drops them (segs_activity / messages for these vessels and dates,
dry-run first) and how common this is across the fleet.

Fleet-wide (2026-11-25, trips table, Hawaii longline trips Honolulu to Honolulu of 7 days or more): many trips
have coverage < 0.5, mostly one long missing stretch (median 447 h) that ends only ~230 km from where it
starts, with little fishing recorded. Part of it is fishing east of 150W (US longline effort in our table stops
sharply at 150.1W), but half of these trips never get near 150W in our positions (farthest kept position a
median 683 km from Honolulu). It is spread over 156 of 192 vessels and grows over time (21 trips in 2016, 615
in 2025). Well-measured trips (coverage >= 0.5, little time near 150W) fall from 69% of trips in 2016 to 36%
in 2025. To do first: locate the start / end of the missing stretches for a sample of these trips (our ping
table, cheap) to tell exits east of 150W from positions dropped by the cleaning.

Trip distances for those trips were filled by bridging between kept positions (straight line, or bridge
hours x the trip's own speed, whichever is larger). The trips table should do the same and report the
bridged hours per trip.

## 6. Smaller items

- Add the number of fishing pings to the monument fishing tables (makes single-ping cases obvious).
- Helper listing targets with a real reason to re-run (from `tar_sitrep()`, since `tar_outdated()` flags
  nearly everything downstream of the always-run `*_modified` targets), flagging the ones that query BigQuery.
- Commit the work since 964596f when asked (report additions, `sql/report_*.sql`, data CSVs, figures,
  `sql/pihcmnm_encounters.sql`, these notes).
