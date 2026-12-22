# How much of the fleet decline is real, and why AIS coverage fell

Working note for a new report section, planned for January 2027. Exploratory analysis of 2026-12-22. Nothing here is in
the report yet. It follows findings 1 to 3 of `notes/2026-12-16-v2-data-assessment.md`.

Scripts are in `analysis/decline_check/`, results in its `out/` folder.

---

## 1. Summary

1. **AIS sees much less of three fleets than it used to.** Share of trip time with positions in our data: US longline 74%
   (2019) to 41% (2025), US purse seine 80% (2018) to 9% (2025), non-US purse seine 71% (2018) to 26% (2025). Non-US
   longliners did not change: 71% (2019) to 69% (2025).
2. **This makes fishing hours fall even when fishing does not.** Hours are only counted while a vessel is seen.
3. **How much of each decline is real:**
   - US longline: little. Trips, vessels and logbook hooks are about flat.
   - US purse seine: large and real, but overstated by the hours.
   - Non-US purse seine: partly. Trips fell, but vessels hardly did.
   - Non-US longline: real.
4. **Our pipeline did not cause it.** GFW has no track for the missing time. Our filters remove less than 0.5%.
5. **AIS being switched off is the most likely explanation for US longliners, but it is not proven.** GFW classifies
   about a third of their missing time in 2025 as likely disabling. The rest is unexplained.
6. **The results on where US longliners fish hold.** Tested: signal is not lost more often near the monuments, and well-seen
   trips fish in about the same areas as the others (section 8.2). Hours inside closed areas are a minimum.

---

## 2. Terms and methods

| Term | Meaning |
|---|---|
| Trip | GFW voyage between two port visits, from our `trips` table. Here only trips longer than 5 days |
| Coverage | Hours of our AIS positions inside the Convention Area / trip duration |
| Coverage (time) | Total covered hours / total trip hours of the fleet that year. Long trips weigh more |
| Coverage (median trip) | Coverage of the middle trip. Falls faster, because trips are either well seen or hardly seen |
| Adjusted fishing hours | Fishing hours / coverage. Assumes vessels fish at the same rate when not seen |
| Missing time | Trip time without positions in our data |
| No GFW track | Trip time in which GFW has no AIS segment for the vessel. GFW ends a segment after 24 hours of silence, so this is silence of more than a day |
| Well-covered trip | Coverage of 0.8 or more |

**Two trip samples are used, so some percentages differ slightly:**
- **Sample A** (sections 3, 6, 7 and 8): both ports between 130°E and 150°W, and at least one position. This leaves out
  trips that look badly covered only because the vessel fished in another ocean. Year is the year of arrival.
- **Sample B** (section 5, US fleets): all US trips. This is why US longline coverage in 2025 is 41% in A and 39% in B.

2026 covers January to September only. 2016 is incomplete for US longliners, because the AIS requirement started in March.

---

## 3. Coverage and fishing by fleet (sample A)

### US longline

| Year | Trips | Vessels | Days at sea | Coverage (time) | Coverage (median trip) | Trips with no fishing seen | Fishing hours | Fishing hours, adjusted |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 2016 | 508 | 96 | 12,027 | 0.72 | 1.00 | 0.18 | 125,652 | 174,900 |
| 2017 | 1,186 | 133 | 28,784 | 0.66 | 1.00 | 0.20 | 271,593 | 409,800 |
| 2018 | 1,360 | 146 | 31,868 | 0.69 | 1.00 | 0.14 | 296,768 | 432,200 |
| 2019 | 1,543 | 154 | 32,824 | 0.74 | 1.00 | 0.12 | 324,707 | 437,600 |
| 2020 | 1,460 | 150 | 31,118 | 0.67 | 1.00 | 0.18 | 272,366 | 405,600 |
| 2021 | 1,487 | 147 | 32,936 | 0.60 | 0.91 | 0.21 | 263,950 | 439,600 |
| 2022 | 1,385 | 155 | 33,474 | 0.54 | 0.70 | 0.25 | 228,218 | 425,200 |
| 2023 | 1,468 | 149 | 34,996 | 0.51 | 0.57 | 0.29 | 222,628 | 433,700 |
| 2024 | 1,476 | 151 | 33,074 | 0.48 | 0.40 | 0.33 | 192,313 | 404,200 |
| 2025 | 1,499 | 150 | 34,113 | 0.41 | 0.25 | 0.41 | 169,267 | 417,900 |
| 2026 | 1,137 | 148 | 27,554 | 0.40 | 0.24 | 0.43 | 126,326 | 319,600 |

From 2019 to 2025: trips -3%, days at sea +4%, fishing hours -48%, adjusted hours -5%.

### Non-US longline

| Year | Trips | Vessels | Days at sea | Coverage (time) | Coverage (median trip) | Trips with no fishing seen | Fishing hours | Fishing hours, adjusted |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 2016 | 3,814 | 609 | 146,908 | 0.69 | 0.91 | 0.12 | 1,629,649 | 2,375,000 |
| 2017 | 4,642 | 661 | 162,640 | 0.65 | 0.89 | 0.16 | 1,683,159 | 2,585,300 |
| 2018 | 5,075 | 711 | 177,325 | 0.70 | 0.93 | 0.13 | 1,971,498 | 2,800,300 |
| 2019 | 5,324 | 753 | 177,017 | 0.71 | 0.93 | 0.16 | 1,973,999 | 2,777,100 |
| 2020 | 4,986 | 677 | 161,265 | 0.73 | 0.94 | 0.11 | 1,774,073 | 2,421,900 |
| 2021 | 4,611 | 627 | 137,139 | 0.70 | 0.95 | 0.10 | 1,407,224 | 2,007,400 |
| 2022 | 4,627 | 607 | 139,200 | 0.68 | 0.97 | 0.05 | 1,375,910 | 2,027,900 |
| 2023 | 4,866 | 640 | 156,482 | 0.70 | 0.99 | 0.06 | 1,580,501 | 2,265,700 |
| 2024 | 4,556 | 587 | 131,528 | 0.69 | 0.97 | 0.06 | 1,310,891 | 1,901,900 |
| 2025 | 4,317 | 598 | 134,204 | 0.69 | 0.96 | 0.06 | 1,371,736 | 1,977,800 |
| 2026 | 3,293 | 513 | 109,422 | 0.58 | 0.84 | 0.09 | 930,596 | 1,610,000 |

From 2019 to 2025: trips -19%, vessels -21%, fishing hours -31%, adjusted hours -29%. Raw and adjusted agree, so the
decline is not a coverage effect.

### US purse seine

| Year | Trips | Vessels | Days at sea | Coverage (time) | Coverage (median trip) | Trips with no fishing seen | Fishing hours | Fishing hours, adjusted |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 2016 | 105 | 22 | 2,962 | 0.89 | 1.00 | 0.02 | 23,218 | 26,000 |
| 2017 | 122 | 22 | 4,718 | 0.81 | 1.00 | 0.01 | 34,687 | 43,100 |
| 2018 | 141 | 26 | 4,516 | 0.80 | 1.00 | 0.04 | 34,763 | 43,600 |
| 2019 | 103 | 23 | 3,849 | 0.68 | 1.00 | 0.04 | 25,953 | 38,300 |
| 2020 | 65 | 15 | 3,354 | 0.52 | 1.00 | 0.08 | 15,424 | 29,800 |
| 2021 | 25 | 11 | 1,140 | 0.72 | 0.92 | 0.00 | 7,518 | 10,500 |
| 2022 | 29 | 11 | 805 | 0.80 | 1.00 | 0.07 | 4,906 | 6,100 |
| 2023 | 62 | 13 | 2,000 | 0.56 | 0.73 | 0.27 | 9,329 | 16,600 |
| 2024 | 39 | 9 | 1,353 | 0.17 | 0.10 | 0.59 | 1,180 | 6,800 |
| 2025 | 17 | 8 | 1,190 | 0.09 | 0.08 | 0.71 | 517 | 5,700 |
| 2026 | 9 | 5 | 578 | 0.12 | 0.04 | 0.67 | 547 | 4,700 |

From 2018 to 2025: trips -88%, vessels -69%, fishing hours -99%, adjusted hours -87%. The adjustment is weak here: in
2025 only 9% of the time was seen. This sample leaves out trips to the Americas. With all trips of more than 5 days,
trips went from 181 to 50 (-72%).

### Non-US purse seine

| Year | Trips | Vessels | Days at sea | Coverage (time) | Coverage (median trip) | Trips with no fishing seen | Fishing hours | Fishing hours, adjusted |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 2016 | 1,202 | 168 | 34,840 | 0.85 | 1.00 | 0.04 | 257,039 | 302,000 |
| 2017 | 1,213 | 182 | 36,992 | 0.78 | 1.00 | 0.09 | 259,955 | 331,200 |
| 2018 | 1,294 | 178 | 37,439 | 0.71 | 1.00 | 0.11 | 241,028 | 340,300 |
| 2019 | 1,446 | 196 | 37,070 | 0.70 | 1.00 | 0.14 | 233,447 | 332,600 |
| 2020 | 951 | 185 | 33,047 | 0.66 | 0.92 | 0.09 | 186,279 | 281,900 |
| 2021 | 975 | 175 | 32,831 | 0.50 | 0.51 | 0.21 | 128,262 | 258,900 |
| 2022 | 981 | 175 | 31,251 | 0.36 | 0.27 | 0.37 | 78,920 | 219,700 |
| 2023 | 1,114 | 176 | 32,193 | 0.30 | 0.15 | 0.47 | 67,774 | 223,600 |
| 2024 | 1,131 | 176 | 31,066 | 0.29 | 0.14 | 0.49 | 62,421 | 214,600 |
| 2025 | 891 | 163 | 29,136 | 0.26 | 0.14 | 0.47 | 49,385 | 190,400 |
| 2026 | 826 | 180 | 28,136 | 0.28 | 0.14 | 0.43 | 59,449 | 213,500 |

From 2018 to 2025: trips -31%, vessels -8%, days at sea -22%, fishing hours -80%, adjusted hours -44%. The adjusted
figure is uncertain, because fishing per observed day also fell and only a quarter of the time was seen.

---

## 4. Independent evidence on the US fleets

### 4.1 Logbooks: Hawaiʻi longline effort did not fall

Hooks set inside the Hawaiʻi EEZ (WPRFMC SAFE Report 2024, Table A-89) against AIS fishing hours in the same EEZ, which
lies wholly inside the study area:

| Year | AIS fishing hours | Logbook hooks (millions) | AIS hours per 1,000 hooks |
|---|---|---|---|
| 2016 | 39,613 | 12.5 | 3.17 |
| 2017 | 77,634 | 13 | 5.97 |
| 2018 | 97,500 | 15.4 | 6.33 |
| 2019 | 86,815 | 14.3 | 6.07 |
| 2020 | 78,670 | 14.9 | 5.28 |
| 2021 | 102,587 | 23.8 | 4.31 |
| 2022 | 56,576 | 16.6 | 3.41 |
| 2023 | 48,439 | 14 | 3.46 |
| 2024 | 48,922 | 16.5 | 2.96 |

- From 2019 to 2024 hooks rose 15% and AIS hours fell 44%.
- Hours and hooks are different units. Only the change over time matters.
- Whole Hawaiʻi deep-set fishery (Tables A-88 and A-89): 149 vessels, 1,727 trips and 63.4 million hooks in 2019; 150
  vessels, 1,635 trips and 65.9 million hooks in 2024.
- The US report to ISC (2026) gives 149 longliners in 2025, against a five-year average of 148, with effort similar to
  previous years.
- The fleet did not move east out of the area: US longline tuna catch in the Eastern Pacific fell from 1,863 t (2020) to
  761 t (2024) (Table 42).

### 4.2 Trips that AIS sees well show no decline

Honolulu to Honolulu longline trips. Fishing hours are for well-covered trips only:

| Year | Trips | Vessels | Well-covered trips | Vessels with one | Median fishing hours | Mean fishing hours | Median days | Median days, all trips |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 2016 | 438 | 83 | 283 | 77 | 309.3 | 305.2 | 20.3 | 22.3 |
| 2017 | 1,078 | 118 | 677 | 111 | 304.7 | 291.7 | 19.8 | 21.3 |
| 2018 | 1,255 | 132 | 839 | 122 | 275.3 | 268.7 | 19.2 | 20.6 |
| 2019 | 1,443 | 138 | 981 | 125 | 265.2 | 263.5 | 19.7 | 20.5 |
| 2020 | 1,361 | 128 | 787 | 111 | 251.2 | 249.1 | 19.6 | 20.2 |
| 2021 | 1,407 | 135 | 740 | 114 | 266.1 | 258.5 | 19.4 | 20.2 |
| 2022 | 1,311 | 139 | 592 | 103 | 283.1 | 275.3 | 21.3 | 22.1 |
| 2023 | 1,401 | 142 | 590 | 106 | 287.2 | 274.9 | 21.7 | 23.0 |
| 2024 | 1,414 | 142 | 505 | 88 | 286.5 | 275.4 | 21.2 | 22.0 |
| 2025 | 1,458 | 144 | 405 | 84 | 284.8 | 276.9 | 21.7 | 22.7 |
| 2026 | 1,066 | 143 | 276 | 69 | 286.1 | 295.3 | 21.7 | 23.0 |

- Median fishing per well-covered trip stays between 251 and 309 hours, with no downward trend.
- Well-covered trips became rarer: 981 of 1,443 in 2019, 405 of 1,458 in 2025.
- Limit: well-covered trips may not represent the others.

### 4.3 US purse seine arrivals, counted two ways

The report counts only trips with detected fishing. When a trip is hardly seen, no fishing is detected and it is dropped.
Trips of more than 5 days:

| Year | All ports: trips | All ports: with fishing seen | Pago Pago: trips | Pago Pago: with fishing seen |
|---|---|---|---|---|
| 2015 | 143 | 135 | 37 | 35 |
| 2016 | 134 | 121 | 27 | 24 |
| 2017 | 162 | 135 | 38 | 37 |
| 2018 | 181 | 164 | 54 | 47 |
| 2019 | 131 | 115 | 35 | 32 |
| 2020 | 98 | 82 | 48 | 44 |
| 2021 | 75 | 53 | 21 | 16 |
| 2022 | 88 | 63 | 35 | 26 |
| 2023 | 85 | 57 | 48 | 34 |
| 2024 | 78 | 28 | 27 | 9 |
| 2025 | 50 | 17 | 13 | 4 |
| 2026 | 26 | 7 | 13 | 3 |

- The fall is real in both counts.
- Counting only trips with detected fishing makes it start earlier and look larger. At Pago Pago in 2025: 13 trips, 4 with
  fishing.
- Official figures: 15 large US purse seiners fished north of the equator in 2025, against a five-year average of 22 (US
  report to ISC, 2026).

### 4.4 Non-US purse seiners: official figures

SAFE Report 2024, citing WCPFC paper SC20-GN-WP-01: vessels from 308 (2015) to 270 (2023), and catch from 2,100,135 t
(2019) to 1,843,100 t (2023), -12%. This does not fit a fall of 80% in fishing hours. These totals include all flags.

---

## 5. Where the missing time comes from

Each trip was matched with GFW's v5 segments (`segs_activity`), which give the start and end of every continuous track and
the two fields our segment filters use. Shares of trip time:

### US longline (sample B)

| Year | Trips | No GFW track | Our filters | Other | In our data |
|---|---|---|---|---|---|
| 2016 | 573 | 0.18 | 0.00 | 0.22 | 0.60 |
| 2017 | 1,267 | 0.19 | 0.00 | 0.20 | 0.61 |
| 2018 | 1,495 | 0.20 | 0.00 | 0.19 | 0.61 |
| 2019 | 1,679 | 0.22 | 0.00 | 0.14 | 0.65 |
| 2020 | 1,562 | 0.29 | 0.00 | 0.11 | 0.60 |
| 2021 | 1,613 | 0.37 | 0.00 | 0.09 | 0.54 |
| 2022 | 1,512 | 0.44 | 0.00 | 0.08 | 0.48 |
| 2023 | 1,531 | 0.44 | 0.00 | 0.07 | 0.49 |
| 2024 | 1,503 | 0.50 | 0.00 | 0.03 | 0.47 |
| 2025 | 1,535 | 0.56 | 0.00 | 0.06 | 0.39 |
| 2026 | 1,165 | 0.55 | 0.00 | 0.06 | 0.39 |

### US purse seine (sample B)

| Year | Trips | No GFW track | Our filters | Other | In our data |
|---|---|---|---|---|---|
| 2016 | 134 | 0.18 | 0.00 | 0.05 | 0.77 |
| 2017 | 162 | 0.20 | 0.00 | 0.15 | 0.65 |
| 2018 | 181 | 0.22 | 0.00 | 0.10 | 0.68 |
| 2019 | 131 | 0.28 | 0.00 | 0.10 | 0.62 |
| 2020 | 98 | 0.33 | 0.00 | 0.23 | 0.43 |
| 2021 | 75 | 0.52 | 0.00 | 0.15 | 0.33 |
| 2022 | 88 | 0.38 | 0.00 | 0.16 | 0.45 |
| 2023 | 85 | 0.44 | 0.00 | 0.10 | 0.46 |
| 2024 | 78 | 0.72 | 0.00 | 0.12 | 0.16 |
| 2025 | 50 | 0.72 | 0.00 | 0.16 | 0.12 |
| 2026 | 26 | 0.77 | 0.00 | 0.10 | 0.12 |

### Non-US purse seine (sample A)

| Year | Trips | No GFW track | Our filters | Other | In our data |
| --- | --- | --- | --- | --- | --- |
| 2016 | 1,202 | 0.163 | 0.000 | -0.014 | 0.851 |
| 2017 | 1,213 | 0.216 | 0.000 | -0.001 | 0.785 |
| 2018 | 1,294 | 0.286 | 0.000 | 0.006 | 0.708 |
| 2019 | 1,446 | 0.305 | 0.000 | -0.007 | 0.702 |
| 2020 | 951 | 0.341 | 0.000 | -0.002 | 0.661 |
| 2021 | 975 | 0.486 | 0.000 | 0.018 | 0.495 |
| 2022 | 981 | 0.630 | 0.000 | 0.011 | 0.359 |
| 2023 | 1,114 | 0.691 | 0.000 | 0.005 | 0.303 |
| 2024 | 1,131 | 0.706 | 0.000 | 0.003 | 0.291 |
| 2025 | 891 | 0.721 | 0.001 | 0.018 | 0.259 |
| 2026 | 826 | 0.699 | 0.000 | 0.022 | 0.278 |

**How to read it**
- **No GFW track:** GFW has nothing for that time. This is what grew.
- **Our filters:** `good_seg` and `proto_non_overlapping_first_timestamp`. Zero after rounding in every year.
- **Other:** outside the Convention Area, on land, unrealistic speed, zero hours. Not separated. Small negative values
  come from the first position of a track, whose hours reach back before the track starts.
- Rebuilding our tables would not recover the missing time.

---

## 6. What the silences look like (US fleets, all trips of more than 5 days)

Silences are periods of more than 24 hours with no GFW track.

| | Longline 2016-19 | Longline 2020-22 | Longline 2023-26 | Purse seine 2016-19 | Purse seine 2020-22 | Purse seine 2023-26 |
|---|---|---|---|---|---|---|
| Silences per trip | 0.49 | 0.88 | 1.04 | 0.52 | 1.00 | 1.29 |
| Median length (days) | 5 | 5 | 8 | 5 | 7 | 13 |
| Silent time that starts in the first 2 days of the trip | 30% | 50% | 65% | 24% | 19% | 48% |
| Silent time that ends in the last 2 days of the trip | 40% | 45% | 54% | 36% | 37% | 43% |
| Silent share of trip time, median vessel | 7% | 32% | 51% | 9% | 31% | 69% |
| Vessels silent more than half of the time | 10% | 29% | 51% | 14% | 22% | 73% |

- **Most of the longline fleet is affected.** Of 130 longliners present in both 2016-19 and 2023-26, 87% got worse. Their
  median silent share went from 8% to 51%.
- **Silences now start soon after leaving port.** The team's check of Pago Pago purse seiners found the same: they go
  dark within a day of leaving and reappear weeks later still inside the area
  (`notes/2026-12-17-pago-pago-coverage-check.md`).
- Vessel figures use vessels with 5 or more trips in the period.

---

## 7. Possible causes

### 7.1 AIS switched off: likely, partly supported

GFW publishes gaps that it classifies as likely intentional disabling (`product_events_proto_ais_disabling`, v5). Share of
trip time in those gaps, and in brackets share of the missing time:

| Year | Non-US longline | Non-US purse seine | US longline | US purse seine |
| --- | --- | --- | --- | --- |
| 2017 | 1% (3%) | 7% (32%) | 6% (18%) | 5% (28%) |
| 2018 | 2% (7%) | 11% (39%) | 9% (29%) | 14% (68%) |
| 2019 | 2% (7%) | 14% (45%) | 10% (39%) | 12% (36%) |
| 2020 | 2% (6%) | 18% (54%) | 10% (32%) | 23% (47%) |
| 2021 | 1% (4%) | 27% (53%) | 18% (45%) | 25% (90%) |
| 2022 | 2% (7%) | 30% (47%) | 19% (40%) | 15% (76%) |
| 2023 | 3% (9%) | 31% (44%) | 20% (41%) | 21% (49%) |
| 2024 | 3% (8%) | 26% (36%) | 23% (44%) | 30% (36%) |
| 2025 | 2% (5%) | 29% (39%) | 19% (32%) | 12% (14%) |
| 2026 | 2% (5%) | 29% (41%) | 23% (37%) | 34% (38%) |

**How GFW decides** (internal documentation of April 2025, written before v5, so the thresholds may have changed):
1. The gap lasts at least 12 hours.
2. It starts at least 50 nautical miles from shore.
3. It starts where satellite reception is good (more than 10 positions a day).
4. The vessel had at least 14 satellite positions in the 12 hours before.

In our data the closest event starts at 50 nm, which matches rule 2.

**Limits**
- It is a prototype model and an inference. A broken device or a power failure would look the same.
- It ignores gaps that start within 50 nm of shore. Many silences start soon after port, so it may undercount.

**Match with the silences of section 6** (US longliners, sample A trips; a silence counts as flagged when a GFW event covers
more than half of it):

| Silence starts, after departure | Share of silent time, 2017-19 | Share of silent time, 2023-26 | Flagged by GFW, 2017-19 | Flagged by GFW, 2023-26 |
|---|---|---|---|---|
| Under 12 hours | 23% | 53% | 26% | 21% |
| 12 to 24 hours | 3% | 5% | 55% | 74% |
| 1 to 2 days | 7% | 7% | 82% | 82% |
| 2 to 4 days | 9% | 8% | 77% | 83% |
| 4 to 8 days | 16% | 9% | 69% | 70% |
| Over 8 days | 42% | 18% | 43% | 64% |

- **Once boats are 12 hours or more out of port, GFW flags most of the silent time as likely disabling** (64 to 83% in
  2023-26).
- **What grew most are the silences that start in the first 12 hours.** They went from 23% to 53% of the silent time, and
  GFW mostly cannot judge them, because they start too close to shore.
- Overall 45% of the silent time in 2023-26 is flagged. This is more than the 32 to 44% of the table above because it leaves
  out the time missing for other reasons, and counts the whole silence when most of it is flagged.
- US purse seine figures from 2021 rest on 9 to 62 trips a year.

### 7.2 Change of AIS equipment: not supported

Class A devices send a stronger signal more often. Class B devices are weaker. Class was taken from the AIS message types
(1 to 3 for A, 18 and 19 for B). Almost all US longliners used class B in every year: 154 of 154 in 2019 and 144 of 147 in
2025. A change of model or settings within class B cannot be excluded. US purse seiners use class A and lost signal too.

### 7.3 Worse satellite reception of class B: not supported in general

About 80% of non-US longliners also use class B. Coverage (time) of class B longliners, sample A:

| Year | Non-US vessels, class B | US vessels, class B | Non-US coverage | US coverage |
| --- | --- | --- | --- | --- |
| 2016 | 472 | 93 | 0.66 | 0.72 |
| 2017 | 522 | 130 | 0.62 | 0.66 |
| 2018 | 580 | 141 | 0.67 | 0.69 |
| 2019 | 609 | 154 | 0.67 | 0.74 |
| 2020 | 543 | 148 | 0.70 | 0.67 |
| 2021 | 500 | 143 | 0.66 | 0.60 |
| 2022 | 450 | 144 | 0.64 | 0.52 |
| 2023 | 494 | 147 | 0.65 | 0.51 |
| 2024 | 447 | 147 | 0.64 | 0.47 |
| 2025 | 451 | 144 | 0.61 | 0.39 |
| 2026 | 380 | 141 | 0.47 | 0.38 |

US boats lost nearly half of their coverage and the others lost little, with the same type of device.

**Limit:** almost no non-US longliners fish where the Hawaiʻi fleet does. Only 3 class B trips in 2023-2026 had their last
fishing north of 5°N between 180° and 150°W. A reception problem only around Hawaiʻi cannot be excluded.

### 7.4 Our processing: ruled out for the main filters

See section 5. The raw messages were not read. GFW could have received positions that it never put into a track. This is
unlikely to explain a loss of this size, but it was not tested.

### 7.4b Vessels losing their gear class: ruled out for the US fleets

GFW gives each vessel a gear class for each year, and a vessel only counts in the years when that class is a drifting
longliner or purse seiner. A vessel with few signals could lose its class and disappear from the count. For the US fleets
this does not happen more in recent years (`step10_class_by_year.R`, local data). US vessels left out per year:

| Year | Longliners left out | of | Purse seiners left out | of |
|---|---|---|---|---|
| 2015 | 5 | 19 | 3 | 23 |
| 2016 | 4 | 125 | 3 | 30 |
| 2017 | 5 | 156 | 1 | 35 |
| 2018 | 2 | 167 | 1 | 33 |
| 2019 | 2 | 175 | 1 | 28 |
| 2020 | 2 | 167 | 1 | 24 |
| 2021 | 2 | 172 | 0 | 20 |
| 2022 | 2 | 170 | 0 | 18 |
| 2023 | 3 | 172 | 0 | 14 |
| 2024 | 5 | 172 | 0 | 15 |
| 2025 | 0 | 169 | 0 | 16 |
| 2026 | 2 | 168 | 0 | 13 |

Of 2,101 vessel-years (262 vessels), 44 (2%) are left out, all with the class "inactive" and none with another gear. In
2025 there are none. "Inactive" can mean no activity or no AIS signal, and we cannot tell which.

Not covered: US vessels that never had one of our classes in any year, and all non-US vessels. The non-US check needs a small
BigQuery query on `product_vessel_info_summary`, and matters most for non-US longliners, whose decline is not explained
by coverage.

These classes come from GFW's table as read on 2026-12-18, not from the day our positions table was built. They match the
class in our table for all US vessel-years with fishing, except for one vessel: 368059350 (Lady Christinna / Survivor, American
Samoa). Our table has it as a drifting longliner and GFW's table now says "fishing". It is not in the 262 vessels above. It has
15,565 fishing hours, of which 15,254 are in the American Samoa EEZ (5.4% of US longline hours there). Rebuilding the
positions table with the current GFW table would drop it.

### 7.5 Fishing outside the study area: not the cause

It is part of "Other" in section 5, which fell for US longliners (14% in 2019, 6% in 2025) and rose a little for US purse
seiners (10% in 2018, 16% in 2025).

### 7.6 A few bad vessels: ruled out for longliners

87% of the 130 longliners present in both periods got worse.

### Strength of the evidence

| Fleet | Evidence for switching off |
|---|---|
| US longline | Best supported: same equipment, other class B fleets kept their signal, silences start soon after port, GFW flags 32% of the missing time in 2025 |
| Non-US purse seine | GFW flags 39% of the missing time in 2025. Not studied further |
| US purse seine | GFW flags 14% of the missing time in 2025, from only 17 trips. Unstable from year to year |

---

## 8. Two checks on other results of the report

### 8.1 Non-US longliners in the US grounds: that decline is not a coverage effect

The report says that non-US longline hours in the US grounds fell 42% from 2019 to 2025. Trips whose last fishing position
is inside those grounds (the 575 cells of the report) stayed well covered:

| Year | Trips | Vessels | Median coverage | Coverage (time) | Fishing hours of these trips | Non-US fishing hours in the grounds (report) |
| --- | --- | --- | --- | --- | --- | --- |
| 2016 | 89 | 52 | 0.97 | 0.45 | 83,410.43 | 112,859.64 |
| 2017 | 86 | 54 | 1.00 | 0.61 | 114,691.07 | 149,958.69 |
| 2018 | 72 | 54 | 0.93 | 0.49 | 86,977.54 | 162,452.99 |
| 2019 | 73 | 48 | 0.98 | 0.61 | 80,178.91 | 149,191.86 |
| 2020 | 87 | 49 | 0.97 | 0.72 | 114,114.94 | 158,895.16 |
| 2021 | 75 | 43 | 1.00 | 0.56 | 83,196.82 | 162,153.56 |
| 2022 | 89 | 47 | 1.00 | 0.64 | 92,921.09 | 122,107.56 |
| 2023 | 81 | 50 | 1.00 | 0.80 | 101,962.12 | 111,000.39 |
| 2024 | 64 | 52 | 1.00 | 0.63 | 113,291.47 | 106,739.58 |
| 2025 | 35 | 30 | 1.00 | 0.66 | 61,797.26 | 87,011.13 |
| 2026 | 27 | 24 | 1.00 | 0.84 | 51,181.52 | 67,869.19 |

The report's numbers reproduce (149,192 to 87,011 hours). The trips are a proxy for the vessels that fish in the grounds,
not all of them, and there are few in 2025 and 2026.

---

### 8.2 Do boats go silent more near the monuments?

Silences of 24 hours or more between our positions, inside trips of more than 5 days, US longliners. Starts per 1,000 hours of
presence in each zone:

| Zone | 2016-19 | 2020-22 | 2023-26 |
|---|---|---|---|
| Whole study area | 1.04 | 1.77 | 2.36 |
| 0-50 km outside the monuments | 0.80 | 2.25 | 2.22 |
| Inside the monuments | 0.86 (7 silences) | 4.20 (18) | 2.24 (11) |

- **No sign that boats go silent more around the monuments** in 2016-19 or 2023-26.
- In 2020-22 there were more silences inside than expected: 18, against 3 to 13 by chance. 11 were in Papahānaumokuākea, by
  11 different vessels, and only 2 of those 11 started while fishing. The number is small.

Share of detected longline fishing hours by area, on well-covered trips and on the others:

| Area | 2016-19 others | 2016-19 well covered | 2020-22 others | 2020-22 well covered | 2023-26 others | 2023-26 well covered |
|---|---|---|---|---|---|---|
| High seas | 61% | 58% | 67% | 57% | 73% | 67% |
| Hawaiʻi EEZ | 22% | 29% | 27% | 30% | 23% | 25% |
| American Samoa EEZ | 17% | 13% | 7% | 13% | 4% | 8% |
| 0-50 km outside the monuments | 2.2% | 2.5% | 1.4% | 1.8% | 2.8% | 3.0% |
| Inside the monuments (open or closed) | 0.07% | 0.15% | 0.02% | 0.05% | 0.06% | 0.27% |

- The pattern is similar. High seas fishing is somewhat higher on poorly seen trips, so the EEZ shares of recent years are
  slightly affected. The rings and the EEZs are different layers, so columns do not add up to 100%.
- **Closed areas:** 0.040% of the fishing on well-covered trips (95% interval 0.021 to 0.065) and 0.018% on the others
  (0.006 to 0.036). The intervals overlap, so the difference is not certain, but it fits a minimum: boats seen less are also
  caught less often inside.
- **Reopening:** of the open-area trips in 2023-26, 18 were well covered and 2 were not, although poorly seen trips were
  twice as many. AIS probably missed trips there, which agrees with NOAA (23 permit holders, 11 vessels in AIS).

**Map** (`notes/2026-12-22-silences-map.png`): since 2020 the signal is lost mostly close to Oʻahu and in a band
south-west of Hawaiʻi towards Johnston Atoll, and comes back in the same places. The column at 150°W is boats leaving the
study area, not lost signal. The report says that effort increased south and south-west of Hawaiʻi. That increase may be
underestimated. The map shows counts, not rates.

![Where US longliners lose the AIS signal (top) and where it comes back (bottom), silences of 24 hours or more, per 1° cell](2026-12-22-silences-map.png)

**Limits:** purse seiners were not tested in the same detail (few silences near the monuments: 7 in the rings and 3 inside in
2023-26). The test sees where the signal is lost, not what happens during the silence.

---

## 9. What to change in the report

| Statement now | Where | Suggested change |
|---|---|---|
| US longline effort fell 45% from 2019 to 2025 | `fleet_trends.qmd:11,21`, `index.qmd:30` | Say that detected hours fell, mostly because vessels are seen less. Use trips, vessels and hooks for the trend |
| Change maps, 2016-2020 against 2021-2025 | `fleet_trends.qmd:29`, `_papahanaumokuakea.qmd:28` | Add the coverage caveat. Compare the share of effort by cell instead of hours |
| US longliners' share of hours in their grounds (55 to 68%) | `fleet_trends.qmd:21` | Underestimated in recent years, because only the US fleet lost coverage |
| Non-US longline effort declined "by a similar amount" | `fleet_trends.qmd:21`, `index.qmd:32` | Keep the non-US decline. Drop the comparison: the US one is mostly coverage |
| Purse seine vessels and hours nearly disappear | `fleet_trends.qmd:11,21` | Real, but give trips and vessels from port visits next to the hours |
| "General contraction" of the purse seine fleets | `index.qmd:23,25`, `pago_pago.qmd:31,71`, `other_ports.qmd:61-64` | Not supported by the hours. Refer to the US fleet, and cite official figures for the others |
| 3 US purse seiners arriving at Pago Pago in 2025 and 2026 | `pago_pago.qmd:23` | Port visits show 9 and 7. Give both counts |
| AIS reception "varies across space and time" | `data.qmd:130` | State the fall in coverage, with figures by fleet |
| Coverage was checked, with no result | `data.qmd:118` | Refer to the new section |

Counting all port visits is an exception to the project rule of using only trips with apparent fishing. **To be decided.**

---

## 10. Proposed section

**Title:** "How much of the decline is real?" **Place:** trends chapter, after the effort figures.

1. **What AIS shows and what it misses.** Coverage by year and fleet. *Figure 1: coverage (time), four lines, from
   `out/step1_coverage_by_fleet.csv`.*
2. **What other data say.** Logbook hooks against AIS hours. *Figure 2: both as an index, 2019 = 100, from
   `out/step0_logbook_hooks.csv`.*
3. **Purse seine arrivals counted both ways.** *Figure 3: from `out/step4_ps_arrivals_by_port.csv`.*
4. **Size of the real change by fleet.** *Table: trips, vessels, hours and adjusted hours, first and last year.*
5. **Why coverage fell.** Pipeline ruled out, equipment not supported, switching off likely and not proven.
6. **What this means for the report.** Results on where vessels fish hold. Trends in hours do not.

**Wording that the evidence supports**
- "AIS coverage fell sharply for US longliners and for US and non-US purse seiners, but not for non-US longliners."
- "The pattern is consistent with AIS being switched off, although reception problems cannot be ruled out."
- "Global Fishing Watch classifies about a third of the missing US longline time in 2025 as likely AIS disabling."

**Wording to avoid**
- "Vessels switched off their AIS", or any vessel named in this context.
- Saying that going silent is illegal. The US AIS rule (33 CFR 164.46) seems to apply in US navigable waters only. This was
  not checked.
- Adjusted hours as estimates of real fishing. They are an order of magnitude.

---

## 11. Still open

| Question | How to settle it |
|---|---|
| Why the other two thirds of the US longline time is missing | Ask GFW: reception for class B near Hawaiʻi since 2020, and how reliable the disabling model is for class B |
| What happens in the silences that start within 12 hours of port (53% of the silent time) | GFW's model does not cover them. Ask GFW about reception around Oʻahu |
| Whether GFW received positions it did not track | Raw messages for a few vessels. Very large, low priority |
| Hawaiʻi hooks for 2025 | Ask PIFSC, or wait for the SAFE Report 2025 |
| Current thresholds of the v5 disabling model | GFW, or the pipe-gaps repository |

---

## 12. Reproducing this

| Script | What it does | Input |
|---|---|---|
| `step0_logbook_hooks.R` | AIS hours against hooks | `data/bq/effort_by_area_us.csv`, hooks typed from SAFE Table A-89 |
| `step1_coverage_by_fleet.sql` | Coverage by fleet and year | BigQuery `pihc_mnm.trips` (0.04 GB) |
| `step2_segments.sql` | GFW segments of US vessels and purse seiners | BigQuery `segs_activity` (24.1 GB estimated, 2.8 GB billed) |
| `step2_split_gaps.R` | Splits missing time by cause, US fleets | step 2 download, `data/bq/trips.csv.gz` |
| `step3_silences.R` | Shape of the silences | Same |
| `step4_local.R` | Well-covered trips, purse seine arrivals | `data/bq/trips.csv.gz` |
| `step5_non_us.R` | Splits missing time, all purse seiners | `out/step5_trips_all_fleets.csv` (0.04 GB query), segments |
| `step6_disabling.R` | Share of time in likely disabling | `out/step5_disabling.csv` (0.83 GB query) |
| `step6_equipment.R`, `step7_class_longliners.R` | AIS class and coverage by class | `out/step6_message_types.csv`, `out/step7_message_types_non_us_ll.csv` (15.9 GB estimated each) |
| `step8_match_disabling.R` | Matches silences with likely disabling | Segments, trip list, disabling events |
| `step9_where.R` | Where the signal is lost, and spatial bias | `out/step9_silence_ends_us.csv` (4.6 GB query), `data/bq/` files |
| `step6_grounds.R` | Non-US longliners in the US grounds | Trip list, `data/bq/effort_grid_1deg_year_fleets.csv.gz` |
| `step10_class_by_year.R` | US vessels with no usable gear class, by year (section 7.4b) | `analysis/gear_source/out/a_summary.csv` |

The SQL of steps 5 to 9 was run directly and is in section 13. The `out/` folder holds vessel identifiers (MMSI) and about
50 MB of data, and it is in `.gitignore`, so it stays local.

**Sources:** [WPRFMC Pelagic SAFE Report 2024](https://www.wpcouncil.org/wp-content/uploads/2026/01/Pelagic-FEP-SAFE-Report-2024-Final_v2.5.pdf);
[US national report to ISC26](https://www.isc.fra.go.jp/pdf/ISC26/ISC26_PLENARY_09_National_Report_of_USA.pdf);
[GFW version 5 release](https://globalfishingwatch.org/platform-update/version-5-data-pipeline-release/). The disabling
method is described in Welch et al. 2022, *Science Advances* (cited from memory, check before using).

---

## 13. SQL run directly

Trip list, all fleets (`out/step5_trips_all_fleets.csv`):

```sql
SELECT ssvid, flag, vessel_class, departure_time, arrival_time, duration_hours, coverage,
  IFNULL(fishing_hours, 0) AS fishing_hours, departure_lon, arrival_lon, last_fishing_lat, last_fishing_lon
FROM `emlab-gcp.pihc_mnm.trips`
WHERE duration_hours > 120 AND arrival_time >= "2016-01-01" AND pings > 0
```

Likely disabling events (`out/step5_disabling.csv`):

```sql
WITH fleet AS (
  SELECT ssvid, ANY_VALUE(flag) AS flag, ANY_VALUE(vessel_class) AS vessel_class
  FROM `emlab-gcp.pihc_mnm.trips` GROUP BY ssvid
)
SELECT f.ssvid, f.flag, f.vessel_class, d.event_start, d.event_end, d.lat_mean, d.lon_mean,
  d.start_distance_from_shore_km, d.start_distance_from_port_km, d.end_distance_from_port_km
FROM `global-fishing-watch.pipe_ais_v5_published.product_events_proto_ais_disabling` d
JOIN fleet f ON f.ssvid = JSON_EXTRACT_SCALAR(d.event_vessels, "$[0].ssvid")
```

AIS message types (`out/step6_message_types.csv`; for step 7 the last condition is
`flag != "USA" AND vessel_class = "drifting_longlines"`):

```sql
SELECT s.ssvid, EXTRACT(YEAR FROM s.first_timestamp) AS year, ty.value AS type, SUM(ty.count) AS messages
FROM `global-fishing-watch.pipe_ais_v5_published.segs_activity` s, UNNEST(s.type) AS ty
WHERE s.last_timestamp >= "2016-01-01"
  AND s.ssvid IN (SELECT DISTINCT ssvid FROM `emlab-gcp.pihc_mnm.trips`
                  WHERE flag = "USA" OR vessel_class != "drifting_longlines")
GROUP BY 1, 2, 3
```

Start and end of every silence of 24 hours or more, US vessels (`out/step9_silence_ends_us.csv`):

```sql
WITH p AS (
  SELECT ssvid, timestamp, lat, lon, hours, nnet_score, monument_area_id, buffer_area_id, eez_area_id,
    LEAD(timestamp) OVER w AS t1, LEAD(lat) OVER w AS lat1, LEAD(lon) OVER w AS lon1,
    LEAD(monument_area_id) OVER w AS mon1, LEAD(buffer_area_id) OVER w AS buf1
  FROM `emlab-gcp.pihc_mnm.positions` WHERE flag = "USA"
  WINDOW w AS (PARTITION BY ssvid ORDER BY timestamp)
)
SELECT ssvid, timestamp AS t0, t1, lat AS lat0, lon AS lon0, lat1, lon1, nnet_score AS fishing0,
  monument_area_id AS mon0, mon1, buffer_area_id AS buf0, buf1, eez_area_id AS eez0
FROM p WHERE TIMESTAMP_DIFF(t1, timestamp, HOUR) >= 24
```
