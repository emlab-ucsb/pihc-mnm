# To-do for January 2027

Remaining points from the data assessment ([2026-12-16-v2-data-assessment.md](2026-12-16-v2-data-assessment.md)). The
new section on the AIS coverage decline has its own note:
[2026-12-22-ais-coverage-decline.md](2026-12-22-ais-coverage-decline.md).

## To discuss

- [ ] **Exclude the vessels fishing east of New Zealand from the whole analysis?** (finding 6)
  - GFW's model classifies them as drifting longliners, but registries list 12 of the 17 vessel IDs (11 boats) as
    trollers or pole-and-line vessels. Appendix A.3 now says so (commit `0a395bb`), but they still count in the US
    totals.
  - Effect of excluding the 12 (US longliners, Convention Area):

    | | As reported | Without the 12 |
    |---|---|---|
    | Vessels fishing in 2019 | 161 | 150 |
    | Vessels fishing in 2025 | 138 | 137 |
    | Fishing hours, January 2015 - September 2026 | 2,598,653 | 2,518,465 (-3.1%) |
    | Change in fishing hours, 2019 to 2025 | -46% | -45% |
    | Share of hours on the high seas | 61.2% | 60.0% |
    | Share of hours in the Hawaiʻi EEZ | 27.6% | 28.5% |
    | Share of hours in the American Samoa EEZ | 10.9% | 11.3% |

  - They explain 10 of the 23 longliners "lost" between 2019 and 2025. Nothing changes for the monuments (0 hours).
  - Options: (a) exclude the 12; (b) keep them and give the vessel count without them in the overview; (c) leave the
    report as it is, with the A.3 paragraph only.
  - If they are excluded, decide on the other five: one set longliner (367512190), one drifting longliner (367140060),
    and three IDs listed as both longliners and trollers (368059350, 368090670, 369061000). These three have about
    30,000 fishing hours in the American Samoa EEZ, so excluding them would change the American Samoa results.
  - If they are excluded, use the same registry rule for non-US longliners, or explain why not. Only 54% of those match
    their registry gear.

- [ ] **New appendix with all the trips of the US fleets?** Describe every trip, whether or not fishing was detected and
  whether or not it was in the study area. The report only counts trips with apparent fishing in the study area.
  - Why: it would show what the current rule leaves out. Example: 47 US purse seine arrivals in Latin America in 2024-2026,
    of which the report counts about 11.
  - Possible content, by fleet and year: number of trips and vessels, departure and arrival ports, trip length, AIS coverage,
    and trips split into fishing detected in the study area, seen there without fishing, and never seen there.
  - Data: `data/bq/trips.csv.gz` already has all these trips, with ports, length and coverage. It has no fishing or
    positions outside the study area, so showing where those trips fished needs BigQuery (dry run first).
  - Decide: purse seiners only or both gears, whether to include non-US vessels, and the minimum trip length (the checks
    used 5 days).
  - A trip never seen in the study area may have been elsewhere or may have had no AIS signal. The appendix must say so.
  - Related: the AIS coverage section ([2026-12-22-ais-coverage-decline.md](2026-12-22-ais-coverage-decline.md)).

- [ ] **Count boats instead of MMSIs?** (finding 11) Decide whether to recalculate and present the vessel counts by actual boat.
  The report counts each AIS identifier (MMSI) as one vessel, but some boats changed theirs over the years.
  - US longliners with fishing, 2015-2026: 223 MMSIs are between 202 and 205 boats, so the total is 8 to 9% too high.
  - Yearly counts hardly change, joining only the clear cases: 2018 159 to 155, 2019 161 to 158, 2021 157 to 154, 2025 no
    change. Fishing hours do not change at all.
  - How we know: 17 groups of MMSIs share the same US registration number and are never at sea at the same time. Example:
    Mighty Joe (985031), old MMSI last seen on August 13, 2017, new one first seen on August 22, 2017.
  - Doubtful, because both MMSIs were at sea at the same time: Sapphire III, Lady Ann Margaret and Kim Thu. Lady Christinna
    and Survivor are two different boats that used the same MMSI, one after the other.
  - 24 of the 223 MMSIs have no registry record, so they cannot be checked. Purse seiners and non-US vessels are not
    checked either. Counting boats for the US fleet only would make the comparison with other fleets uneven.
  - No BigQuery needed for the US longliners: the list of MMSIs per boat comes from `analysis/decline_check/step11_same_boat.R`.
  - Options: (a) recalculate the counts by boat; (b) keep MMSIs and add a sentence in the methods; (c) leave as it is.
  - If the vessels fishing east of New Zealand are excluded, decide both together: Nancy M is one of the boats with two MMSIs.

## Report fixes

- [ ] **"Over 99%" of longline hours in the US grounds** (finding 6, `report/fleet_trends.qmd:21`). **On hold** (2026-12-22):
  leave the text as it is, because we might recalculate everything without the vessels fishing east of New Zealand (see
  "To discuss").
  - The 99% leaves out the fishing east of New Zealand. With it, the share is about 96%.
  - If the vessels are excluded: recalculate the share, and check whether the box in `r/functions_report.R:1088`
    (160°E-150°W, 25°S-45°N) is still needed.
  - If they are kept: add "excluding the fishery east of New Zealand" to the sentence, and give the box limits in
    `report/data.qmd:126`.
- [x] **"Did not divert their operations to other ports"** (finding 2, `report/index.qmd:25`). Done 2026-12-22: the sentence
  now says "Among trips with apparent fishing in the study area". On those trips, arrivals in Latin America were 35 of 679
  (5%) in 2015-2019, 36 of 262 (14%) in 2020-2023 and 11 of 51 (22%) in 2024-2026: a larger share, but fewer arrivals.
  The 30% in finding 2 counts all trips of more than 5 days. In 2024-2026, 22 of those 47 arrivals had no position in the
  study area, so many were probably fishing in the eastern Pacific.
- [x] **Closed-area hours** (finding 7, `report/_closed_areas.qmd`). Done 2026-12-22, no footnote needed. 79 of the 1,027
  hours come from four positions of one longliner after gaps of 16 to 22 hours, but the conservative estimate already drops
  positions after gaps over 12 hours. The text now says so.
- [x] **"14 times less" at the boundaries** (finding 10, `report/_boundaries.qmd:24`). Done 2026-12-22: the text now gives
  the contrast by monument. The main findings only add "on average" (user decision). US longline
  hours per 1,000 km² per year, 2016-2026, at 0-10 km and 25-50 km: Rose Atoll 2.1 and 75.6 (36 times), Johnston 2.1 and
  20.0 (10 times), Papahānaumokuākea 0.9 and 9.1 (10 times).

## To check

- [ ] **F1-scores of 0.93 and 0.79** (finding 8, `report/data.qmd:33` and `:132`, `report/_closed_areas.qmd:52`).
  **Pending: GFW should give us a reference in January** for the performance of the v5 model.
  - GFW shared the v5 scores by gear internally. They are not published, so do not put them in the report, `docs/` or this
    repository until GFW says how to cite them.
  - The report now cites the 2018 paper, which describes the older model. The v5 scores are lower for both gears, so the
    text overstates the performance of the model we used.
  - When the reference arrives: replace the scores in the three places. Use the tuna purse seine score, not the one for
    other purse seines.
  - Then check whether "robust measure" in `report/_closed_areas.qmd:86` still holds for the 66 purse seine hours around
    Jarvis, because v5 is less precise for tuna purse seines than for longlines.
  - If there is no reference by the time the report is final: remove the numbers and say that v5 scores by gear are not
    published yet.
- [ ] **Vessel filters** (finding 9, `report/data.qmd:35`).
  - Done 2026-12-22: the methods now mention all the filters. The gear class by year does not explain the US decline (0 to 5
    longliners left out a year since 2017, none in 2025; section 7.4b of the coverage note).
  - Still to check with BigQuery (vessel table only, dry run first): how many vessels are dropped for having no engine power
    or design speed, US and non-US, and how many non-US vessels lose their class each year. It matters most for the
    decline of non-US longliners in the US grounds.
  - Before any rebuild of the positions table: GFW's vessel table now has 368059350 (Lady Christinna / Survivor) as "fishing",
    not drifting longliner. A rebuild would drop it, and with it 5.4% of the US longline hours in the American Samoa EEZ.
    Decide whether to keep it by hand.
