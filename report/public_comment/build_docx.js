// Builds report/public_comment/pihc_public_comment_draft.docx from the draft "PIHC public comment" (Google Doc
// 1DiLoSGZYnlE7TC6P7IWW08ojfeJWIzKcBEmEPz8_o2E) and the pipeline 02 / 03 figures.
// Run from the repo root (the docx npm package is installed outside the repo):
//   NODE_PATH=~/scratch/tmp/docx_build/node_modules node report/public_comment/build_docx.js
const fs = require("fs");
const path = require("path");
const {
  Document, Packer, Paragraph, TextRun, ImageRun, AlignmentType, HeadingLevel, LevelFormat, PageBreak,
  Footer, Header, PageNumber, BorderStyle,
} = require("docx");

const OUT = "report/public_comment/pihc_public_comment_draft.docx";
const FONT = "Arial";
const INK = "12202A";
const ACCENT = "1A5199";

// ---- helpers ------------------------------------------------------------------------------------------------
// Text with inline markup: **bold**, [[placeholder]] (highlighted, for text still to be filled in)
function runs(text, opts = {}) {
  const out = [];
  const re = /(\*\*[^*]+\*\*|\[\[[^\]]+\]\])/g;
  let last = 0, m;
  while ((m = re.exec(text)) !== null) {
    if (m.index > last) out.push(new TextRun({ text: text.slice(last, m.index), ...opts }));
    const t = m[0];
    if (t.startsWith("**")) out.push(new TextRun({ text: t.slice(2, -2), bold: true, ...opts }));
    else out.push(new TextRun({ text: "[" + t.slice(2, -2) + "]", highlight: "yellow", ...opts }));
    last = m.index + t.length;
  }
  if (last < text.length) out.push(new TextRun({ text: text.slice(last), ...opts }));
  return out;
}
const P = (text) => new Paragraph({ children: runs(text), spacing: { after: 160, line: 276 }, alignment: AlignmentType.JUSTIFIED });
const H1 = (text) => new Paragraph({ heading: HeadingLevel.HEADING_1, children: [new TextRun(text)] });
const H2 = (text) => new Paragraph({ heading: HeadingLevel.HEADING_2, children: [new TextRun(text)] });
const bullet = (text) => new Paragraph({ numbering: { reference: "bullets", level: 0 }, children: runs(text, { size: 20 }),
                                         spacing: { after: 80, line: 252 } });

// PNG size from its header
function pngSize(file) {
  const b = fs.readFileSync(file);
  return { w: b.readUInt32BE(16), h: b.readUInt32BE(20) };
}
// Figure: image (max 6.5 in wide, max_h in tall) + caption "Figure N. ..."
let figN = 0;
function figure(file, caption, label = null, maxH = 8.0) {
  const { w, h } = pngSize(file);
  // printed at 300 dpi (the size the figure was drawn for), capped at the text width and maxH inches
  const s = Math.min(96 / 300, (6.5 * 96) / w, (maxH * 96) / h);
  const lab = label || `Figure ${++figN}.`;
  return [
    new Paragraph({ alignment: AlignmentType.CENTER, keepNext: true, spacing: { before: 120, after: 60 },
                    children: [new ImageRun({ type: "png", data: fs.readFileSync(file),
                                              transformation: { width: Math.round(w * s), height: Math.round(h * s) },
                                              altText: { title: lab, description: caption, name: path.basename(file) } })] }),
    new Paragraph({ spacing: { after: 240 }, children: [new TextRun({ text: lab + " ", bold: true, size: 18, color: INK }),
                                                        ...runs(caption, { size: 18, color: "4B5A64" })] }),
  ];
}
// Figures drawn for this document (figures/public_comment/: no titles, sized for the page, built by the pc_fig*
// targets of pipelines 02 and 03). Printed at their own size (300 dpi), so the text keeps its point size.
const D = "figures/public_comment/";
const F = {
  jo: D + "fig02_johnston_band.png",
  jo_daily: D + "fig03_johnston_daily.png",
  trips: D + "fig04_reopening_trips.png",
  trips_same: D + "fig05_reopening_trips_same_vessels.png",
  buf_all: D + "fig06_buffer_density_all.png",
  buf_units: D + "fig07_buffer_density_units.png",
  closed: D + "fig08_closed_fishing.png",
  closed_dist: D + "fig09_closed_fishing_distance.png",
  closed_transit: D + "fig10_closed_fishing_transit.png",
  closed_speed: D + "fig11_closed_fishing_speed.png",
  closed_speed_map: D + "fig12_closed_fishing_speed_map.png",
  vessels: D + "fig13_fleet_vessels.png",
  effort: D + "fig14_fleet_effort.png",
  change: D + "fig15_grounds_change_maps.png",
  jarvis: D + "fig01_jarvis_band.png",
};

// ---- title page and executive summary ------------------------------------------------------------------------
const titlePage = [
  new Paragraph({ spacing: { before: 120, after: 120 },
                  children: [new TextRun({ text: "DRAFT, DECEMBER 2026", bold: true, size: 18, color: "C0392B" })] }),
  new Paragraph({ spacing: { after: 160 }, children: [new TextRun({ text: "US Fishing In and Around the Pacific Marine National Monuments", bold: true, size: 40, color: INK })] }),
  new Paragraph({ spacing: { after: 120 }, children: [new TextRun({ text: "Evidence from Global Fishing Watch AIS data, January 2015 - September 2026", size: 26, color: ACCENT })] }),
  new Paragraph({ spacing: { after: 240 }, border: { bottom: { style: BorderStyle.SINGLE, size: 6, color: ACCENT, space: 8 } },
                  children: [new TextRun({ text: "Prepared by emLab (Environmental Markets Lab, University of California, Santa Barbara) for the Pacific Islands Heritage Coalition public comment", size: 20, color: "4B5A64" })] }),
  H1("Executive summary"),
  bullet("**2025 reopening.** Between April 25 and August 8, 2025, 11 US drifting longliners fished about 1,140 hours inside the 50-200 nm band around Johnston Atoll on 19 trips. No fishing was detected around Wake, a single longliner fished 25 hours around Jarvis, no purse seiner fished in the band, and no fishing was detected in the band after the court order of August 8, 2025."),
  bullet("**An early burst, then less interest.** The first 8 trips, which left Honolulu before the April 25 NMFS letter, fished 57% of the hours in the first 12 days. Later trips fished far less inside the band (a median of 31 hours per trip, against 110), and most of the later effort came from two vessels."),
  bullet("**Longer trips for similar fishing.** Reopening trips were about 3 to 4 days longer and covered 1,000 to 1,600 km more than the same vessels' other 2025 trips, with a similar amount of fishing, most of it outside the band."),
  bullet("**No fishing the line.** US longline fishing right next to the monument boundaries was about 14 times less intense than 25 to 50 km away."),
  bullet("**Apparent fishing in closed areas.** From 2015 to September 2026, US vessels showed about 1,030 hours of apparent fishing inside monument areas while they were closed, mostly in the 2016 expansion of Papahānaumokuākea. Only about 5% was within 2 km of a boundary, and transit and speed checks make misclassified transit an unlikely explanation for most of it. These are indicators of apparent fishing, not confirmed violations."),
  bullet("**Contracting US fleets.** US longline fishing hours in the WCPFC Convention Area fell by 46% between 2019 and 2025, and the active US purse seine fleet fell from 28 vessels in 2017 to 8 in 2025."),
  bullet("**No take-over of US grounds.** In the US fishing grounds, non-US longline effort fell by a similar amount as US effort (46% against 42% between 2018 and 2025). Areas where US effort fell while non-US effort rose held only 4% of US longline and 2% of US purse seine fishing in 2016-2020."),
  bullet("**Data.** Global Fishing Watch apparent fishing effort (pipe5) for US-flagged vessels in the WCPFC Convention Area. AIS does not cover every vessel at all times and fishing is modeled, so no catch, revenue or species estimates are made."),
  new Paragraph({ children: [new PageBreak()] }),
];

// ---- 1. Reopening activity ------------------------------------------------------------------------------------
const reopening = [
  H1("1. Reopening activity"),
  P("This section focuses on Johnston Atoll. During the reopening of the 50-200 nm band of the Pacific Islands Heritage Marine National Monument (April 25 - August 8, 2025), no US fishing was detected around Wake, and fishing around Jarvis was anecdotal: a single longliner fished about 25 hours inside the band on a 44-day trip from and back to Honolulu, in waters otherwise fished mainly by US purse seiners (Figure 1). No purse seiner fished inside the band during the reopening."),
  ...figure(F.jarvis, "US fishing around Jarvis Island. Top: US fishing hours per month inside the 50-200 nm band, January 2015 - September 2026, by gear (shaded: the 2025 reopening months, April and August partial). Bottom: US fishing hours per day per 0.1° cell (×10⁻³) while the band was closed (January 2015 - March 2025, left) and during the reopening (April 25 - August 8, 2025, right), where fishing inside the band is drawn in red. Lines: monuments (black), 10, 25 and 50 km buffer areas (grey), US EEZs (brown) and the high seas boundary (purple). 2015: incomplete AIS coverage (AIS required on US fishing vessels of 65 ft or more from March 2016)."),
  P("Around Johnston, the reopening brought a clear increase in fishing (Figure 2). Eleven US drifting longliners fished about 1,140 hours inside the band on 19 trips, compared with 206 hours in total over the ten years the band was closed (2015 to March 2025). No fishing was detected in the band after the court order of August 8, 2025."),
  P("Most of this fishing took place in a short burst at the start (Figure 3). The first 8 trips fished 646 hours inside the band, 57% of the total, in only 12 days (April 27 - May 8). All of them left Honolulu between April 8 and April 24, around the executive order of April 17 and before the NMFS letter of April 25, which suggests the fleet was positioned to enter the band as soon as it opened. The busiest days were April 30 - May 3, with about 78 to 80 fishing hours a day and 6 to 7 vessels fishing in the band at the same time. The remaining 11 trips fished 494 hours, 43% of the total, spread over 38 days between May 14 and August 1, with a median of 31 hours inside the band per trip, about a third of the 110 hours of the first trips."),
  P("Of the 8 vessels that fished the band in the first two weeks after it opened, 6 returned for a second trip but fished there far less (from a median of about 115 hours to about 26 hours per trip), and 2 did not return. Three vessels that had not taken part in the opening fished the band later. One made a single incursion of 19 fishing hours, while the other two made two trips each: one fished 95 and 86 hours inside the band, and the other 82 and 71 hours. Those four trips were the largest after the opening weeks, and together they account for about two thirds of the hours fished in the band after the opening (335 of 494 hours). This pattern could indicate that the vessels of the first wave lost interest in the area after the first two weeks: only 6 of them returned, and they fished far fewer hours inside the band. The only two vessels that fished the band heavily later on were ones that had not fished it before."),
  ...figure(F.jo, "US fishing around Johnston Atoll. Top: US fishing hours per month inside the 50-200 nm band, January 2015 - September 2026, in blue while the band was closed and in red during the 2025 reopening (shaded: the reopening months, April and August partial). Only drifting longliners fished in the band; no purse seiners. Bottom: US fishing hours per day per 0.1° cell (×10⁻³) while the band was closed (January 2015 - March 2025, left) and during the reopening (April 25 - August 8, 2025, right), where fishing inside the band is drawn in red. Lines as in Figure 1. 2015: incomplete AIS coverage."),
  ...figure(F.jo_daily, "US fishing hours per day inside the Johnston 50-200 nm band during the 2025 reopening, by trip: the first 8 trips, which left Honolulu before the reopening began (dark red), and the 11 later trips (light red). Shaded: the reopening, April 25 - August 8, 2025."),
  P("The reopening trips were also longer and went farther than other trips by the Honolulu longline fleet, for a similar amount of fishing (Figure 4). Their median duration was 26.8 days, against 23.7 days for other trips during the same dates in 2025 and 21.8 days for trips during the same dates in 2016-2024. They travelled a median of about 6,500 km and reached about 1,550 km from Honolulu, against about 4,700 km and 900 km for the other 2025 trips and about 4,200 km and 800 km in 2016-2024. Total fishing per trip, inside and outside the band, was similar in all three groups (about 260 to 280 hours)."),
  P("These longer and farther trips also hold when looking only at the vessels that fished in the reopened band (Figure 5). Compared with the same vessels' other 2025 trips, the median reopening trip was about 3 to 4 days longer and covered about 1,000 to 1,600 km more (20 to 30% more distance), which likely means higher fuel costs, one of the largest expenses for longline fisheries [[CITE]]. Total fishing per trip, however, was similar to these vessels' other trips. In the median first-wave trip, the Johnston 50-200 nm band accounted for about 40% of the trip's fishing, against about 12% in later trips, with most of their fishing taking place outside the band."),
  P("These longer distances do not necessarily mean that fishing in the band was more costly per se. They may partly reflect vessels combining their usual grounds with exploring the newly opened area, with less direct routes as a result, which could be expected for the first-wave trips. Still, the later trips show the same pattern of longer and farther trips while fishing much less inside the band. Most of their fishing (about 85%) took place outside it, roughly a full trip's worth of fishing by these vessels' usual standards, with comparatively few hours added inside the band. This shift, together with the drop in fishing hours in the band after the first weeks, is consistent with the band offering fewer advantages than expected, although the data cannot rule out other factors such as the season or the legal uncertainty after the lawsuit filed on May 22, 2025."),
  ...figure(F.trips, "Hawaiʻi longline trips during the 2025 reopening compared with other trips: US drifting longliners, Honolulu to Honolulu, trips of 2 days or more. Groups: the 2025 reopening trips that fished in the Johnston band (red, also drawn as points), other trips overlapping the reopening dates (April 25 - August 8) in 2025 (grey), and trips overlapping the same dates in 2016-2024 (blue). Panels: trip duration (all trips), distance travelled, farthest point from Honolulu and fishing hours per trip (well-measured trips only: AIS positions for at least half of the trip and no long stretch east of 150°W, outside the WCPFC area and the AIS data). Boxes: median and 25th-75th percentiles; whiskers: 5th-95th percentiles. Trips per group: 19, 465 and 3,931 (duration); 18, 140 and 2,200 (well-measured trips)."),
  ...figure(F.trips_same, "Reopening trips of the 11 vessels that fished in the Johnston band compared with the same vessels' other trips: first-wave reopening trips (left Honolulu before April 25), later reopening trips, and the same vessels' other trips in 2025 and in 2016-2024, during and outside the reopening dates (April 25 - August 8). Panels as in Figure 4, plus the share of each reopening trip's fishing that took place inside the band (\"In the band\", well-measured trips). Groups in the legend: first-wave and later reopening trips, and the same vessels' trips in 2025 and in 2016-2024 during the reopening dates (\"same dates\") and outside them (\"other\"). Boxes: median and 25th-75th percentiles; whiskers: 5th-95th percentiles; points: the reopening trips."),
  P("The vessels and trips involved in the reopening are listed in [[link to the supplementary CSV of reopening vessels and trips]]."),
];

// ---- 2. Interest in the monuments: fishing at the boundaries ----------------------------------------------------
const boundaries = [
  H1("2. Interest in the monuments: fishing at the boundaries"),
  P("GFW data start in 2015, after the 2014 expansion of the Pacific Islands Heritage monument (Johnston, Jarvis and Wake) and the 2009 designation of Rose Atoll, and only months before the 2016 expansion of Papahānaumokuākea, with incomplete AIS coverage until 2016. We therefore cannot measure how much US longline and purse seine vessels fished these areas before they were closed. We can, however, look for \"fishing the line\", that is, fishing concentrated just outside the boundary of a closed area (Kellner et al. 2007). Such a pattern is usually read as fishers targeting fish that move out of the protected area, and would suggest that the closed waters hold grounds the fleet values. To test this, we measured US fishing intensity (fishing hours per 1,000 km² per year) in three rings outside the boundary of each monument, at 0-10 km, 10-25 km and 25-50 km."),
  P("Taking all seven monument units together (Figure 6), we found no sign of fishing the line. For drifting longlines, fishing intensity increased with distance from the boundary in every year from 2016 to September 2026. On average, fishing right next to the boundary was about 14 times less intense than 25 to 50 km away. US purse seine fishing near the boundaries was much lower (7 to 40 times lower than longline fishing, depending on the ring), with a weaker gradient, but again lowest next to the boundary in most years."),
  P("The same pattern holds for each monument with enough fishing to compare (Figure 7). Around Johnston, Papahānaumokuākea and Rose Atoll, US longline intensity in the 0-10 km ring stayed well below that of the outer rings in every year, including the 2023 peak around Johnston. Around Jarvis, US purse seine fishing showed no clear gradient between the two outer rings, but on average it was again lowest next to the boundary. Elsewhere, fishing within 50 km of the boundaries was too sparse to show a pattern. From 2016 to September 2026, US vessels fished fewer than 300 hours per gear in the rings around Kingman and Palmyra (220 hours by longliners and 260 by purse seiners), 260 hours around Howland and Baker (all purse seine), 52 hours of longline fishing around Jarvis, and 2 hours of purse seine fishing around Rose Atoll. There was no US fishing in the rings around Wake, no longline fishing around Howland and Baker, and no purse seine fishing around Johnston or Papahānaumokuākea."),
  P("Taken together, these patterns suggest little fishing interest in the monuments' waters, or at least in the grounds just outside them, which, given the monuments' size, lie far from most of the protected area. Part of the low intensity next to the boundaries may also reflect how drifting longlines are fished. A single set can extend for tens of kilometres and drift with the currents, so vessels may keep a margin to avoid gear entering closed waters."),
  ...figure(F.buf_all, "US fishing intensity just outside the monuments, all seven monument units together (Johnston, Jarvis, Wake, Howland and Baker, Kingman and Palmyra, Rose Atoll and Papahānaumokuākea): fishing hours per year in the 0-10, 10-25 and 25-50 km rings outside the monument boundaries, divided by the total area of each ring (fishing hours per 1,000 km²), by gear. 2015: incomplete AIS coverage; 2026: January - September."),
  ...figure(F.buf_units, "US fishing intensity just outside each monument: fishing hours per year in each ring outside the boundary (0-10, 10-25 and 25-50 km) divided by its area (fishing hours per 1,000 km²). Only monuments and gears with at least 500 fishing hours in their rings in 2016 - September 2026. 2015: incomplete AIS coverage; 2026: January - September."),
];

// ---- 3. Apparent fishing inside closed areas ------------------------------------------------------------------
const closed = [
  H1("3. Apparent fishing inside closed areas"),
  P("Besides the 2025 reopening, the AIS data show US fishing inside monument areas at times when they were closed to commercial fishing. From January 2015 to September 2026, we found about 1,030 hours of such fishing by US vessels, in four areas (Figure 8). Papahānaumokuākea accounts for most of it, with 732 hours by 27 vessels on 34 trips between 2017 and 2025, almost all of it in the 2016 expansion (725 hours) and 7.5 hours in the original monument. Around Johnston, 11 longliners fished 206 hours inside the 50-200 nm band on 12 trips between 2018 and 2023, before the reopening. Around Jarvis, 6 purse seiners fished 66 hours inside the band on 8 trips between 2015 and 2024, and around Rose Atoll 7 longliners fished 23 hours on 7 trips. We found no US fishing inside Wake, Howland and Baker, or Kingman and Palmyra, nor inside the 0-50 nm cores of Johnston and Jarvis, and none in the reopened band after the court order of August 8, 2025. For scale, the 206 hours fished in the Johnston band over these years compare with about 1,140 hours in the three and a half months of the 2025 reopening."),
  ...figure(F.closed, "US fishing inside the monuments while they were closed to commercial fishing, January 2015 - September 2026 (AIS positions classified as fishing by GFW). Areas: Johnston and Jarvis 50-200 nm bands, Rose Atoll, and the Papahānaumokuākea 2016 expansion and original monument. Top: fishing hours per month in each area, with its total hours, vessels, trips and gear while closed (shaded: periods open to fishing, not counted; Papahānaumokuākea: the 2016 expansion and the original monument). Bottom: fishing hours per 0.1° cell, with the maps zoomed on the fishing and the cells cut to the monument boundary. No US fishing was detected inside Wake, Howland and Baker, or Kingman and Palmyra. 2015: incomplete AIS coverage."),
  P("This fishing was occasional rather than continuous. It appears in isolated episodes, usually one or a few trips at a time. The largest were a single Papahānaumokuākea trip in July and August 2024, with about 160 hours inside the expansion, and five trips between December 2022 and January 2023 with about 135 hours together. Of the 48 vessels involved, 8 fished inside closed areas on more than one trip, three of them both around Johnston and in Papahānaumokuākea. How far inside the boundaries it took place differs by monument (Figure 9). At Rose Atoll, half of the hours were fished within 5 km of the boundary and all within about 20 km. At Jarvis, half were within 12 km and almost all within 30 km. Around Johnston and in Papahānaumokuākea, the fishing reached much further in, with a median of 37 km and 24 km from the boundary, and 40% of the hours in the Johnston band and a third of those in the Papahānaumokuākea expansion were fished more than 50 km inside. The deepest cluster, in the north of the Papahānaumokuākea expansion around 27°N, was fished by two vessels between about 70 and 200 km inside the boundary. Across the four monuments, only about 5% of the hours were fished within 2 km of a boundary, where position error or drifting gear could explain them."),
  ...figure(F.closed_dist, "How far inside the boundary the fishing while closed took place: cumulative share of each monument's fishing hours while closed (total hours in the legend) against the distance inside its outer boundary, from exact AIS positions. Dashed line: all four monuments together. Shaded: within 2 km of the boundary."),
  P("Because GFW classifies fishing with a model, some of these positions could be transit wrongly classified as fishing. Overlaying them on all US transit from 2015 to September 2026 (Figure 10) shows that the main transit corridors run outside the closed areas, and none of the fishing falls on them. US vessels crossed the closed waters regularly, with about 15,000 hours of transit while they were closed, but fishing was detected in only 1 to 10% of the cells they crossed, and not at all around Howland and Baker or Kingman and Palmyra despite nearly 900 hours of transit there. In the cells where it was detected, transit over the whole period was only about one to five times the fishing hours, and 29% of the fishing hours in Papahānaumokuākea fall in cells with no transit at all. Misclassified transit would be a small fraction of the transit in the same cells, not of similar size, and would appear wherever vessels transit. As a further check, we looked at the speed distributions at which these same vessels transit (Figure 11) and excluded all fishing positions at those speeds. Even with this more conservative reading, about two thirds of the hours remain (Figure 12). Misclassified transit is therefore an unlikely explanation for most of these hours."),
  ...figure(F.closed_transit, "Fishing inside the closed areas and US transit. Blue outlines: 0.1° cells with US fishing while the area was closed (cells cut to the monument boundary). Purple: US non-fishing (transit) hours per 0.1° cell, 2015 - September 2026, on a linear scale. Panels: Johnston and Jarvis 50-200 nm bands, Rose Atoll, and the Papahānaumokuākea 2016 expansion and original monument."),
  ...figure(F.closed_speed, "Speed of the fishing inside closed areas compared with the same vessels' other activity: share of each group's hours per 0.5-knot speed bin, for positions from 24 hours before to 24 hours after each closed-area fishing episode (AIS, GFW fishing model). Groups: fishing inside the closed area, fishing elsewhere and movement without fishing (1 knot or more) by the same vessels. Dashed lines: medians. Green: speeds below which these vessels rarely transit (longliners 5.5 knots, purse seiners 5 knots), with the fishing hours inside the closed areas at those speeds."),
  ...figure(F.closed_speed_map, "Fishing inside the monuments while closed, by speed: each 0.1° cell coloured by the share of its fishing hours at speeds below which these vessels rarely transit (longliners below 5.5 knots, purse seiners below 5 knots), from light blue (little) to dark blue (all). Orange: cells with all their fishing at transit speeds (0%). Positions with a speed and no AIS gap over 12 hours, as in Figure 11; cells cut to the monument boundary."),
  P("These results are based on Global Fishing Watch (GFW) apparent fishing effort, a dataset widely used in peer-reviewed research. We use GFW's new version 5 data pipeline (pipe5), whose updated fishing detection model is more conservative than the previous version. It mainly removes false positives in ports, during transits, and when vessels are stopped or drifting (Global Fishing Watch, 2026). Even so, the results show apparent fishing, not confirmed violations. GFW cautions that its model trained on fishing-related activity, including searching and gear preparation, so its output is an indicator of apparent activity rather than proof that gear was deployed (Turner et al., 2025). As discussed above, position errors and drifting longline gear could account for fishing just inside a boundary, but only about 5% of the hours were within 2 km of one, and our checks make misclassified transit an unlikely explanation for most of the rest. The cases deep inside the closed areas, and those repeated by the same vessels, are the ones most worth further review by the responsible agencies."),
  P("The vessels involved in fishing inside the closed monument areas and their trips are listed in [[link to the supplementary CSV of closed-area fishing vessels and trips]]."),
];

// ---- 4. Trends in the US fleets and competition with other fleets -----------------------------------------------
const trends = [
  H1("4. Trends in the US fleets and competition with other fleets"),
  P("The US fleets fishing in the WCPFC Convention Area have declined over the last decade (Figure 13). The number of US drifting longliners with apparent fishing peaked at 161 in 2019 and fell to 138 in 2025, while their fishing effort in the Convention Area fell faster, from about 326,000 hours in 2019 to 175,000 hours in 2025, a decline of 46%. The US tuna purse seine fleet declined much more sharply. The number of active vessels fell from 28 in 2017 to 8 in 2025 and 3 in the first nine months of 2026, and their fishing effort from about 40,000 hours in 2018 to about 2,000 hours a year in 2024 and 2025. These longline figures include a few US albacore troll and pole-and-line vessels that GFW classifies as drifting longliners. They fish mainly in the South Pacific south of 25°S and account for about 5% of US longline fishing hours."),
  ...figure(F.vessels, "US vessels fishing in the WCPFC Convention Area per year: distinct US drifting longliners and tuna purse seiners with any apparent fishing. Numbers: purse seiners in selected years. 2015: incomplete AIS coverage; 2026: January - September."),
  P("To see whether other fleets took up the grounds the US fleets left, we compared US and non-US fishing within the US fishing grounds, defined for each gear as the one-degree cells where the US fleet fished at least 10 hours a year on average in 2016-2020 or in 2021-2025 (for longline, within 160°E - 150°W and 25°S - 45°N). These grounds (575 cells for longline and 704 for purse seine) hold over 99% of the US longline and 94% of the US purse seine fishing hours in those years. US longliners are the main fleet in their own grounds, with 55 to 68% of all longline fishing hours there each year (Figure 14). Non-US longline effort in these areas did not increase as US effort fell, but it also declined, by a similar amount. Between 2018 and 2025 it fell by 46%, from about 163,000 to 87,000 hours, while US effort fell by 42%. US purse seiners, in contrast, were always a minor part of the fishing in their grounds, at about 7 to 15% of the hours until 2023, falling to 3% in 2024 and 2025 as the US fleet nearly disappeared. Non-US purse seine effort in the same areas also fell sharply in our data, although less, by about 80% between 2018 and 2025 (from about 221,000 to 45,000 hours a year), against 96% for the US fleet."),
  ...figure(F.effort, "Fishing hours per year by US and non-US fleets in the US fishing grounds of each gear (WCPFC Convention Area): the one-degree cells where the US fleet of that gear fished at least 10 hours a year on average in 2016-2020 or in 2021-2025 (575 cells and over 99% of US longline hours, within 160°E - 150°W and 25°S - 45°N; 704 cells and 94% of US purse seine hours). Numbers: US fishing hours (thousands). Vessels with unknown flag left out. 2015: incomplete AIS coverage; 2026: January - September."),
  P("Comparing 2016-2020 with 2021-2025 area by area shows how the US fleets changed within their grounds (Figure 15). US longliners fished less across more than half of their former grounds, and in nearly all of those areas non-US longliners fished less too. US longliners also shifted part of their effort, mainly to waters south-west of Hawaiʻi, and also south of Johnston Atoll, where non-US longliners also increased their fishing. Areas where US effort fell while non-US effort rose (dark blue cells in Figure 15) are few and small, mostly north and north-east of Hawaiʻi, and accounted for only about 4% of the US longline fishing in 2016-2020. US purse seiners fished less across almost all of their grounds, nearly always where non-US purse seiners also fished less. The few areas where non-US effort rose while US effort fell had accounted for only about 2% of US purse seine fishing in 2016-2020, and lie mostly at the eastern edge of the grounds, near Jarvis and Kingman and Palmyra. In nearby areas of that same edge, both fleets also increased their fishing. Overall, the decline of the US fleets does not appear to come from non-US fleets moving into their grounds, but from the US fleets fishing less within them, with US longliners also moving part of their fishing to other areas within their grounds, such as south of Johnston Atoll. Note that this analysis covers only the WCPFC Convention Area. It does not include fishing east of 150°W, so any shift of US effort to those waters would not be captured here."),
  ...figure(F.change, "Change in US and non-US fishing in the US fishing grounds: each one-degree cell where the US fleet of each gear fished at least 10 hours a year in 2016-2020 or 2021-2025 (as in Figure 14), coloured by the change in US and non-US fishing hours per year between the two periods (more: 1.5 times or above; less: below 1/1.5; non-US \"less or none\" includes cells with no non-US fishing). Dark blue: US effort fell while non-US effort rose (longline: 26 cells, 4% of US fishing hours in 2016-2020; purse seine: 19 cells, 2%). Both maps share the same scale and east edge. Longline within 160°E - 150°W and 25°S - 45°N. East of the WCPFC boundary (dashed line) there are no data. GFW AIS data (BigQuery).", null, 8.0),
];

// ---- references ----------------------------------------------------------------------------------
const ref = (text) => new Paragraph({ children: runs(text), spacing: { after: 140 }, indent: { left: 360, hanging: 360 } });
const references = [
  H1("References"),
  ref("Global Fishing Watch. (2026). Version 5 data pipeline release. Retrieved December 2, 2026, from https://globalfishingwatch.org/platform-update/version-5-data-pipeline-release/"),
  ref("Kellner, J. B., Tetreault, I., Gaines, S. D., & Nisbet, R. M. (2007). Fishing the line near marine reserves in single and multispecies fisheries. Ecological Applications, 17(4), 1039-1051."),
  ref("Turner, J., Joo, R., Martín González, G., Brooks, W., Clavelle, T., & Kroodsma, D. (2025). Clarifying uses and misuses of Global Fishing Watch fishing data. ICES Journal of Marine Science, 82(9), fsaf167. https://doi.org/10.1093/icesjms/fsaf167"),
];


// ---- document -------------------------------------------------------------------------------------------------
const doc = new Document({
  creator: "emLab",
  title: "US Fishing In and Around the Pacific Marine National Monuments (draft)",
  styles: {
    default: { document: { run: { font: FONT, size: 21, color: INK } } },
    paragraphStyles: [
      { id: "Heading1", name: "Heading 1", basedOn: "Normal", next: "Normal", quickFormat: true,
        run: { font: FONT, size: 30, bold: true, color: ACCENT },
        paragraph: { spacing: { before: 360, after: 160 }, keepNext: true, outlineLevel: 0 } },
      { id: "Heading2", name: "Heading 2", basedOn: "Normal", next: "Normal", quickFormat: true,
        run: { font: FONT, size: 24, bold: true, color: INK },
        paragraph: { spacing: { before: 240, after: 120 }, keepNext: true, outlineLevel: 1 } },
    ],
  },
  numbering: { config: [{ reference: "bullets", levels: [{ level: 0, format: LevelFormat.BULLET, text: "•",
    alignment: AlignmentType.LEFT, style: { paragraph: { indent: { left: 360, hanging: 260 } } } }] }] },
  sections: [{
    properties: { page: { size: { width: 12240, height: 15840 }, margin: { top: 1300, bottom: 1300, left: 1440, right: 1440 } } },
    headers: { default: new Header({ children: [new Paragraph({ alignment: AlignmentType.RIGHT,
      children: [new TextRun({ text: "Draft, December 2026. Not for circulation.", size: 16, color: "8A96A0" })] })] }) },
    footers: { default: new Footer({ children: [new Paragraph({ alignment: AlignmentType.CENTER,
      children: [new TextRun({ children: [PageNumber.CURRENT], size: 16, color: "8A96A0" })] })] }) },
    children: [...titlePage, ...reopening, ...boundaries, ...closed, ...trends, ...references],
  }],
});

Packer.toBuffer(doc).then((buf) => { fs.writeFileSync(OUT, buf); console.log("wrote " + OUT); });
