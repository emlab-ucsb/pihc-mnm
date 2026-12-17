# Why does AIS coverage of US purse seine trips to Pago Pago fall? (Figure E.3 check)

Gavin's review: vet Figure E.3 (mean AIS coverage of trips arriving at Pago Pago) or remove it and the
paragraph in `report/pago_pago.qmd` ("Part of the fall in US purse seine arrivals after 2023 may come from the
AIS data rather than the fleet").

Kept apart from the targets pipelines: scripts in `analysis/coverage_check/`, outputs in its `out/` folder
(gitignored). Nothing here feeds the report until we decide what to write.

## What is measured

Per trip (`sql/pihcmnm_trips.sql`): coverage = sum of `hours` of the trip's positions / trip duration. Positions
come from our cleaned messages table (`sql/pihcmnm_ais_messages.sql`), which keeps only:

- pings inside the WCPFC Convention Area (GFW `regions.rfmo`),
- pings on good segments, without overlapping segments, unrealistic speeds, zero hours or land positions.

US purse seine trips arriving at Pago Pago (`q2_arrivals`, `is_visit`), mean coverage by year:

| 2015 | 2016 | 2017 | 2018 | 2019 | 2020 | 2021 | 2022 | 2023 | 2024 | 2025 | 2026 |
|------|------|------|------|------|------|------|------|------|------|------|------|
| 0.82 | 0.84 | 0.77 | 0.70 | 0.73 | 0.66 | 0.61 | 0.56 | 0.53 | 0.16 | 0.28 | 0.13 |
| 39 trips | 29 | 39 | 57 | 36 | 50 | 22 | 35 | 49 | 27 | 15 | 12 |

## Candidate causes of the missing time

1. Outside WCPFC: the vessel was east of the Convention Area (eastern Pacific, IATTC). AIS on, but not in our table.
2. Cleaning filters: pings exist inside WCPFC but our filters dropped them.
3. No messages: AIS off, or not received (poor satellite reception).
4. Trip definition: missed port visits merge trips, or the trip runs past the study period (positions only exist
   inside the period).

## Step 1: local, free (trips table already on disk)

For US purse seine trips to Pago Pago, by year (longline trips as a control):

- Split the missing time of each trip into: `port_out_hours` + `port_in_hours` (gaps at the start and end),
  `bridged_hours` (gaps mid-trip), and of those `edge_bridged_hours` (gaps whose two ends are near the eastern
  WCPFC boundary, the signature of cause 1).
- Trips with `pings = 0` (count as 0%): how many per year. A few of them can pull a small yearly mean down.
- Trip length and `complete_in_period`: long or truncated trips (cause 4).
- Longitude of the first and last positions and of the gap ends: do gaps open and close near 150 W?
- Median as well as mean, given 12-27 trips a year after 2023.

If edge gaps explain most of the drop, cause 1 is likely and Step 2 only needs to confirm it.

## Step 2: BigQuery, targeted at these trips only

Read the raw GFW messages (`global-fishing-watch.pipe_ais_v5_published.messages`) for the US purse seine trips to
Pago Pago only, without the WCPFC filter and without our cleaning filters, and compare each trip with our positions.

Keeping it cheap:

- Only the vessels (ssvid) and the exact trip windows (departure to arrival). The table is partitioned by date and
  clustered by ssvid, so the query must filter `DATE(timestamp)` with constant ranges (one
  `(ssvid = ... AND timestamp BETWEEN ... AND ...)` term per trip, written out from R, not a join with a trips
  table, which does not prune partitions).
- Only the columns needed: `ssvid`, `timestamp`, `lon`, `lat`, `hours`, `seg_id`, `regions.rfmo`.
- Start with the 2022-2026 trips (about 140); add earlier years only if needed.
- `--dry_run` first and report the estimate. Above 10 GB, stop and ask. The dry run does not count the savings from
  clustering, so the bill should come in lower than the estimate. If the estimate is high, split by year.

Per trip, the time covered by:

- all raw messages (any area): the upper bound of what AIS recorded,
- raw messages outside WCPFC: cause 1,
- raw messages inside WCPFC minus our positions: cause 2,
- no raw messages at all: cause 3 (or 4).

Optional, cheap: GFW AIS gap events (AIS likely turned off) for the same vessels and windows, to separate AIS off
from poor reception in cause 3. Table name to confirm in the GFW datasets.

## Step 3: decide

- Mostly cause 1 (outside WCPFC): the drop says where the vessels fish, not that AIS records are incomplete.
  Remove Figure E.3 and the paragraph, or rewrite the paragraph to say that recent US purse seine trips spend more
  time east of the Convention Area, outside the data.
- Mostly cause 2: a pipeline issue; review the filter that drops them before anything else.
- Mostly cause 3: keep the "lower bound" caveat, with the evidence.
- Mixed or unclear: remove the figure and the paragraph, as Gavin suggests.

## Results so far (2026-12-17)

Step 1 (`analysis/coverage_check/step1_local.R`): US longline trips keep a median coverage of 0.90-1.00 every year;
US purse seine trips drop to a median of 0.09 (2024), 0.12 (2025) and 0.04 (2026), 12-27 trips a year. By the
`edge_bridged_hours` rule almost none of the missing time is at the eastern WCPFC edge, but that rule misses exits
across the 4S line between 150W and 130W.

Step 1b (`analysis/coverage_check/step1b_gap_ends.R`, 1.48 GB billed): coordinates of both ends of every gap > 24 h
for the 138 US purse seine trips of 2022-2026 in our positions table. Missing time in 2024-2026: 45% in gaps with both
ends inside the Convention Area or near Pago Pago, 44% before the first or after the last position (also inside or
near port), about 12% in gaps touching the eastern edge (4S line included). The vessels go dark within a day of
leaving Pago Pago and reappear weeks later still inside the area. One 2025 trip has a 389-day gap (missed port
visits merging trips, cause 4), about 14% of the 2024-2026 missing time.

So cause 1 (fishing outside WCPFC) explains little. Causes 2 (our filters) and 3 (AIS off or not received) are not
yet separated: that needs Step 2 (raw messages).

Decision: Figure E.3 and its paragraph removed from the report for now (reply to Gavin in the feedback doc). The
figure is still built by the `q2_fig_coverage` target (`figures/report/fig_E.2_coverage.png`). To put them back:

Paragraph (was in `report/pago_pago.qmd`, after the Figure 3.1 chunk):

> Part of the fall in US purse seine arrivals after 2023 may come from the AIS data rather than the fleet. The mean AIS coverage of US purse seine trips to Pago Pago fell below normal levels, while the coverage of longline trips stayed consistent (@fig-app-q2-coverage). Not only are fewer purse seiners presumably operating out of Pago Pago, but those still active have incomplete AIS records. Much of their fishing therefore goes unrecorded, and many of their trips show no apparent fishing and get dropped from the analysis. We can not explain what causes this, but seems reasonable to interpret the purse seine numbers for 2024-2026 as a lower bound.

Appendix section (was in `report/appendix_pago_pago.qmd`, before "Fish carriers"; also add `"q2_fig_coverage"` back
to that page's `tar_load`):

```
## AIS coverage of the trips arriving {#sec-app-pago-pago-coverage}

```{r}
#| label: fig-app-q2-coverage
#| fig-cap: "AIS coverage of the drifting longline and tuna purse seine trips arriving at Pago Pago Harbor: mean share of the trip time, from departure to arrival, with AIS positions, per year of arrival, US and non-US. All arrivals, with or without apparent fishing. Trips without AIS positions count as 0%. Non-US purse seine: 1 trip in 2025 and 1 in 2026."
fig(q2_fig_coverage)
```
```
