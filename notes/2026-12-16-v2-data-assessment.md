# Assessment of the GFW / BigQuery data chain behind the report

Independent review of the path from the GFW tables to the numbers and statements in "US Fishing In and Around
the Pacific Marine National Monuments". Finished on 2026-12-22. Nothing was changed in code, SQL, data or report
text: the fixes below are suggestions.

**What was reviewed.** Branch `analysis_review` at `850358d` (same commit as `main`), which contains the v2 pipeline
of `cleanup-unused`. The v2 files have since been renamed: `_targets_01_data_pull_v2.R` is `_targets_01_data_pull.R`,
`sql/v2/v2_*.sql` is `sql/*.sql`, `data/v2/` is `data/bq/`, `data/v2/compat/` is `data/derived/`, and the dataset
`pihc_mnm_v2` is `pihc_mnm`.

**What could not be checked.** BigQuery was not available (the login had expired and needs an interactive
`gcloud auth login`), so no query was run, not even a dry run. Everything below comes from the code, the downloaded
CSVs, the report text and public documents. Section 5 lists what still needs BigQuery.

**Terms.** *Trip coverage* is the `coverage` column of the trips table: hours of our AIS positions inside the
Convention Area, divided by trip duration. *Detected fishing* means apparent fishing hours above zero.

---

## 1. Verdict

**The data chain is sound for questions about where vessels fished, and not fit, as written, for questions about how
fishing changed over the years.**

- **The pipeline does what it says.** I recomputed the main figures from the downloads and they reproduce: reopening
  hours, closed-area hours, boundary intensities, arrivals, encounters, grounds. I found no double counting, no
  overlapping areas within a layer, and no error in the reopening dates or the pre-2016 Papahānaumokuākea layout.
- **AIS coverage of the US fleets collapsed during the study period, and the report reads much of that as a fall in
  fishing.** For trips from Honolulu to Honolulu, median coverage fell from 1.00 (2019) to 0.24 (2025). For US
  purse seine trips it fell from 0.998 (2018) to 0.058 (2025). Logbooks show steady Hawaiʻi longline effort over the
  same years.
- **Spatial results mostly survive this**, because they compare places within the same years: the small share of
  effort inside the reopened areas, the gradient at the boundaries, the distance between Pago Pago fishing and the
  monuments.
- **Trend results do not.** The 45% fall in US longline effort, the size of the US purse seine fall, and the "general
  contraction" of the purse seine fleets need a coverage correction, other data, or different wording. This affects
  `fleet_trends.qmd`, parts of `pago_pago.qmd` and `other_ports.qmd`, and four bullets of `index.qmd` (lines 23, 25,
  30 and 32).

The conclusion that the monuments are not what drives these fleets does not rest on the trend results alone. The
spatial evidence supports it.

### Verdict by step

| Step | Verdict |
|---|---|
| **1. Pull from GFW** | |
| Gear classes by year (`prod_geartype`) | Appropriate. Includes about 13 trollers and pole-and-liners as US longliners (finding 6) |
| WCPFC filter | Correct. It counts time east of 150°W as missing, which explains little of the coverage loss |
| `nnet_score > 0.5` | Correct for v5, where the score is 0, 1 or missing |
| Land, speed and segment filters | Appropriate, same as ocean-ghg. Whether they remove more positions in later years is not known (finding 1) |
| Engine power, design speed and noisy-vessel filters | Defensible, but not disclosed or quantified (finding 9) |
| **2. SQL processing** | |
| Hours and gaps | Correct by GFW's definition. Fishing hours have no gap limit (finding 7) |
| Positions to areas, overlapping layers | Correct |
| Trips and port visits | Appropriate, same limits as ocean-ghg. Some merged trips get through (finding 11) |
| Reopening dates, pre-2016 Papahānaumokuākea | Correct |
| Transits, carrier encounters | Correct as coded. Encounters cannot see transfers in port (finding 4) |
| "Trips with apparent fishing only" | Not appropriate for trends once coverage collapses (finding 2) |
| REGION-OTHER subtraction | Correct. The float residues are harmless |
| **3. Local R** | |
| Rebuilt files, aggregation, shares | Correct. Text and captions match the data |
| Vessels vs MMSIs | Acceptable for annual counts. Long-period counts may be slightly high (finding 11) |
| **4. Fit to the questions** | See section 3 |

---

## 2. Findings, by impact

### Finding 1. Most of the US longline decline is a loss of AIS data, not of fishing

**Where:** `report/fleet_trends.qmd:11,21,29,31`, `report/index.qmd:30-32`, `report/_papahanaumokuakea.qmd:28`.
The hours come from `sql/effort_by_area_us.sql:85`.

**What is wrong.** The report says longline effort in the US grounds fell 45%, from about 315,000 hours in 2019 to
173,000 in 2025. The number reproduces, but the fall is mostly in what AIS recorded.

*Test against logbooks.* The Hawaiʻi EEZ lies wholly inside the study area, so AIS hours there can be compared with
logbook hooks there (Pelagic SAFE Report 2024, Table A-89 [1]):

| Year | AIS fishing hours | Logbook hooks (millions) | AIS hours per 1,000 hooks |
|---|---|---|---|
| 2017 | 77,634 | 13.0 | 5.97 |
| 2018 | 97,500 | 15.4 | 6.33 |
| 2019 | 86,815 | 14.3 | 6.07 |
| 2020 | 78,670 | 14.9 | 5.28 |
| 2021 | 102,587 | 23.8 | 4.31 |
| 2022 | 56,576 | 16.6 | 3.41 |
| 2023 | 48,439 | 14.0 | 3.46 |
| 2024 | 48,922 | 16.5 | 2.96 |

From 2019 to 2024 hooks rose 15% while AIS hours fell 44%.

*The fleet did not shrink much.* The Hawaiʻi deep-set fishery had 149 vessels, 1,727 trips and 63.4 million hooks in
2019, and 150 vessels, 1,635 trips and 65.9 million hooks in 2024 [1]. The US national report to ISC gives 149 vessels
in 2025 and describes effort as similar to previous years [2].

*It did not move east out of the study area.* US longline tuna catch in the Eastern Pacific fell between 2020 and 2024,
from 1,863 to 761 t (Table 42 [1]).

*Our own trips table shows the same.* Between 2019 and 2025, all US longline trips:

| | 2019 | 2025 | Change |
|---|---|---|---|
| Trips | 1,865 | 1,751 | -6% |
| Hours at sea | 938,737 | 870,729 | -7% |
| Fishing hours | 325,877 | 175,392 | -46% |
| Coverage, weighted by trip duration | 0.65 | 0.39 | |

And trips of more than 5 days from Honolulu to Honolulu:

| | 2019 | 2025 |
|---|---|---|
| Trips | 1,443 | 1,458 |
| Median coverage | 1.00 | 0.24 |
| Trips with no detected fishing | 12% | 42% |
| Trips with a gap of 7 days or more, away from 150°W | 16% | 57% |
| Median fishing hours on trips with coverage of 0.8 or more | 265 | 285 |

Trips that AIS records well show no less fishing than before. Fishing per observed day went from 13.1 to 12.2 hours.
Applied to hours at sea, that suggests a real change of roughly -13%, not -46%. This assumes that unobserved time
looks like observed time, so it is an order of magnitude and not a replacement figure.

**The cause is not settled, and it matters.** Section 5 of `notes/2026-11-24-next-steps.md` already records the missing
stretches as an open to-do (21 trips in 2016, 615 in 2025). There are two explanations:

- **The signal was off or not received.** Among longline trips with a single gap, about 4,700 gaps last more than 24
  hours and about 100 less. GFW starts a new segment after 24 hours of silence, so this is what lost signal would look
  like. Our total for the reopened band also matches GFW's public API (1,165 against 1,168 hours in that note).
- **Our segment filter dropped the positions.** `sql/pihcmnm_ais_messages.sql:176` keeps only positions after
  `proto_non_overlapping_first_timestamp`. It removes everything a segment holds before that time, and the whole
  segment if the field is empty. ocean-ghg uses the same filter and found that it keeps slightly more activity than the
  old one, but that is an average over all vessels, not a test on this fleet.

The note favors the second because the next position after a gap has only minutes of `hours`. That also fits the first:
the first position of a new segment has no `hours`, so `hours > 0` drops it and the next one is short. Only the raw
messages can tell. Either way the reported trend is affected.

**Update (2026-12-22): tested, and it is not our filter.** `analysis/decline_check/` matches trips of more than 5 days with
GFW's v5 segments. Time with no GFW segment at all went from 22% (2019) to 56% (2025) of US longline trip time, and from
22% (2018) to 72% (2025) for US purse seiners. The quality and segment filters remove less than 0.5% in every year. The
positions are not in GFW's data, so rebuilding our tables would not recover them. In 2023-2026, 65% of the silent
longline time starts within two days of leaving port (30% in 2016-2019). Whether AIS was switched off or not received is
still open.

Coverage by fleet (same folder, step 1) also partly answers open question 2: non-US purse seine median coverage fell from
1.00 (2018) to 0.14 (2025), while non-US longline coverage held (0.93 to 0.96).

Further checks (same folder, steps 4 to 6):
- **AIS disabling.** GFW's v5 disabling events (a prototype model, "likely" and not proof, only gaps starting more than
  50 nm from shore) cover 39% of the missing US longline time in 2019 and 32% in 2025. As a share of trip time that is
  10% and 19% (23% in 2024). For non-US purse seiners it is 11% of trip time in 2018 and 29% in 2025. The rest of the
  missing time is unexplained.
- **Equipment.** Nearly all US longliners used class B AIS in every year (154 of 154 in 2019, 144 of 147 in 2025), so a
  change of equipment class does not explain the loss.
- **Class B elsewhere.** About 80% of non-US longliners also use class B, and they kept their signal: coverage 0.67 (2019)
  and 0.61 (2025), against 0.74 and 0.39 for US class B boats. A general loss of class B reception does not explain the
  US fall. Almost no non-US trips fished in the Hawaii fleet's own waters (3 class B trips in 2023-2026), so a local
  reception problem there cannot be excluded.
- **Well-covered trips** (Honolulu, coverage of 0.8 or more): median fishing hours per trip stay between 251 and 309 every
  year from 2016 to 2026, with no downward trend.
- **All non-US purse seiners:** time with no signal went from 29% (2018) to 72% (2025) of trip time. Filters: under 0.1%.
- **Non-US longliners in the US grounds:** median trip coverage is 0.93 to 1.00 every year, so their 42% decline there
  (149,192 to 87,011 hours) is not a coverage effect.
- **Positions table:** 950,880,622 rows, as expected (closes open question 9).

**Also affected.** The change maps of 2016-2020 against 2021-2025, the dominance figures by year (55 to 68%), and the
claim that non-US effort "declined by a similar amount". The coverage of the non-US longliners in those grounds is
unknown.

**Not affected.** US longline trips to Pago Pago keep a median coverage of 0.90 or more every year. The fall in US
longliners arriving there is real.

**Suggested fix.**
1. Do not present the 45% as a fall in fishing. Use logbook hooks, sets and vessels for the US longline trend, or
   trips and days at sea from port visits.
2. Show coverage by year next to any AIS trend that stays.
3. For the change maps, either use only well-covered trips and compare shares of effort by cell, or drop the maps of
   absolute change.
4. Find out where the positions are lost (section 5) before publishing any AIS trend.

### Finding 2. The US purse seine decline is real but overstated, and arrivals are undercounted

**Where:** `r/functions_q2.R:52-55` (an arrival needs detected fishing), `report/fleet_trends.qmd:11,21`,
`report/pago_pago.qmd:23,31,71`, `report/other_ports.qmd:31,35,61-64`, `report/index.qmd:23,25`,
`report/data.qmd:118`.

**What is wrong.** When a trip has almost no AIS positions it shows no fishing, and the rule then drops the trip. Lost
coverage becomes lost arrivals and lost vessels.

| US purse seiners | 2018 | 2025 | Change |
|---|---|---|---|
| Fishing hours | 39,697 | 1,820 | -95% |
| Fishing hours scaled by observed time | about 58,600 | about 9,400 | about -84% |
| Trips of more than 5 days | 181 | 50 | -72% |
| Days at sea on those trips | 6,294 | 2,368 | -62% |
| Vessels with trips | 29 | 12 | -59% |
| Vessels with detected fishing | 27 | 8 | -70% |
| Median trip coverage | 0.998 | 0.058 | |

Arrivals at Pago Pago (moves within the harbor excluded):

| US purse seiners | 2018 | 2020 | 2022 | 2023 | 2024 | 2025 | 2026 (9 months) |
|---|---|---|---|---|---|---|---|
| All port visits | 57 | 50 | 35 | 49 | 27 | 15 | 12 |
| With detected fishing (as reported) | 49 | 46 | 26 | 34 | 9 | 4 | 3 |
| Vessels, all visits | | | | 11 | 10 | 9 | 7 |
| Vessels as reported | | | | | 5 | 3 | 3 |
| Median coverage | 0.89 | 0.83 | 0.66 | 0.58 | 0.10 | 0.12 | 0.04 |

The text says 3 US purse seiners arrived in 2025 and in 2026. The port visits show 9 and 7. The text says no non-US
purse seiner arrived from a fishing trip in those years. There was one visit in each, with coverage of 0.10 and 0.02.

Official sources agree on a strong but smaller decline: 15 large US purse seiners fished north of the equator in 2025,
against a five-year average of 22 [2].

**The report does not tell the reader.** `data.qmd:118` says coverage was checked "to distinguish real declines from
gaps in the data", but not that coverage fell to nearly zero. The figure and paragraph were removed after
`notes/2026-12-17-pago-pago-coverage-check.md`. That note's own result (vessels "go dark within a day of leaving Pago
Pago and reappear weeks later still inside the area") is a reason to keep the caveat, not to drop it.

**A second effect: "did not divert their operations to other ports".** Counting all trips of more than 5 days, arrivals
in Latin America went from 8% (2015-2019) to 21% (2020-2023) and 30% (2024-2026) of the US fleet's arrivals. In number
they stayed at roughly 13 to 18 a year while the rest fell. In 2024-2026, about three quarters of them (34 of 45) had
no detected fishing in the study area, so the report barely shows them. The SAFE report also describes American Samoa purse
seiners moving effort to French Polynesia, with some unloading in South America [1].

**What holds.** Pago Pago's share of arrivals: 27%, 47% and 31% as reported, and 25%, 44% and 34% with all trips of
more than 5 days.

**Suggested fix.** Count port visits of trips above a minimum length (for example 5 days) for arrival and vessel
trends, and keep the "with apparent fishing" rule for where they fished. Restore the coverage figure. Reword the
diversion claim, or limit it to ports in the western Pacific.

### Finding 3. The "general contraction" of the purse seine fleets is not supported

**Where:** `report/index.qmd:23,25,30`, `report/pago_pago.qmd:31,71`, `report/fleet_trends.qmd:21,31`,
`report/other_ports.qmd:61-64`.

**What is wrong.** This is the main explanation the report gives for fewer purse seine arrivals at Pago Pago. It rests
on non-US purse seine hours falling 80% in the US grounds (221,000 to 45,000 hours, 2018 to 2025). Across the
Convention Area our data show -63%, from 302,900 to 113,300 hours.

Official figures show nothing close to that:
- Vessels went from 308 (2015) to 270 (2023), and purse seine catch fell 12% between 2019 and 2023 (SAFE report citing
  WCPFC paper SC20-GN-WP-01 [1]).
- Fishing days in 2024 were about 53,300, up 2%, and described as steady. This comes from search excerpts of SPC and
  WCPFC documents that refused direct download, so check it before citing it.

A fall of 60 to 80% in hours with a stable fleet and stable fishing days points to AIS coverage or to the v5 fishing
model, not to contraction. Among non-US purse seine trips to Pago Pago, the only ones whose coverage we hold, median
coverage went from 0.99-1.00 (to 2020) to 0.21-0.57 (2021-2024).

**Consequence.** If the wider fleet is stable, the US decline is specific to the US fleet. That fits the report's
conclusion on the monuments just as well, but the explanation given is wrong.

**Suggested fix.** Replace "general contraction of the purse seine fleets" with "a decline of the US purse seine
fleet" and cite official fleet figures. Remove the comparison with non-US hours, or keep it with coverage by year.

### Finding 4. Encounters cannot show whether purse seine catch was diverted

**Where:** `report/other_ports.qmd:47,61-64`, `report/index.qmd:26`, `sql/pihcmnm_encounters.sql`.

**What is wrong.** The report concludes that "little of the US purse seiners' catch is likely to have been diverted by
carriers", with an upper bound of 2%. GFW encounters leave out anything within 10 km of a port, as `data.qmd:122`
says. WCPFC rules prohibit purse seiners from transshipping at sea, with few exemptions (Convention Article 29(5);
CMM 2009-06, paragraph 25 [3]). Their transfers therefore normally take place in port, where this dataset cannot see
them.

Between 53 and 73% of the fleet's arrivals were at ports other than Pago Pago, led in 2015-2019 by Majuro (31%) and
Pohnpei (23%). Catch moved to carriers there would not appear at all. The 2% bounds encounters at sea only.

Encounters after 2021 (0, 2, 0, 0, 0) say little either way, because coverage was so low.

**Suggested fix.** Limit the statement to transshipment at sea, say that transfers in port are not visible and are the
usual practice for purse seiners, and remove "diverted almost none of their catch". The longline results are not
affected by the rule, although they are also a minimum.

### Finding 5. The 2025 reopening: AIS saw 11 vessels, and the cited NOAA report lists 20 permits

**Where:** `report/_reopening.qmd:19,29,31,57`, `report/index.qmd:15-16`.

**What is wrong.** The report compares its 15 trips up to June 30 with NOAA's 20. The same NOAA document [4] also lists
20 permits, 87 sets and 276,282 hooks. The text leaves these out, although they bear on two headline statements:

- **"11 US drifting longliners"** may be close to half of the vessels that took part. If each permit is one vessel, 20
  vessels fished there by June 30. AIS shows 4 vessels with two trips by that date, so "permits" may instead be
  counted per trip. Only PIFSC can say.
- **"Interest faded after two weeks".** At least 5 trips are missing from AIS and their dates are unknown. If they were
  in June, the pattern weakens.

At 6.0 to 7.6 hours per 1,000 hooks (2017-2019, when coverage was good), 276,282 hooks would be about 1,660 to 2,100
hours. AIS shows 1,011 hours over the same dates, about 50 to 60%.

Among the 489 Honolulu trips that overlap the reopening, median coverage was 0.20 and 48% show no detected fishing. So
"of the 105 US drifting longliners that fished" also undercounts a fleet of about 150.

**What holds.** All the figures reproduce (1,139.7 hours, 11 vessels, 19 trips, 646 hours in the first wave). The 2.6%
share also looks right: 276,282 hooks against the fleet's 2024 rate gives about 2.3%.

**Suggested fix.** Add the permits, sets and hooks to `_reopening.qmd:57`. Say "at least 11 vessels" in the text and in
`index.qmd:15`. Soften "interest faded" until PIFSC provides trips by date to August 8. The "lower bound" sentence is
right and belongs in the main findings too.

**Update (2026-12-22): a second NOAA report gives the full reopening.** Ahrens 2026 (DR-26-09, page 2, cited in the
report as `NOAA2026spillover`) says that "the reopening in 2025 resulted in 23 permitholder making 132 sets within
50-200 nm of Johnston Atoll", from deep-set logbooks to August 8, 2025.

- AIS shows 11 vessels, so it probably missed about half of the boats (23 permit holders, about one boat each).
- Neither NOAA report gives sets by date, so they cannot confirm or reject "interest faded after two weeks". That
  finding rests on AIS alone, which missed part of the fishing.

### Finding 6. Some "US drifting longliners" are trollers and pole-and-line vessels

**Where:** `sql/pihcmnm_ais_messages.sql:95-117` (class), `r/functions_report.R:1086-1100` (the box, with a comment that
says so), `report/_overview.qmd:31`, `report/appendix_units.qmd:96-102`, `report/data.qmd:126`,
`report/fleet_trends.qmd:11,21`.

**What is wrong.** 13 vessels that fish east of New Zealand are listed in GFW's own identity records as trollers or
pole-and-line vessels (one as set longliner). The code comment knows this. The report calls them longliners and says
their grounds were excluded because they are "not relevant to the monuments".

| US longliners with apparent fishing | 2017 | 2019 | 2021 | 2023 | 2025 |
|---|---|---|---|---|---|
| As reported | 142 | 161 | 157 | 149 | 138 |
| Without the 13 | 131 | 149 | 145 | 142 | 137 |

About half of the fall from 161 to 138 vessels (11 of 23) is these vessels. In hours they matter less: fishing south
of 30°S is 3.3% of US longline hours.

The report also does not say that the longline grounds are limited to a box (160°E-150°W, 25°S-45°N). "Over 99% of the
US longline fishing hours" is 99% of the hours in that box. The box holds 96.6% of the total, so the share is about
96%.

**Suggested fix.** Exclude these vessels by registry gear, or say what they are and give the count without them.
Describe the box in `data.qmd:126` and correct the 99%.

### Finding 7. Part of the closed-area fishing hours comes from long gaps between positions

**Where:** `sql/monument_fishing.sql:79`, `report/_closed_areas.qmd:9-20,28-42,82-92`, `report/index.qmd:19`.

**What is wrong.** Each position counts for the time since the previous one, with no upper limit. A single fishing
position after a long silence can add many hours. Transits drop gaps above 12 hours and fishing does not. Of the
1,026.7 hours:

| Positions with a gap longer than | Positions | Hours | Share |
|---|---|---|---|
| 1 hour | 139 | 369 | 36% |
| 3 hours | 27 | 185 | 18% |
| 6 hours | 10 | 123 | 12% |
| 12 hours | 4 | 79 | 8% |

The four positions above 12 hours all belong to one vessel (368003650, January 2021), whose 84-hour case is almost all
gap time. About 78 hours come from positions whose previous position was outside the area.

`data.qmd:131` explains the principle well, but not how much it matters here, where cases are few and sensitive.

**What holds.** The finding itself: 48 vessels and 61 trips, with a small share near the boundary. The share of hours
at clearly fishing speeds is similar in legal fishing (60% at Johnston during the reopening, 74% in Papahānaumokuākea
before the closure) and in the closed areas (64%). This argues against misclassified transit, and the report could
use it.

**Suggested fix.** Report the total with and without gaps above 12 hours (1,027 and about 947 hours), and flag or
footnote the 84-hour case. Note that lost coverage works the other way, so the true figure may be higher.

### Finding 8. The model performance figures could not be verified and may not apply to v5

**Where:** `report/data.qmd:33,132`, `report/_closed_areas.qmd:50-53`.

F1-scores of 0.93 and 0.79 are attributed to Kroodsma et al. 2018. The main text of that paper only says accuracy
above 90% and refers to its supplement, which I did not have. Those scores would in any case describe the 2018 model,
not the v5 one used here. GFW's public model page gives a range of 0.78 to 0.94 with no value by gear [6], and its v5
release page gives none [5].

**Suggested fix.** Check the supplement (Table S3). Say that the scores are for the 2018 model, or ask GFW for v5
values by gear.

### Finding 9. Three filters that remove vessels are not disclosed or quantified

**Where:** `sql/pihcmnm_ais_messages.sql:78-81` and `:95-117`, `report/data.qmd:35`.

- **Engine power and design speed.** Vessels without both are dropped. The speed filter needs design speed. Engine
  power is carried through the tables but no result uses it: the filter comes from the fuel and emissions projects.
- **Noisy vessels.** One noisy year drops the vessel for all years.
- **Class by year.** A vessel counts only in years when GFW gives it one of the four classes. GFW gives a generic or
  "insufficient data" class when a vessel has few positions, so poor reception also removes vessels, more in later
  years. This makes finding 1 worse.

How many vessels each filter drops is unknown without BigQuery. The effect could be larger for non-US fleets, which
have less complete records, and would then bias the US and non-US comparisons.

**Suggested fix.** Quantify by fleet and year. Drop the engine power condition unless it is needed. Add a sentence to
`data.qmd:35`.

**Update, 2026-12-22.** The identity filter was already in `data.qmd:35`, and the other two are there now. The class filter does
not affect the US decline: it leaves out 44 of 2,101 US vessel-years (2%), and no US vessel in 2025, so it does not make
finding 1 worse. See section 7.4b of `2026-12-22-ais-coverage-decline.md`. Still unknown: the engine power and design speed
filter, and all filters for non-US vessels.

### Finding 10. The boundary gradient is robust, but "14 times" hides large differences between monuments

**Where:** `report/_boundaries.qmd:21-26,51-58`, `report/index.qmd:18`.

The figure reproduces: 0.79, 4.33 and 10.9 hours per 1,000 km² per year at 0-10, 10-25 and 25-50 km. The gradient is
a comparison within the same years, so coverage loss does not explain it. Three things weaken the single number:

- Rose Atoll supplies 41% of the hours in the outer ring. By monument, the ratio of outer to inner ring is about 10 at
  Johnston, 10 at Papahānaumokuākea and 36 at Rose Atoll.
- Some rings lie partly in foreign waters, where US vessels need access: 36 to 48% at Jarvis, about 21% at Wake, 5 to
  15% at Kingman and Palmyra.
- The rings include months when the area next to them was open (Papahānaumokuākea to August 2016, Johnston from April to
  August 2025).

The text already says that longliners may keep a margin because gear drifts. That is the strongest competing
explanation, and it is missing from `index.qmd:18`.

**Suggested fix.** Give the ratio by monument (about 10 to 36). Add the gear-margin reason to the main findings.

### Finding 11. Minor points

- **Trip length limit.** `_targets_01_data_pull.R:67` allows 1,095 days, as ocean-ghg does. That suits all vessel types
  together, but for these fleets 24 US trips exceed a year (58 with all flags), including purse seine trips to Pago Pago of 616 and 384
  days. These are almost certainly missed port visits. Flag them, or use a shorter limit for fishing vessels.
- **MMSIs as vessels.** 20 ship names appear under two or more MMSIs, so counts over the whole period may be up to about
  20 too high (225 longliners). Annual counts are less exposed.
  *Update, 2026-12-22:* by US registration number, the 223 MMSIs of US longliners with fishing are 202 to 205 boats, and yearly
  counts are at most 4 too high (`analysis/decline_check/step11_same_boat.R`). To discuss: `todo-january-2027.md`.
- **Guam, CNMI and Alaska.** The downloads show no US fishing in these EEZs, so counting them as US waters would not
  change any US figure. `data.qmd:72` and `appendix_units.qmd:58` could mention Alaska. For non-US fleets they are
  still inside "other countries' EEZs".
- **`index.qmd:15`.** The 2.6% uses all US fishing hours, not only longline. The difference is about 16 purse seine
  hours, so the figure does not change.
- **Resumed builds.** `r/functions.R:152-166` treats a chunk as done if any of its days has data, so an interrupted
  build could leave part of a chunk empty. I saw no sign that it happened.

### Known issues you listed

| Issue | Assessment |
|---|---|
| REGION-OTHER float residues | No effect on any reported number |
| Identity ties | Names and callsigns only, as you thought. The class ties (62 vessel-years, none US, 6,814 hours) are also small |
| GFW reprocessing with frozen inputs | Acceptable. State the extraction date in the report |
| Appendix E.4 against Chapter 2 | Fixed: both now say 45% and 59% |
| Chapter 3 chaining rule | Removed in `afea98b`. Nothing left to assess |

---

## 3. Verdict by report question

Numbering as in the request. The current report groups them under four questions.

| Question | Data and method | Caveat to add |
|---|---|---|
| **1. How much do US fleets fish in and around the monuments?** (`_overview.qmd`) | **Fit** for shares by area. Hours are a minimum, more so after 2021 | Coverage fell over the period, so totals give more weight to earlier years. Some of these longliners are trollers (finding 6) |
| **2. What happened during the 2025 reopening?** (`_reopening.qmd`) | **Fit as a minimum.** The small share of effort (2.6%) is well supported. The number of vessels and the "faded interest" pattern are less certain | The 20 permits, 87 sets and 276,282 hooks reported by NOAA. AIS probably saw 50 to 60% of the fishing |
| **3. Where do Hawaiʻi longliners fish relative to Papahānaumokuākea?** (`_papahanaumokuakea.qmd`) | **Fit.** Compares shares before and after, not totals. Line 28 repeats the trend of finding 1 | Coverage was also incomplete after 2021, not only before 2017 |
| **4. Do US fleets fish at the edge of the monuments?** (`_boundaries.qmd`) | **Fit.** The best-supported result in the report | Ratio by monument, rings in foreign waters, and the gear margin in the main findings |
| **5. Is there apparent fishing inside while closed?** (`_closed_areas.qmd`) | **Fit** to say that it occurs and where. Hours are approximate | Hours that come from long gaps. Coverage loss may hide other cases |
| **6. How have the US fleets changed, did others take their grounds?** (`fleet_trends.qmd`) | **Not fit as written.** Fishing hours cannot be compared across years. "No take-over" may be true but the AIS decline of the other fleets does not show it | Coverage by year and fleet. Official effort and vessel numbers |
| **7. Which vessels bring fish to Pago Pago, where did they fish before?** (`pago_pago.qmd`) | **Fit** for longliners, including the trend (coverage of 0.88 or more for both groups), and for where vessels fished. **Not fit** for the purse seine trend after 2020 | Purse seine arrivals with all port visits. Coverage by year. Where purse seiners fished after 2023 rests on very few positions |
| **8. Which other ports does the US purse seine fleet use, where does it meet carriers?** (`other_ports.qmd`) | **Fit** for the ranking of ports and Pago Pago's share. **Not fit** to rule out a move to other ports, or to say how much catch carriers took | Transfers in port are not visible. Latin American arrivals mostly show no detected fishing |

**General caveat for `data.qmd:130`.** The current bullet says reception "varies across space and time". It should say
that coverage of the US fleets fell sharply over the study period, with figures, and that later years are therefore
undercounted.

---

## 4. Differences from the reference repositories and GFW guidance

| Topic | Here | Reference | My view |
|---|---|---|---|
| Trends from AIS effort | Fishing hours compared across years | GFW warns that changes over time may reflect AIS use or reception, and asks users to contact them for long-term trends. Its v5 page says aggregate effort trends down since 2015 [5, 6] | The most important difference. Follow GFW |
| Gap limit on fishing hours | None. Transits drop gaps above 12 h | ocean-ghg has none either | Fine for fleet totals. Add a sensitivity test for closed areas |
| Engine power filter | Required | Required in `highseas_fe_chris` and ocean-ghg, which compute energy use | Not needed here |
| Noisy vessels | GFW's `noisy_vessel` (24 h of overlap in a year) | ocean-ghg drops any overlap under several names | Either is acceptable. Ours keeps more vessels |
| Gear class | `prod_geartype`, by year | `highseas_fe_chris` uses `rf_atomic_class` | Ours matches GFW products, but loses vessels in years with few positions. The project notes mention about 66 US vessels classed as longliners by the other field |
| Trip length | Up to 1,095 days | Same in ocean-ghg | Too long for these fleets. Flag trips over a year |
| Voyage confidence | 3 or higher | Same | Good |
| Segment filter | `good_seg` plus the non-overlapping start time | Same in ocean-ghg (`origin/main`; older checkouts drop overlapping segment-days). GFW's internal wiki, from before v5, gives `good_seg AND NOT overlapping_and_short` | Right choice for v5. Test it on these fleets by year, and check for segments where the field is empty |
| Coverage measure | Sum of hours over trip duration | GFW's wiki uses one-hour blocks with a position | Similar. Ours also counts time outside the Convention Area as missing |
| Encounters | GFW's published definition | Same. The wiki notes that encounters near the UTC day boundary could be missed; the state in v5 is unknown | Fine. State that they are a minimum |

---

## 5. Open questions, and what would settle them

1. **Where are the longline and purse seine positions lost?** Take a sample of trips with long gaps (2018-2019 and
   2023-2025) and compare the raw GFW messages with ours. If the messages exist, check which filter removes them,
   starting with the segment filter. If they do not, the signal was off or not received. This is Step 2 of `notes/2026-12-17-pago-pago-coverage-check.md`,
   extended to Honolulu longliners. **It is the most useful single check**, because a filter problem could be fixed.
2. **How does coverage change for the non-US fleets?** One query on `emlab-gcp.pihc_mnm.trips` gives coverage, trips and
   vessels by flag group, gear and year. It settles finding 3 and the "no take-over" statement.
3. **What does GFW know about reception for these fleets since 2020?** Ask GFW directly.
4. **How many vessels does each filter drop?** Count vessel-years by fleet that lack engine power or design speed, are
   noisy, or are classed as generic fishing or insufficient data in some years.
5. **How were the Johnston sets spread over the reopening?** Ask PIFSC for logbook sets and vessels by week from April 25
   to August 8, 2025. The 23 permit holders and 132 sets are totals (see the update in finding 5).
6. **Are the F1-scores right?** Read Table S3 of Kroodsma et al. 2018.
7. **Where do US purse seiners transfer their catch?** WCPFC or national transshipment reports for Majuro, Pohnpei and
   Pago Pago.
8. **Are there other longline closures next to the boundary rings?** I did not check. The main Hawaiian Islands longline
   prohibited area and the American Samoa large-vessel area are the ones to look at.
9. **Is the positions table complete?** Confirm its row count (the notes give 950,880,622).

---

## Sources

1. WPRFMC, [Pelagic SAFE Report 2024](https://www.wpcouncil.org/wp-content/uploads/2026/01/Pelagic-FEP-SAFE-Report-2024-Final_v2.5.pdf), Tables 40, 42, A-88 and A-89.
2. [US national report to ISC26](https://www.isc.fra.go.jp/pdf/ISC26/ISC26_PLENARY_09_National_Report_of_USA.pdf).
3. WCPFC, [CMM 2009-06 on transshipment](https://www.iss-foundation.org/wp-content/rfmo-uploads/WCPFC-CMM-2009-06.pdf).
4. PIFSC, [catch and effort inside the PIHMNM, July 2, 2025](https://repository.library.noaa.gov/view/noaa/71566), cited in the report as `PIFSC2025`.
5. GFW, [version 5 data pipeline release](https://globalfishingwatch.org/platform-update/version-5-data-pipeline-release/).
6. GFW, [detailed apparent fishing activity](https://globalfishingwatch.org/detailed-apparent-fishing-activity/).

GFW's internal BigQuery wiki (version of April 2025) was used for the Coverage, Encounters and Vessel info pages. It is
private, so it is cited here by page name only.
