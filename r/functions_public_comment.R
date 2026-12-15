# Functions for pipeline 03 (_targets_03_public_comment.R): analyses for the public comment.

# Readers ----

read_hi_ll_trips_csv <- function(path) {
  readr::read_csv(path, show_col_types = FALSE, col_types = readr::cols(ssvid = "c", trip_id = "c", vessel_id = "c",
                                                                       departure_anchorage_id = "c",
                                                                       arrival_anchorage_id = "c"))
}



# Hawaii longline trips ----

# Trips used and comparison groups (Honolulu dates):
# - kept: trips with positions, fully inside the analysis period, not overlapping another trip of the same
#   MMSI, and at least `min_days` long (shorter Honolulu to Honolulu "trips" are moves within the port)
# - group A: the 2025 reopening trips that fished in the Johnston band while it was open
# - group B: the other trips overlapping the reopening dates in 2025
# - group C: trips overlapping the same dates (month-day) in 2016-2024
# - reliable = distance and fishing are well measured: coverage >= `min_coverage` (share of the trip's time
#   with positions in our AIS table) and at most `max_edge_share` of the trip in stretches with both ends near
#   the eastern WCPFC boundary (likely outside WCPFC, east of 150W, where our AIS table has no positions).
#   Duration (port times) is complete for every trip.
prepare_hi_ll_trips <- function(raw, reopening_dates, min_days = 2, min_coverage = 0.5, max_edge_share = 0.1) {
  r0 <- format(as.Date(reopening_dates[1]), "%m-%d")
  r1 <- format(as.Date(reopening_dates[2]), "%m-%d")
  reopening_year <- as.integer(format(as.Date(reopening_dates[1]), "%Y"))
  raw |>
    dplyr::filter(pings > 0, complete_in_period, overlapping_trips == 0, duration_hours >= min_days * 24) |>
    dplyr::mutate(
      days = duration_hours / 24,
      dep = as.Date(departure_time, tz = "Pacific/Honolulu"),
      arr = as.Date(arrival_time, tz = "Pacific/Honolulu"),
      year = as.integer(format(dep, "%Y")),
      win_start = as.Date(paste0(year, "-", r0)),
      win_end = as.Date(paste0(year, "-", r1)),
      in_window = dep <= win_end & arr >= win_start,
      reopening_band = dplyr::coalesce(fishing_hours_jo_band_open, 0) > 0,
      group = dplyr::case_when(
        reopening_band ~ "A",
        in_window & year == reopening_year ~ "B",
        in_window & year >= 2016 & year < reopening_year ~ "C",
        TRUE ~ NA_character_
      ),
      edge_share = edge_bridged_hours / duration_hours,
      reliable = coverage >= min_coverage & edge_share <= max_edge_share,
      km_per_day = distance_km / days
    )
}

pc_group_labels <- c(
  A = "2025 reopening trips that fished in the Johnston band",
  B = "Other trips during the 2025 reopening dates",
  C = "Trips during the same dates in 2016-2024"
)
pc_group_fill <- c(A = "#c0392b", B = "grey65", C = "#5d8aa8")

pc_theme <- function(base_size = 11) {
  ggplot2::theme_minimal(base_size = base_size) +
    ggplot2::theme(plot.title.position = "plot", strip.text = ggplot2::element_text(face = "bold"),
                   panel.grid.minor = ggplot2::element_blank())
}

# Document version of the trip boxplots (pc_fig): all panels in one row, the legend in one row with short labels,
# text sized for the page
pc_boxplot_doc <- function(p, values, short, scales = "free_y") {
  # short panel names (the caption says which trips each panel uses), no trip counts under the boxes
  short_panel <- c(`Trip duration (days)` = "Duration (days)", `Distance travelled (km)` = "Distance (km)",
                   `Farthest from Honolulu (km)` = "Farthest (km)", `Apparent fishing hours per trip` = "Apparent fishing hours",
                   `Share of fishing in the band (%)` = "In area (%)",
                   `Share of the trip's fishing in the band (%)` = "In area (%)")
  lab <- function(x) { k <- sub("\n.*$", "", x); ifelse(k %in% names(short_panel), short_panel[k], x) }
  p$layers <- Filter(function(l) !inherits(l$geom, "GeomText"), p$layers)
  p + ggplot2::facet_wrap(~ panel, scales = scales, nrow = 1, labeller = ggplot2::as_labeller(lab)) +
    ggplot2::scale_fill_manual(values = values, labels = short, name = NULL) +
    ggplot2::guides(fill = ggplot2::guide_legend(nrow = 1)) +
    pc_theme(10) +
    ggplot2::theme(axis.text.x = ggplot2::element_blank(), panel.grid.major.x = ggplot2::element_blank(),
                   legend.position = "bottom", legend.justification = "center",
                   strip.text = ggplot2::element_text(face = "bold", size = 9),
                   axis.text.y = ggplot2::element_text(size = 9), legend.text = ggplot2::element_text(size = 9.5),
                   legend.key.size = grid::unit(10, "pt"), legend.key.spacing.x = grid::unit(3, "pt"),
                   legend.margin = ggplot2::margin(0, 0, 0, 0))
}

# Box statistics computed here (whiskers at the 5th and 95th percentiles), so that a few extreme trips do not
# stretch the axes: geom_boxplot(stat = "identity")
pc_box_stats <- function(long, ...) {
  long |>
    dplyr::group_by(...) |>
    dplyr::summarise(n = dplyr::n(), ymin = stats::quantile(v, 0.05), lower = stats::quantile(v, 0.25),
                     middle = stats::median(v), upper = stats::quantile(v, 0.75), ymax = stats::quantile(v, 0.95),
                     .groups = "drop")
}

# Boxplots of the three groups: duration (all trips), distance, farthest point from Honolulu and fishing
# hours (well-measured trips only). Group A drawn as points too. n per box under each box. Last panel: share of
# each reopening trip's fishing inside the reopened Johnston area, with the reopening trips split into two waves:
# A1 = left Honolulu before the reopening start, A2 = left on or after it.
# reopening_vessels_only = TRUE: groups B and C keep only the trips of the vessels that fished in the Johnston
# area during the reopening.
fig_pc_johnston_trips_boxplots <- function(d, reopening_dates, path, reopening_vessels_only = FALSE) {
  r0 <- as.Date(reopening_dates[1])
  g <- dplyr::filter(d, !is.na(group))
  if (reopening_vessels_only) g <- dplyr::filter(g, ssvid %in% unique(g$ssvid[g$group == "A"]))
  n_v <- length(unique(g$ssvid[g$group == "A"]))
  long <- dplyr::bind_rows(
    dplyr::transmute(g, group, panel = "Trip duration (days)\nall trips", v = days),
    dplyr::transmute(dplyr::filter(g, reliable), group, panel = "Distance travelled (km)\nwell-measured trips", v = distance_km),
    dplyr::transmute(dplyr::filter(g, reliable), group, panel = "Farthest from Honolulu (km)\nwell-measured trips", v = max_km_from_departure),
    dplyr::transmute(dplyr::filter(g, reliable), group, panel = "Apparent fishing hours per trip\nwell-measured trips", v = fishing_hours),
    # reopening trips only: share of each trip's fishing inside the reopened Johnston area
    dplyr::transmute(dplyr::filter(g, group == "A", reliable, fishing_hours > 0),
                     group = ifelse(dep < r0, "A1", "A2"),
                     panel = "Share of fishing in the band (%)\nwell-measured reopening trips",
                     v = 100 * fishing_hours_jo_band_open / fishing_hours)
  ) |>
    dplyr::mutate(panel = factor(panel, levels = unique(panel)), group = factor(group, levels = c("A", "A1", "A2", "B", "C")))
  st <- pc_box_stats(long, panel, group)
  fill <- c(pc_group_fill[["A"]], A1 = "#7f1d14", A2 = "#ec9488", pc_group_fill[c("B", "C")])
  names(fill)[1] <- "A"
  labels <- c(A = pc_group_labels[["A"]],
              A1 = sprintf("Reopening trips, first wave (left Honolulu before %s)", format(r0, "%b %d")),
              A2 = sprintf("Reopening trips, later (left on or after %s)", format(r0, "%b %d")),
              B = pc_group_labels[["B"]], C = pc_group_labels[["C"]])
  if (reopening_vessels_only) {
    labels[["B"]] <- sprintf("Other trips during the 2025 reopening dates, same %d vessels", n_v)
    labels[["C"]] <- sprintf("Trips during the same dates in 2016-2024, same %d vessels", n_v)
  }
  short <- c(A = "Reopening trips", A1 = "First wave", A2 = "Later", B = "Other 2025, same dates", C = "2016-24, same dates")
  # two plots side by side, each with its own legend: the trip panels (A, B, C) and the last panel (the two waves)
  one <- function(waves) {
    sel <- if (waves) c("A1", "A2") else c("A", "B", "C")
    lx <- dplyr::filter(long, group %in% sel) |> droplevels()
    sx <- dplyr::filter(st, group %in% sel) |> droplevels()
    set.seed(1)
    q <- ggplot2::ggplot(sx, ggplot2::aes(group, fill = group)) +
      ggplot2::geom_boxplot(ggplot2::aes(ymin = ymin, lower = lower, middle = middle, upper = upper, ymax = ymax),
                            stat = "identity", width = 0.6, alpha = 0.8) +
      ggplot2::geom_jitter(data = dplyr::filter(lx, group %in% c("A", "A1", "A2")), ggplot2::aes(group, v), width = 0.12,
                           height = 0, size = 1.3, colour = "grey15", inherit.aes = FALSE) +
      ggplot2::geom_text(ggplot2::aes(group, 0, label = paste0("n = ", scales::comma(n))), vjust = 1.6, size = 3,
                         colour = "grey30") +
      ggplot2::scale_y_continuous(labels = scales::label_comma(), expand = ggplot2::expansion(mult = c(0.12, 0.05))) +
      ggplot2::scale_fill_manual(values = fill[sel], labels = labels[sel], name = NULL) +
      ggplot2::expand_limits(y = 0) +
      ggplot2::facet_wrap(~ panel, scales = "free_y", nrow = 1) +
      ggplot2::labs(x = NULL, y = NULL) +
      pc_theme() +
      ggplot2::theme(axis.text.x = ggplot2::element_blank(), panel.grid.major.x = ggplot2::element_blank(),
                     legend.position = "bottom")
    if (waves) q <- q + ggplot2::guides(fill = ggplot2::guide_legend(ncol = 1))
    # document version: short labels, drawn at the printed size
    if (!gg_titles()) q <- pc_boxplot_doc(q, fill[sel], short[sel])
    q
  }
  p <- (one(FALSE) | one(TRUE)) + patchwork::plot_layout(widths = c(4.4, 1))
  if (gg_titles())
    p <- p + patchwork::plot_annotation(
      title = paste("Hawaii longline trips during the 2025 reopening vs other trips",
                    if (reopening_vessels_only) "of the same vessels" else ""),
      subtitle = paste("US drifting longliners, Honolulu to Honolulu, trips of 2 days or more (BigQuery, GFW AIS). Same dates = trips overlapping Apr 25 - Aug 8.",
                       "Boxes: median and 25th-75th percentiles, whiskers: 5th-95th percentiles. Points: the reopening trips.",
                       "Well-measured = AIS positions for at least half of the trip and no long stretch east of 150W (outside the WCPFC area, not in the AIS data).",
                       sep = "\n"))
  gg_save(p, path, if (gg_titles()) 12 else getOption("pihc.fig_width", 6.5), if (gg_titles()) 5.5 else 2.9, dpi = 150)
}




# Longline grounds: US vs non-US longliners (1 degree cells) ----
# Uses the map helpers of the report (r/functions_figures_gg.R: gg_crs, gg_sf, gg_land, gg_cells, gg_col, ...).

# Comparison area: where the US longline fleets fish (Hawaii and American Samoa) and around it, inside WCPFC:
# 160E - 150W, 25S - 45N (cells by their lower-left corner). East of 150W is outside WCPFC: no AIS data.
pc_box <- list(lon = c(160, -150), lat = c(-25, 45))
pc_fleets <- c(USA = "US longliners", foreign = "Non-US longliners")
pc_crs <- gg_crs(10, 180)


# Map layers, projected once: land, US EEZs, monuments, WCPFC boundary, extent of the comparison area
pc_map_layers <- function(land, eez_file, zones_file, wcpfc_file, crs = pc_crs) {
  eez <- sf::st_read(eez_file, quiet = TRUE)
  eez <- eez[eez$type == "eez", ]
  mon <- sf::st_read(zones_file, quiet = TRUE)
  mon <- mon[mon$layer == "monument", ]
  list(land = gg_land(land, crs), eez = gg_sf(eez, crs), mon = gg_sf(mon, crs),
       wcpfc = gg_sf(sf::st_read(wcpfc_file, quiet = TRUE), crs), ext = gg_ext(pc_box$lon, pc_box$lat, crs))
}
pc_map_geoms <- function(L) list(
  ggplot2::geom_sf(data = L$land, fill = gg_col$land, colour = gg_col$land_line, linewidth = 0.15, inherit.aes = FALSE),
  ggplot2::geom_sf(data = L$eez, fill = NA, colour = gg_col$eez, linewidth = 0.25, inherit.aes = FALSE),
  ggplot2::geom_sf(data = L$mon, fill = NA, colour = gg_col$mon, linewidth = 0.3, inherit.aes = FALSE),
  ggplot2::geom_sf(data = L$wcpfc, fill = NA, colour = gg_col$wcpfc, linewidth = 0.4, linetype = "22", inherit.aes = FALSE),
  ggplot2::coord_sf(crs = pc_crs, xlim = L$ext$x, ylim = L$ext$y, expand = FALSE)
)



# 3. Change map: early vs late period, US change x non-US change in each cell where US longliners fished
#    (two-variable colours). less / more = late below 1/`ratio` or above `ratio` times early, similar otherwise.
#    Cells with less than `min_h` hours per year in both periods: fleet absent (non-US absent counts as "less").
pc_bivar <- c(`1-1` = "#e8e8e8", `2-1` = "#ace4e4", `3-1` = "#5ac8c8", `1-2` = "#dfb0d6", `2-2` = "#a5add3",
              `3-2` = "#5698b9", `1-3` = "#be64ac", `2-3` = "#8c62aa", `3-3` = "#3b4994")

# Both gears in one figure with one shared legend: longline (tall frame) left, purse seine (wide frame) right on top of
# the legend.
# k_pc, h_pc: layout constants of the document version (longline panel width factor, extra height for the panel
# titles), tuned so that both maps share one scale at the printed size
fig_pc_change_maps <- function(grid_path, L, path, early = 2016:2020, late = 2021:2025, ratio = 1.5, min_h = 10,
                               k_pc = 1.06, h_pc = 0.12, leg_top = 0, leg_shift = -24,
                               # purse seine row height / its frame height: makes up for the purse seine title and axis,
                               # so both maps get the same scale (checked on the printed figure)
                               ps_row = 1.4,
                               # legend box (left, bottom, right, top, as shares of the space above the purse seine map)
                               leg_box = c(0.56, -0.36, 0.98, 1.12),
                               # boundary key (same units), left of the legend at the bottom
                               key_box = c(0.23, 0.66, 0.6, 1.08),
                               # same east edge as the purse seine frame (right-aligned, same scale), west edge cut to the data
                               ext_ll = list(lon = c(159.5, -141), lat = c(-25, 45)),
                               # purse seine frame cropped east-west to its cells (138E - 144W)
                               ext_ps = list(lon = c(136, -141), lat = c(-17, 13))) {
  one <- function(gr, ext) {
    g <- read_effort_grid_1deg_year(grid_path) |>
      dplyr::filter(gear == gr, flag_group %in% c("USA", "foreign")) |>
      dplyr::mutate(fleet = ifelse(flag_group == "USA", pc_fleets[["USA"]], pc_fleets[["foreign"]]))
    L$ext <- gg_ext(ext$lon, ext$lat, pc_crs)
    pc_change_map_parts(g, L, early, late, ratio, min_h)
  }
  ll <- one("longline", ext_ll); ps <- one("purse_seine", ext_ps)
  lab <- function(pt, ttl) pt$map + ggplot2::labs(
    title = ttl, subtitle = sprintf("Dark blue: %d cells, %s%% of US apparent fishing hours in %d-%d", pt$cells, pt$pct, min(early), max(early))) +
    ggplot2::theme(plot.title = ggplot2::element_text(face = "bold", size = if (gg_titles()) 12 else 10),
                   plot.subtitle = ggplot2::element_text(size = 9.5, colour = gg_col$ink2))
  # left column: shared legend (top) and purse seine map (bottom); right: the tall longline map
  # smaller legend box, larger text
  leg <- pc_change_legend(base = if (gg_titles()) 13 else 6.5) +
    ggplot2::labs(title = if (gg_titles()) "Change between the two periods") +
    ggplot2::theme(plot.title = ggplot2::element_text(face = "bold", size = 12))
  # short key to the colours discussed in the text, next to the legend
  key <- data.frame(y = 4:1, col = pc_bivar[c("1-3", "3-3", "3-1", "1-1")],
                    txt = c("Both fleets fished less", "US fished less,\nnon-US fished more",
                            "Both fleets fished more", "US fished more,\nnon-US less or none"))
  keyp <- ggplot2::ggplot(key) +
    ggplot2::geom_tile(ggplot2::aes(0, y, fill = I(col)), width = 0.5, height = 0.7) +
    ggplot2::geom_text(ggplot2::aes(0.45, y, label = txt), hjust = 0, size = 4.2, lineheight = 0.9, colour = gg_col$ink) +
    ggplot2::coord_cartesian(xlim = c(-0.3, 5), ylim = c(0.4, 4.6), expand = FALSE) +
    ggplot2::theme_void()
  # same map scale in both panels (same projection): panel widths and heights proportional to the projected frames;
  # the legend takes the height left above the purse seine map
  e_ll <- gg_ext(ext_ll$lon, ext_ll$lat, pc_crs); e_ps <- gg_ext(ext_ps$lon, ext_ps$lat, pc_crs)
  w_ll <- diff(e_ll$x); h_ll <- diff(e_ll$y); w_ps <- diff(e_ps$x); h_ps <- diff(e_ps$y)
  # top row: legend and colour key in the space west of the longline frame, longline map right-aligned with the purse
  # seine map; bottom row: purse seine map. Same east edge and the same scale in both maps.
  # legend: only the 3 x 3 box (the colour key `keyp` is not drawn)
  # document version: a spacer above the legend box, so its top lines up with the top of the longline map
  side <- if (gg_titles()) patchwork::wrap_plots(leg, patchwork::plot_spacer(), ncol = 1, heights = c(0.7, 2.05))
          else patchwork::wrap_plots(patchwork::plot_spacer(),
                                     leg + ggplot2::theme(plot.margin = ggplot2::margin(t = leg_shift, r = 4, b = 4, l = 4)),
                                     patchwork::plot_spacer(), ncol = 1,
                                     heights = c(leg_top + 0.001, 0.62, 2.13 - leg_top))
  # k: extra width for the longline panel, to make up for its latitude labels (same absolute width as in the wider
  # purse seine panel), so both maps end up at the same scale
  # document version (pc_fig): drawn at the printed width, so the label widths take a different share of the rows
  k <- if (gg_titles()) 1.045 else k_pc
  # left column: legend over the purse seine map; right column: the longline map. Both maps end at the same bottom
  # line and keep the same scale (column widths proportional to the frame widths, purse seine height to its frame)
  # small key of the boundaries drawn by pc_map_geoms(), one per line, left of the colour legend
  bk <- data.frame(y = 3:1, lab = c("Monuments", "US EEZs", "WCPFC boundary"),
                   col = c(gg_col$mon, gg_col$eez, gg_col$wcpfc), lt = c("solid", "solid", "22"), lw = c(0.3, 0.25, 0.4))
  bnd_key <- ggplot2::ggplot(bk) +
    ggplot2::geom_segment(ggplot2::aes(x = 0, xend = 0.12, y = y, yend = y, colour = col, linetype = lt, linewidth = lw)) +
    ggplot2::geom_text(ggplot2::aes(x = 0.16, y = y, label = lab), hjust = 0, size = 6 / ggplot2::.pt, colour = gg_col$ink2) +
    ggplot2::scale_colour_identity() + ggplot2::scale_linetype_identity() + ggplot2::scale_linewidth_identity() +
    ggplot2::coord_cartesian(xlim = c(0, 1), ylim = c(0.4, 3.6), expand = FALSE) +
    ggplot2::theme_void()
  # one flat layout, so the widths and heights apply to the map panels themselves: same scale in both maps
  p <- patchwork::wrap_plots(A = patchwork::plot_spacer() + patchwork::inset_element(leg, leg_box[1], leg_box[2], leg_box[3], leg_box[4]) +
                               patchwork::inset_element(bnd_key, key_box[1], key_box[2], key_box[3], key_box[4]), B = lab(ps, "Purse seine") + ggplot2::scale_y_continuous(breaks = seq(-20, 10, 10)), C = lab(ll, "Drifting longline"),
                             design = "AC\nBC", widths = c(w_ps, w_ll), heights = c(h_ll - ps_row * h_ps, ps_row * h_ps)) +
    patchwork::plot_annotation(
      title = "Change in US and non-US fishing in the US fishing grounds",
      subtitle = sprintf(paste("Each one-degree cell where the US fleet of each gear fished at least %d h a year in %d-%d or %d-%d: change in US vs non-US",
                               "apparent fishing hours per year between the two periods (more = x%.1f or above, less = below 1/%.1f). GFW AIS (BigQuery).",
                               "Longline within 160°E-150°W and 25°S-45°N. East of the WCPFC boundary (dashed line) there are no data.", sep = "\n"),
                         min_h, min(early), max(early), min(late), max(late), ratio, ratio),
      theme = gg_theme(11))
  W <- if (gg_titles()) 13 else pc_width()
  H <- W * h_ll / (w_ps + k * w_ll) + if (gg_titles()) 1.9 else h_pc # + titles
  gg_save(p, path, W, H, dpi = 150)
  path
}

# gear: "longliners" (default) or "purse seiners", for the titles; g needs fleet = pc_fleets[["USA"]] for the US rows
# Parts of a change map (map, legend, numbers of the dark blue cells), shared by the one-gear and two-gear figures
pc_change_map_parts <- function(g, L, early = 2016:2020, late = 2021:2025, ratio = 1.5, min_h = 10) {
  d <- g |>
    dplyr::filter(year %in% c(early, late)) |>
    dplyr::mutate(per = ifelse(year %in% early, "e", "l"), f = ifelse(fleet == pc_fleets[["USA"]], "us", "fo")) |>
    dplyr::group_by(f, per, lon = lon1, lat = lat1) |>
    # hours per year in each period (the two periods can differ in length)
    dplyr::summarise(h = sum(fishing_hours) / ifelse(per[1] == "e", length(early), length(late)), .groups = "drop") |>
    tidyr::pivot_wider(names_from = c(f, per), values_from = h, values_fill = 0)
  for (k in c("us_e", "us_l", "fo_e", "fo_l")) if (!k %in% names(d)) d[[k]] <- 0
  cls <- function(e, l) dplyr::case_when(pmax(e, l) < min_h ~ NA_integer_, l > ratio * e ~ 3L, l < e / ratio ~ 1L, TRUE ~ 2L)
  d <- d |>
    dplyr::mutate(us = cls(us_e, us_l), fo = dplyr::coalesce(cls(fo_e, fo_l), 1L)) |>
    dplyr::filter(!is.na(us)) |>
    # x = non-US (1 less or none, 2 similar, 3 more), y = US decline (1 more, 2 similar, 3 less)
    dplyr::mutate(key = paste0(fo, "-", 4L - us))
  hi <- dplyr::filter(d, key == "3-3")
  cs <- gg_cell_size(1, pc_crs)
  x <- gg_cells(dplyr::mutate(d, h = 1), 1, pc_crs)
  map <- ggplot2::ggplot() +
    ggplot2::geom_tile(data = x, ggplot2::aes(x, y, fill = key), width = cs[1], height = cs[2], show.legend = FALSE) +
    pc_map_geoms(L) +
    ggplot2::scale_fill_manual(values = pc_bivar) +
    ggplot2::labs(x = NULL, y = NULL) + gg_theme(10)
  list(map = map, leg = pc_change_legend(), cells = nrow(hi), pct = round(100 * sum(hi$us_e) / sum(d$us_e)))
}

pc_change_legend <- function(base = 9) {
  leg_d <- expand.grid(fo = 1:3, usd = 1:3) |> dplyr::mutate(key = paste0(fo, "-", usd))
  leg <- ggplot2::ggplot(leg_d, ggplot2::aes(fo, usd, fill = key)) +
    ggplot2::geom_tile(show.legend = FALSE) +
    ggplot2::scale_fill_manual(values = pc_bivar) +
    ggplot2::scale_x_continuous(breaks = 1:3, labels = c("less\nor none", "similar", "more"), expand = c(0, 0)) +
    ggplot2::scale_y_continuous(breaks = 1:3, labels = c("more", "similar", "less"), expand = c(0, 0)) +
    ggplot2::labs(x = "Foreign effort  →", y = "US effort  →") +
    ggplot2::coord_equal() + gg_theme(base) + ggplot2::theme(panel.grid = ggplot2::element_blank())
}




# Supplementary vessel and trip lists ----

# Trips of the monument fishing table (pipeline 02 download, rows with a trip_id) as a BigQuery ARRAY<STRUCT>
# literal, plus the constant list of dates they cover, for sql/public_comment_monument_fishing_trips.sql
monument_trips_sql <- function(monument_fishing) {
  t <- monument_fishing |>
    dplyr::filter(!is.na(trip_id)) |>
    dplyr::distinct(trip_id, ssvid, departure_time, arrival_time)
  f <- function(x) format(x, "%Y-%m-%d %H:%M:%S", tz = "UTC")
  trips <- paste0("[", paste(sprintf(
    'STRUCT("%s" AS trip_id, "%s" AS ssvid, TIMESTAMP "%s" AS departure_time, TIMESTAMP "%s" AS arrival_time)',
    t$trip_id, t$ssvid, f(t$departure_time), f(t$arrival_time)), collapse = ",\n"), "]")
  dates <- sort(unique(unlist(lapply(seq_len(nrow(t)), function(i)
    as.character(seq(as.Date(t$departure_time[i], tz = "UTC"), as.Date(t$arrival_time[i], tz = "UTC"), by = "day"))))))
  list(trips = trips, dates = paste0("[", paste(sprintf('DATE "%s"', dates), collapse = ","), "]"))
}

read_monument_fishing_trips_csv <- function(path) {
  readr::read_csv(path, show_col_types = FALSE, col_types = readr::cols(
    trip_id = "c", area_id = "c", area_status = "c", first_fishing = "T", last_fishing = "T", .default = "d"))
}

# One row per vessel x monument area x trip x area status (from the monument fishing table, identifiers from the
# vessel registry as in the report tables), with:
# - the first and last fishing position inside the area (UTC)
# - fishing positions and hours inside the area, and on the rest of the trip (outside: every other fishing position
#   of the trip, including any in other monument areas or in the same area with the other status)
# - conservative hours: positions below the transit speed of the gear, with a speed and no AIS gap over 12 h
#   (as in the speed figures of the fishing inside closed areas)
# - ais_coverage_pct: share of the trip's time (port to port) with AIS positions, % (capped at 100), and
#   well_measured (coverage >= 50% and at most 10% of the trip in gaps near the eastern WCPFC boundary, as in the
#   trip figures, prepare_hi_ll_trips())
# Check: conservative hours inside are at most the time from the first to the last fishing position inside + 12 h
# (a fishing position's hours run back to the previous position, at most 12 h for the conservative ones); rows
# that break it are reported.
build_monument_fishing_trip_list <- function(monument_fishing, trip_fishing, ident, min_coverage = 0.5,
                                             max_edge_share = 0.1, max_gap_hours = 12) {
  mf <- finalize_identity(match_identity_by_time(dplyr::filter(monument_fishing, !is.na(trip_id)), ident,
                                                 "first_fishing_ping", "last_fishing_ping"))
  key <- c("trip_id", "area_id", "area_status")
  totals <- trip_fishing |>
    dplyr::group_by(trip_id) |>
    dplyr::summarise(dplyr::across(c(fishing_pings, fishing_hours, fishing_hours_conservative), sum, .names = "trip_{.col}"),
                     duration_hours = dplyr::first(duration_hours), coverage = dplyr::first(coverage),
                     edge_bridged_hours = dplyr::first(edge_bridged_hours), .groups = "drop")
  ins <- dplyr::filter(trip_fishing, !is.na(area_id)) |>
    dplyr::select(dplyr::all_of(key), first_fishing, last_fishing, fishing_pings_inside = fishing_pings,
                  fishing_hours_inside = fishing_hours, fishing_hours_inside_conservative = fishing_hours_conservative)
  out <- mf |>
    dplyr::select(ssvid, shipname, callsign, imo, vessel_class, area_id, area_status, trip_id, departure_time,
                  departure_port, departure_iso3, arrival_time, arrival_port, arrival_iso3) |>
    dplyr::left_join(ins, by = key) |>
    dplyr::left_join(totals, by = "trip_id") |>
    dplyr::mutate(
      fishing_pings_outside = trip_fishing_pings - fishing_pings_inside,
      fishing_hours_outside = trip_fishing_hours - fishing_hours_inside,
      fishing_hours_outside_conservative = trip_fishing_hours_conservative - fishing_hours_inside_conservative,
      ais_coverage_pct = round(100 * pmin(coverage, 1)),
      well_measured = coverage >= min_coverage & edge_bridged_hours / duration_hours <= max_edge_share
    ) |>
    dplyr::transmute(ssvid, shipname, callsign, imo, vessel_class, area_id, area_status, trip_id,
                     departure_time, departure_port, departure_iso3, arrival_time, arrival_port, arrival_iso3,
                     first_fishing_inside = first_fishing, last_fishing_inside = last_fishing,
                     fishing_pings_inside, fishing_hours_inside = round(fishing_hours_inside, 2),
                     fishing_hours_inside_conservative = round(fishing_hours_inside_conservative, 2),
                     fishing_pings_outside, fishing_hours_outside = round(fishing_hours_outside, 2),
                     fishing_hours_outside_conservative = round(fishing_hours_outside_conservative, 2),
                     ais_coverage_pct, well_measured) |>
    dplyr::arrange(area_id, first_fishing_inside)
  if (anyNA(out$fishing_pings_inside)) stop("Monument fishing rows not found in the trip fishing query")
  span <- as.numeric(difftime(out$last_fishing_inside, out$first_fishing_inside, units = "hours"))
  bad <- out[out$fishing_hours_inside_conservative > span + max_gap_hours, ]
  if (nrow(bad)) warning(nrow(bad), " rows with conservative hours inside above span + ", max_gap_hours, " h: ",
                         paste(bad$trip_id, collapse = ", "))
  out
}

# The two supplementary lists of the public comment: the 2025 reopening (PIHMNM 50-200 nm areas while open) and
# the fishing inside the monuments while closed. Returns the two CSV paths.
write_supplementary_trip_lists <- function(trip_list, dir) {
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  # trip_id left out: an internal GFW key, of no use to readers (each row is one trip)
  fmt <- function(d) dplyr::mutate(d, dplyr::across(where(~ inherits(.x, "POSIXct")),
                                                    ~ format(.x, "%Y-%m-%d %H:%M:%S", tz = "UTC"))) |>
    dplyr::select(-trip_id)
  p <- c(reopening = file.path(dir, "reopening_2025_vessels_trips.csv"),
         closed = file.path(dir, "closed_area_fishing_vessels_trips.csv"))
  # reopening: every fishing in any PIHMNM 50-200 nm area while open (Johnston, Jarvis, Wake)
  readr::write_csv(fmt(dplyr::filter(trip_list, grepl("^PIHMNM-.*-expansion$", area_id), area_status == "open")),
                   p[["reopening"]], na = "")
  readr::write_csv(fmt(dplyr::filter(trip_list, area_status == "closed")), p[["closed"]], na = "")
  unname(p)
}

# Where each fleet fished, one gear per figure: mean apparent fishing hours per year in each 1 degree cell in
# `early` and `late`, US and non-US, plus the change (late - early) for each fleet. Same grid and frames as the
# change maps (fig_pc_change_maps), all cells in the frame (not only the US grounds). Both fleets share the colour
# scales: one for the two periods (capped at the `cap_q` quantile of the non-zero cells in the frame, top label "+"),
# one diverging for the change (symmetric, capped the same way), both pseudo-log (see below).
# rows = "period": columns US / non-US, rows 2016-2020 / 2021-2025 / change, legends under each column (wide frame);
# rows = "fleet": rows US / non-US, columns 2016-2020 / 2021-2025 / change, legends right of each row (tall frame).
fig_pc_fleet_period_maps <- function(grid_path, L, path, gear = c("longline", "purse_seine"), ext,
                                     early = 2016:2020, late = 2021:2025, rows = c("period", "fleet"),
                                     cap_q = 0.98, log = FALSE, width = NULL, height) {
  gear <- match.arg(gear); rows <- match.arg(rows)
  L$ext <- gg_ext(ext$lon, ext$lat, pc_crs)
  per_lab <- c(e = sprintf("%d-%d", min(early), max(early)), l = sprintf("%d-%d", min(late), max(late)), d = "change")
  fl_lab <- c(us = "US fleet", fo = "Foreign fleet")
  # every cell inside the frame (no 160E-150W longline box: the frame reaches 141W, and the WCPFC area south of 4S
  # reaches 130W)
  d <- read_effort_grid_1deg_year(grid_path, box = FALSE) |>
    dplyr::filter(gear == !!gear, flag_group %in% c("USA", "foreign"), year %in% c(early, late)) |>
    dplyr::mutate(per = ifelse(year %in% early, "e", "l"), f = ifelse(flag_group == "USA", "us", "fo")) |>
    dplyr::group_by(f, per, lon = lon1, lat = lat1) |>
    dplyr::summarise(h = sum(fishing_hours) / ifelse(per[1] == "e", length(early), length(late)), .groups = "drop") |>
    tidyr::pivot_wider(names_from = per, values_from = h, values_fill = 0) |>
    dplyr::mutate(d = l - e)
  p <- gg_proj(d$lon + 0.5, d$lat + 0.5, pc_crs); d$x <- p[, 1]; d$y <- p[, 2]
  d <- d[d$x >= L$ext$x[1] & d$x <= L$ext$x[2] & d$y >= L$ext$y[1] & d$y <= L$ext$y[2], ]
  cs <- gg_cell_size(1, pc_crs)
  lab_cap <- function(cap) function(x) {
    l <- scales::comma(x)
    ifelse(abs(x - cap) < 1e-9, paste0(l, "+"), ifelse(abs(x + cap) < 1e-9, paste0("-", scales::comma(cap), "+"), l))
  }
  vertical <- rows == "fleet"
  # horizontal colour bars, title on the left of the bar
  # (longline change legend: under one narrow column, so a shorter bar)
  bar <- function(title, short = FALSE) ggplot2::guide_colourbar(
    title = title, title.position = "left", title.vjust = 0.9, direction = "horizontal",
    barwidth = grid::unit(if (short) 7 else if (vertical) 9 else 8, "lines"), barheight = grid::unit(0.6, "lines"),
    theme = ggplot2::theme(legend.frame = ggplot2::element_rect(colour = "black", linewidth = 0.3),
                           legend.ticks = ggplot2::element_line(colour = "black", linewidth = 0.3)))
  # change: colours of the grounds change maps (pc_bivar), pink (less) to teal (more)
  div <- c(pc_bivar[["1-3"]], "#cf8ac1", pc_bivar[["1-2"]], "#f7f7f7", pc_bivar[["2-1"]], "#83d6d6", pc_bivar[["3-1"]])
  # one scale per gear, shared by both fleets, on a pseudo-log axis (linear near 0, log above `sigma` hours) so the
  # small US purse seine effort stays visible next to the non-US effort; caps from both fleets' cells
  sigma <- 5
  cap_e <- signif(stats::quantile(c(d$e[d$e > 0], d$l[d$l > 0]), cap_q), 1)
  cap_d <- signif(stats::quantile(abs(d$d[d$d != 0]), cap_q), 1)
  # log = FALSE: linear scales (the small US purse seine effort then barely shows)
  tr <- if (log) scales::pseudo_log_trans(sigma = sigma, base = 10) else scales::identity_trans()
  dec <- c(10, 100, 1000, 10000)
  br_e <- if (log) c(0, dec[dec >= 100 & dec < cap_e * 0.6], cap_e) else c(0, cap_e / 2, cap_e)
  br_d <- if (log) c(-cap_d, -100, 0, 100, cap_d) else c(-cap_d, -cap_d / 2, 0, cap_d / 2, cap_d)
  fill_e <- ggplot2::scale_fill_gradientn(colours = gg_blues, limits = c(0, cap_e), oob = scales::squish, transform = tr,
                                          breaks = br_e, labels = lab_cap(cap_e),
                                          guide = bar("Apparent fishing hours\nper year"))
  fill_d <- ggplot2::scale_fill_gradientn(colours = div, values = scales::rescale(c(-1, -0.6, -0.2, 0, 0.2, 0.6, 1)),
                                          limits = c(-cap_d, cap_d), oob = scales::squish, transform = tr,
                                          breaks = br_d, labels = lab_cap(cap_d),
                                          guide = bar("Change, apparent fishing\nhours per year", short = vertical))
  # small one-line key of the boundaries drawn by pc_map_geoms(), under the colour bars
  # starts under the left edge of the "Apparent fishing hours per year" legend title
  k0 <- if (vertical) 0.037 else 0.047
  key <- data.frame(x = k0 + c(0, 0.105, 0.2), lab = c("Monuments", "US EEZs", "WCPFC boundary"),
                    col = c(gg_col$mon, gg_col$eez, gg_col$wcpfc), lt = c("solid", "solid", "22"), lw = c(0.3, 0.25, 0.4))
  key_plot <- ggplot2::ggplot(key) +
    ggplot2::geom_segment(ggplot2::aes(x = x, xend = x + 0.018, y = 0, yend = 0, colour = col, linetype = lt, linewidth = lw)) +
    ggplot2::geom_text(ggplot2::aes(x = x + 0.023, y = 0, label = lab), hjust = 0, size = 6 / ggplot2::.pt,
                       colour = gg_col$ink2) +
    ggplot2::scale_colour_identity() + ggplot2::scale_linetype_identity() + ggplot2::scale_linewidth_identity() +
    ggplot2::scale_x_continuous(limits = c(0, 1), expand = c(0, 0)) + ggplot2::scale_y_continuous(limits = c(-1, 1)) +
    ggplot2::theme_void()
  panel <- function(fl, per) {
    x <- d[d$f == fl, ]
    if (per == "d") { x <- x[x$d != 0, ]; x$v <- x$d; fill <- fill_d }
    else { x$v <- x[[per]]; x <- x[x$v > 0, ]; fill <- fill_e }
    ggplot2::ggplot(x) +
      ggplot2::geom_tile(ggplot2::aes(x, y, fill = v), width = cs[1], height = cs[2]) +
      fill + pc_map_geoms(L) +
      ggplot2::labs(x = NULL, y = NULL, title = sprintf("%s (%s)", fl_lab[[fl]], per_lab[[per]])) +
      gg_theme(9) +
      ggplot2::theme(panel.background = ggplot2::element_rect(fill = gg_col$ocean), panel.grid = ggplot2::element_blank(),
                     plot.title = ggplot2::element_text(face = "bold", size = 9.5),
                     axis.text = ggplot2::element_text(size = 7), legend.title = ggplot2::element_text(size = 8),
                     legend.text = ggplot2::element_text(size = 7))
  }
  P <- list(us = lapply(c(e = "e", l = "l", d = "d"), function(per) panel("us", per)),
            fo = lapply(c(e = "e", l = "l", d = "d"), function(per) panel("fo", per)))
  leg_theme <- ggplot2::theme(legend.position = "bottom", legend.direction = "horizontal",
                              legend.title = ggplot2::element_text(size = 7, lineheight = 0.95, margin = ggplot2::margin(r = 6)),
                              legend.text = ggplot2::element_text(size = 7, margin = ggplot2::margin(t = 3)))
  if (vertical) {
    # rows US / non-US; both legends in one strip under the maps (hours per year under the period maps, the
    # change further right, toward the change maps); one strip so the change legend can be wider than its column
    p <- patchwork::wrap_plots(P$us$e, P$us$l, P$us$d, patchwork::guide_area(), P$fo$e, P$fo$l, P$fo$d, key_plot,
                               design = "ABC\nEFG\nDDD\nHHH", heights = c(1, 1, 0.13, 0.04), guides = "collect") & leg_theme &
      ggplot2::theme(legend.spacing.x = grid::unit(40, "pt"))
  } else {
    # columns US / non-US; the two legends side by side under the maps, well apart
    p <- patchwork::wrap_plots(P$us$e, P$fo$e, P$us$l, P$fo$l, P$us$d, P$fo$d, patchwork::guide_area(), key_plot,
                               design = "AB\nCD\nEF\nGG\nHH", heights = c(1, 1, 1, 0.22, 0.12), guides = "collect") &
      leg_theme & ggplot2::theme(legend.spacing.x = grid::unit(30, "pt"), legend.box.spacing = grid::unit(10, "pt"))
  }
  if (gg_titles())
    p <- p + patchwork::plot_annotation(
      title = sprintf("Where US and non-US %s fished, %s and %s", if (gear == "longline") "drifting longliners" else "purse seiners",
                      per_lab[["e"]], per_lab[["l"]]),
      subtitle = paste("Mean apparent fishing hours per year in each 1° cell, and the change between the two periods (pink: less, teal: more). One colour scale for both fleets.",
                       "GFW AIS (BigQuery), vessels with unknown flag left out.",
                       "East of the WCPFC boundary (dashed line) there are no data."),
      theme = gg_theme(11))
  gg_save(p, path, if (is.null(width)) pc_width() else width, height, dpi = 150)
  path
}
