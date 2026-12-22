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

## Report fixes

- [ ] **"Over 99%" of longline hours in the US grounds** (finding 6, `report/fleet_trends.qmd:21`). It is about 96% of
  all US longline hours. The 99% only counts hours inside a box (160°E-150°W, 25°S-45°N) that the report does not
  mention. Correct the number and describe the box in `report/data.qmd:126`.
- [ ] **"Did not divert their operations to other ports"** (finding 2, `report/index.qmd:25`). Latin American ports went
  from 8% (2015-2019) to 30% (2024-2026) of US purse seine arrivals, counting all trips of more than 5 days. Their number
  stayed at about 13 to 18 a year while the rest fell. Soften the sentence, or limit it to the western Pacific.
- [ ] **Closed-area hours** (finding 7, `report/_closed_areas.qmd:11`, `report/index.qmd:19`). 79 of the 1,027 hours come
  from four long gaps (over 12 hours) of one vessel. Add a footnote.
- [ ] **"14 times less" at the boundaries** (finding 10, `report/index.qmd:18`). Correct overall, but it varies from about
  10 to 36 by monument. Optional.

## To check

- [ ] **F1-scores of 0.93 and 0.79** (finding 8, `report/data.qmd:33` and `:132`). Not verified, and they would describe
  the 2018 model, not v5. Check the supplement of Kroodsma et al. 2018, then say which model they refer to.
- [ ] **Vessel filters** (finding 9, `report/data.qmd:35`). The methods do not explain the filters on engine power and
  design speed, noisy vessels, and class by year. How many vessels they drop is unknown and needs BigQuery (dry run first).
