# ggplot2 figures for the Q1 slides --------------------------------------------------------------
# Maps use coord_sf with ggplot's default graticule axes, in an equirectangular projection centred on
# the Pacific (so it draws in one piece). Insets are drawn the standard way: a box on the parent map,
# connector lines, and the zoomed map as an inset panel. All figures share one palette:
#   gear:  drifting longline blue, tuna purse seine orange
#   areas: monuments red, rest of US EEZs mustard, other EEZs taupe, high seas green (same colours as the map lines)
#   rings: purples (10/25/50 km outside a monument)
# Map legends only list what can be seen in that map.

# gear: teal longline, gold purse seine (blues = fishing effort on maps, red = inside the monuments)
gg_col <- list(ll = "#00897b", ps = "#e0a800", ink = "#12202a", ink2 = "#4b5a64", ocean = "#f3f6f8",
               land = "#d8d4cb", land_line = "#b9b3a6", ring = "#9aa7b0", shade = "#e3eff4", connector = "#8a96a0",
               mon = "#c0392b", eez = "#a68a63", eez_fill = "#d8c3a5", other = "#e07b39", hs = "#8e5aa8", hs_area = "#8e5aa8", wcpfc = "#4b5a64", total = "#3d4650") # US EEZs browns, other EEZs orange, high seas purple
gg_area <- c(PIHMNM = gg_col$mon, `Rest of US EEZs` = gg_col$eez_fill, `Other EEZs` = gg_col$other, `High seas` = gg_col$hs_area)
# buffer areas in greys, darkest closest to the monument (bars and map outlines)
gg_rings <- c(`0-10 km` = "#4f5862", `10-25 km` = "#8d959d", `25-50 km` = "#c5cacf")
# drifting longline ramp of Figure 2.1 (fig_bq_where_fleet_map), for maps that show only (or almost only) longline fishing
gg_ll_ramp <- grDevices::colorRampPalette(c("#f2f2f2", gg_col$ll, "#101010"))(11)[2:8]
gg_ps_ramp <- grDevices::colorRampPalette(c("#f2f2f2", gg_col$ps, "#101010"))(11)[2:8]
gg_gear_ramp <- list(longline = gg_ll_ramp, purse_seine = gg_ps_ramp)
gg_blues <- c("#dbe9fb", "#b3d1f6", "#7fb1ee", "#4a90e2", "#2a6fc4", "#1a5199", "#0d366b")
gg_reds <- c("#f7c4be", "#ec8f86", "#de5a4f", "#c0392b", "#7f1d14")
gg_gear <- c(longline = "Drifting longline", purse_seine = "Tuna purse seine")
gg_gear_col <- c(`Drifting longline` = gg_col$ll, `Tuna purse seine` = gg_col$ps)
gg_mon_names <- c(PIHMNM = "PIHMNM", RAMNM = "Rose Atoll", PMNM = "Papahānaumokuākea")
gg_window <- as.Date(c("2025-04-25", "2025-08-09"))

gg_theme <- function(base = 12) {
  ggplot2::theme_bw(base_size = base) +
    ggplot2::theme(panel.grid = ggplot2::element_line(colour = "#e3e8eb", linewidth = 0.25),
                   plot.title = ggplot2::element_text(face = "bold", colour = gg_col$ink, size = ggplot2::rel(1)),
                   plot.subtitle = ggplot2::element_text(colour = gg_col$ink2, size = ggplot2::rel(0.82)),
                   axis.text = ggplot2::element_text(colour = gg_col$ink2), axis.title = ggplot2::element_text(colour = gg_col$ink2),
                   strip.background = ggplot2::element_rect(fill = "#eef2f4", colour = NA),
                   strip.text = ggplot2::element_text(face = "bold", hjust = 0, colour = gg_col$ink),
                   legend.position = "bottom", legend.justification = "left",
                   legend.title = ggplot2::element_text(size = ggplot2::rel(0.85), colour = gg_col$ink2),
                   legend.text = ggplot2::element_text(size = ggplot2::rel(0.8), colour = gg_col$ink2),
                   legend.margin = ggplot2::margin(0, 0, 0, 0), legend.box.margin = ggplot2::margin(0, 0, 0, 0))
}
gg_bars_theme <- function() ggplot2::theme(panel.grid.minor = ggplot2::element_blank(), panel.grid.major.x = ggplot2::element_blank())
# monthly x axis: year labels centred on each year, ticks and light grid lines at the year boundaries
gg_month_axis <- function() list(
  ggplot2::scale_x_date(limits = as.Date(c("2015-01-01", "2026-10-01")), expand = c(0, 0),
                        breaks = seq(as.Date("2015-07-01"), as.Date("2026-07-01"), by = "year"),
                        labels = function(x) ifelse(format(x, "%Y") == "2015", "2015*", format(x, "%Y")),
                        minor_breaks = seq(as.Date("2015-01-01"), as.Date("2026-01-01"), by = "year"),
                        guide = ggplot2::guide_axis(minor.ticks = TRUE)),
  ggplot2::theme(axis.ticks.length.x = grid::unit(0, "pt"), axis.minor.ticks.length.x = grid::unit(5, "pt"),
                 panel.grid.major.x = ggplot2::element_blank(),
                 panel.grid.minor.x = ggplot2::element_line(colour = "#e3e8eb", linewidth = 0.3)))
# reopening window drawn in front of the data (translucent, dashed edges), so it can't hide behind areas
# the whole months touched by the reopening are shaded (monthly bars span whole months; April and August
# are partial: Apr 25-30 and Aug 1-8); no lines at the exact dates, since a monthly bar cannot be split
gg_window_front <- function() list(
  ggplot2::annotate("rect", xmin = as.Date("2025-04-01"), xmax = as.Date("2025-09-01"), ymin = -Inf, ymax = Inf, fill = "#5b8db8", alpha = 0.18))
# trim = TRUE crops the white margins (ImageMagick), so figures placed side by side on a slide sit close together
# ---- Public comment figures ----
# pc_fig(expr, width): draws a figure for the public comment document. The overall title, subtitle and notes are left
# out (the document caption describes them) and the figure is saved `width` inches wide (height scaled to keep its
# shape) at 300 dpi, so that it prints at about its own size and the text keeps its point size. The figure functions
# check gg_titles() for titles that are part of a panel; gg_save() does the rest.
gg_titles <- function() isTRUE(getOption("pihc.fig_titles", TRUE))
pc_width <- function() getOption("pihc.fig_width")
# Report figures whose caption already says everything in the title and subtitle: titles out, size unchanged
no_titles <- function(expr) {
  op <- options(pihc.strip_titles = TRUE)
  on.exit(options(op))
  expr
}
pc_fig <- function(expr, width) {
  op <- options(pihc.fig_titles = FALSE, pihc.fig_width = width)
  on.exit(options(op))
  expr
}
# Overall title, subtitle and caption out (a patchwork keeps its panel titles but loses the panel subtitles)
gg_strip_titles <- function(p) {
  if (inherits(p, "patchwork")) {
    p <- p & ggplot2::labs(subtitle = NULL, caption = NULL)
    p + patchwork::plot_annotation(title = NULL, subtitle = NULL, caption = NULL)
  } else p + ggplot2::labs(title = NULL, subtitle = NULL, caption = NULL)
}

gg_save <- function(p, path, w, h, dpi = 160, trim = FALSE, note = FALSE) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  if (isTRUE(getOption("pihc.strip_titles"))) p <- gg_strip_titles(p)
  if (!gg_titles()) {
    p <- gg_strip_titles(p)
    if (!is.null(pc_width())) { h <- h * pc_width() / w; w <- pc_width() }
    dpi <- 300; note <- FALSE; trim <- TRUE
  }
  if (note) {
    cap <- ggplot2::theme(plot.caption = ggplot2::element_text(size = 10, colour = gg_col$ink2, hjust = 0))
    p <- if (inherits(p, "patchwork")) p + patchwork::plot_annotation(caption = gg_2015_note, theme = cap)
         else p + ggplot2::labs(caption = gg_2015_note) + cap
  }
  ggplot2::ggsave(path, p, width = w, height = h, dpi = dpi, bg = "white")
  # shortcut: no trim where ImageMagick is missing (the offline Mac); install it to trim the white margins
  if (trim && !nzchar(Sys.which("convert"))) { warning("ImageMagick convert not found: ", path, " not trimmed"); trim <- FALSE }
  if (trim && system2("convert", shQuote(c(path, "-trim", "+repage", "-bordercolor", "white", "-border", "8", path))) != 0)
    stop("convert failed trimming ", path)
  path
}
# yearly axes: the data end in September 2026
gg_year_labels <- function(x) ifelse(x == "2026", "2026\n(Jan-Sep)", ifelse(x == "2015", "2015*", x))
# footnote for every chart with a 2015 axis label
gg_2015_note <- "* 2015: incomplete AIS coverage (AIS required on US fishing vessels ≥ 65 ft from March 2016)"
gg_year_axis <- function() ggplot2::scale_x_discrete(labels = gg_year_labels)
gg_num <- function(x) ifelse(x == 0, "0", ifelse(x < 10, formatC(x, format = "f", digits = 1), scales::comma(x, 1)))

# ---- projection helpers ----
gg_crs <- function(lat_ts = 0, lon_0 = 180) sprintf("+proj=eqc +lat_ts=%g +lon_0=%g +datum=WGS84 +units=m +no_defs", lat_ts, lon_0)
gg_lon0 <- function(crs) as.numeric(sub(".*\\+lon_0=([-0-9.]+).*", "\\1", crs))
gg_sf <- function(x, crs) {
  old <- suppressMessages(sf::sf_use_s2(FALSE)); on.exit(suppressMessages(sf::sf_use_s2(old)))
  x <- suppressWarnings(suppressMessages(sf::st_break_antimeridian(sf::st_make_valid(x), lon_0 = gg_lon0(crs))))
  x <- sf::st_transform(x, crs)
  # dissolve the pieces split at 180 deg (by area_id if present, else everything), so no seam line is drawn there
  key <- if ("area_id" %in% names(x)) x$area_id else rep("all", nrow(x))
  x <- sf::st_buffer(x, 2)
  out <- dplyr::summarise(dplyr::group_by(x, .key = key),
                          dplyr::across(dplyr::any_of(c("area_id", "layer", "area_type", "monument", "site_code")), dplyr::first),
                          do_union = TRUE, .groups = "drop")
  # shrink back, which also removes the thin strip the buffer leaves across holes split at 180 deg (ring buffers)
  sf::st_buffer(out, -2.5)
}
gg_land <- function(land, crs) {
  old <- suppressMessages(sf::sf_use_s2(FALSE)); on.exit(suppressMessages(sf::sf_use_s2(old)))
  g <- sf::st_set_crs(sf::st_make_valid(sf::st_set_crs(sf::st_geometry(land), NA)), 4326)
  g <- sf::st_geometry(suppressWarnings(suppressMessages(sf::st_break_antimeridian(sf::st_sf(geometry = g), lon_0 = gg_lon0(crs)))))
  g <- suppressWarnings(sf::st_cast(sf::st_collection_extract(g, "POLYGON"), "POLYGON"))
  # drop thin slivers left by polygons that straddle the break (e.g. Fiji, Kiribati)
  bb <- t(vapply(g, function(p) sf::st_bbox(p)[c("xmin", "ymin", "xmax", "ymax")], numeric(4)))
  bw <- bb[, 3] - bb[, 1]; bh <- bb[, 4] - bb[, 2]
  g <- g[!((bw > 20 & bh < 1) | (bh > 20 & bw < 1))]
  sf::st_transform(sf::st_sf(geometry = g), crs)
}
gg_proj <- function(lon, lat, crs) sf::sf_project("OGC:CRS84", crs, cbind(lon, lat), keep = TRUE)
gg_ext <- function(xl, yl, crs) { p <- gg_proj(xl, yl, crs); list(x = sort(p[, 1]), y = sort(p[, 2])) }
# cells are drawn 3% larger so neighbours overlap slightly: exact edges leave white anti-aliasing hairlines
gg_cell_size <- function(res, crs, pad = 1.03) { p <- gg_proj(c(-170, -170 + res), c(0, res), crs); pad * abs(p[2, ] - p[1, ]) }
# hours per cell (optionally per day), with projected cell centres. All maps use the same 0.1 deg grid; a cell is
# about 11 x 11 km (124 km2 at the equator, ~117 km2 at 20 deg)
gg_cells <- function(b, res, crs, days = 1) {
  p <- gg_proj(b$lon + res / 2, b$lat + res / 2, crs)
  dplyr::mutate(b, v = h / days, x = p[, 1], y = p[, 2])
}
gg_cut <- function(v, br, labs) factor(cut(v, br, labels = labs, right = FALSE), levels = labs)
gg_in_ext <- function(cells, e) cells[cells$x >= e$x[1] & cells$x <= e$x[2] & cells$y >= e$y[1] & cells$y <= e$y[2], ]

# keep 0.1 deg cells (lon/lat lower-left corners) whose centre falls inside a polygon, e.g. the WCPFC Convention Area
gg_clip_cells <- function(b, poly, res = 0.1) {
  old <- sf::sf_use_s2(FALSE); on.exit(suppressMessages(sf::sf_use_s2(old)), add = TRUE)
  pts <- sf::st_as_sf(data.frame(x = b$lon + res / 2, y = b$lat + res / 2), coords = c("x", "y"), crs = 4326)
  b[lengths(suppressMessages(sf::st_intersects(pts, sf::st_make_valid(sf::st_transform(poly, 4326))))) > 0, ]
}
# all boundary layers, projected once per map
gg_layers_data <- function(areas_all, wcpfc, high_seas, land, crs) {
  a <- gg_sf(areas_all, crs)
  list(a = a, eez = a[a$layer == "eez", ], mon = a[a$layer == "monument", ],
       wc = gg_sf(wcpfc, crs), hs = gg_sf(high_seas, crs), land = gg_land(land, crs))
}
# features whose outline can be seen inside the map extent
gg_visible <- function(g, e) {
  if (is.null(g) || nrow(g) == 0) return(g)
  ex <- unname(e$x); ey <- unname(e$y)
  box <- sf::st_as_sfc(sf::st_bbox(c(xmin = ex[1], ymin = ey[1], xmax = ex[2], ymax = ey[2]), crs = sf::st_crs(g)))
  g[lengths(sf::st_intersects(sf::st_boundary(sf::st_geometry(g)), box)) > 0, ]
}
gg_ocean <- function(L) ggplot2::geom_sf(data = L$wc, fill = gg_col$ocean, colour = NA)
# the shared map lines; only the ones visible in extent `e` are drawn and listed in the legend
# monuments_only = TRUE: only the monument boundaries (no buffer rings, EEZ, high seas or WCPFC lines)
# open = list(ids = monument area_ids, period = facet level or NULL, levels = all facet levels): those areas drawn
# dashed as "Open monument boundary" (only in the facet `period`, or everywhere when NULL), all other monument lines
# solid as "Closed monument boundary"
gg_lines <- function(L, e, lw = 1, rings = NULL, sectors = FALSE, wcpfc = TRUE, nrow = 1, mon_names = TRUE, monuments_only = FALSE,
                     open = NULL) {
  a <- L$a
  mon_sets <- if (is.null(open)) list(Monuments = list(d = L$mon, w = 0.45, lt = "solid", col = gg_col$ink)) else {
    o <- L$mon[L$mon$area_id %in% open$ids, ]
    per <- function(d, lv) if (nrow(d) && length(lv)) do.call(rbind, lapply(lv, function(l) { d$period <- factor(l, levels = open$levels); d })) else d[0, ]
    list(`Open monument boundary` = list(d = if (is.null(open$period)) o else per(o, open$period), w = 0.45, lt = "52", col = gg_col$ink),
         `Closed monument boundary` = list(d = L$mon[!L$mon$area_id %in% open$ids, ], w = 0.45, lt = "solid", col = gg_col$ink,
                                           d2 = if (!is.null(open$period)) per(o, setdiff(open$levels, open$period))))
  }
  sets <- c(list(
    `10/25/50 km buffer areas` = if (!is.null(rings)) list(d = a[a$layer == "buffer" & a$site_code %in% rings, ], w = 0.25, lt = "solid", col = gg_col$ring),
    `American Samoa EEZ sectors` = if (sectors) list(d = a[a$layer == "as_sector", ], w = 0.3, lt = "22", col = gg_col$eez),
    `High seas boundary` = list(d = L$hs, w = 0.25, lt = "solid", col = gg_col$hs),
    `US EEZs` = list(d = L$eez, w = 0.35, lt = "solid", col = gg_col$eez),
    `WCPFC Convention Area` = if (wcpfc) list(d = L$wc, w = 0.4, lt = "solid", col = gg_col$wcpfc)), mon_sets)
  sets <- Filter(Negate(is.null), sets)
  if (monuments_only) sets <- sets[intersect(names(sets), names(mon_sets))]
  for (k in names(sets)) { sets[[k]]$d <- gg_visible(sets[[k]]$d, e)
                           if (!is.null(sets[[k]]$d2)) sets[[k]]$d2 <- gg_visible(sets[[k]]$d2, e) }
  sets <- Filter(function(s) nrow(s$d) > 0 || (!is.null(s$d2) && nrow(s$d2) > 0), sets)
  labs <- stats::setNames(names(sets), names(sets))
  if ("Monuments" %in% names(sets) && mon_names) {
    m <- unique(sets$Monuments$d$monument); m <- gg_mon_names[intersect(names(gg_mon_names), m)]
    labs["Monuments"] <- sprintf("Monument%s (%s)", if (length(m) > 1) "s" else "", paste(m, collapse = ", "))
  }
  ring_k <- "10/25/50 km buffer areas"
  ring_layers <- if (ring_k %in% names(sets)) {
    r <- sets[[ring_k]]$d; ring_col <- c(buf10 = gg_rings[[1]], buf25 = gg_rings[[2]], buf50 = gg_rings[[3]])
    lapply(names(ring_col), function(b) {
      d <- r[grepl(paste0("-", b, "$"), r$area_id), ]
      if (nrow(d)) ggplot2::geom_sf(data = d, colour = ring_col[[b]], fill = NA, linewidth = 0.35 * lw)
    })
  }
  if (ring_k %in% names(sets)) sets[[ring_k]]$col <- gg_rings[[2]]
  ok <- "Open monument boundary"
  # legend order: the closed line before the open one; drawing order: open first, so shared edges stay solid
  brk <- c(setdiff(names(sets), ok), intersect(ok, names(sets)))
  # open lines: an ocean-coloured line under the dashes hides the lines they share (US EEZ, high seas)
  mask <- if (ok %in% names(sets)) list(ggplot2::geom_sf(data = sets[[ok]]$d, colour = gg_col$ocean, fill = NA,
                                                         linewidth = sets[[ok]]$w * lw * 2.5, show.legend = FALSE))
  # d2: more lines of the same legend entry, in other facets (closed lines of the open areas)
  c(unlist(lapply(names(sets), function(k) c(if (k == ok) mask, lapply(Filter(function(d) !is.null(d) && nrow(d) > 0, list(sets[[k]]$d, sets[[k]]$d2)), function(d)
      ggplot2::geom_sf(data = d, ggplot2::aes(colour = !!k), fill = NA, linewidth = sets[[k]]$w * lw, linetype = sets[[k]]$lt,
                       alpha = if (k == ring_k) 0 else 1)))), recursive = FALSE),
    ring_layers,
    list(ggplot2::geom_sf(data = L$land, fill = gg_col$land, colour = gg_col$land_line, linewidth = 0.1),
         ggplot2::scale_colour_manual(values = vapply(sets, `[[`, "", "col"), breaks = brk, labels = labs[brk], name = NULL,
                                      guide = ggplot2::guide_legend(nrow = nrow, order = 9,
                                                                    override.aes = list(linewidth = 0.8, alpha = 1, linetype = vapply(sets[brk], `[[`, "", "lt")),
                                                                    theme = if (!is.null(open)) ggplot2::theme(
                                                                      legend.text = ggplot2::element_text(margin = ggplot2::margin(l = 5, r = 14)))))))
}

# ---- Slide: monthly hours and vessels in the band ----
fig_gg_band_month <- function(d, path) {
  mk <- function(x, col) dplyr::mutate(dplyr::filter(x, gear %in% names(gg_gear)), date = as.Date(paste0(month, "-01")),
                                       gear = factor(gg_gear[gear], levels = gg_gear), value = .data[[col]])
  h <- mk(d$band_month, "hours"); v <- mk(d$band_month_vessels, "vessels")
  base <- function(x, ttl, ylab, lab_fmt) {
    tot <- dplyr::summarise(dplyr::group_by(x, date), value = sum(value), .groups = "drop")
    top <- dplyr::slice_max(tot, value, n = 1, with_ties = FALSE)
    ggplot2::ggplot(x, ggplot2::aes(date + 14, value, fill = gear)) +
      ggplot2::geom_col(width = 26) + gg_window_front() +
      ggplot2::geom_text(data = top, ggplot2::aes(date + 14, value, label = lab_fmt(value)), inherit.aes = FALSE,
                         vjust = -0.4, size = 4.6, colour = gg_col$ink) +
      ggplot2::scale_fill_manual(values = gg_gear_col, name = NULL, drop = FALSE) +
      ggplot2::labs(title = ttl, x = NULL, y = ylab) + gg_theme(17) + gg_bars_theme() + gg_month_axis()
  }
  p1 <- base(h, "US apparent fishing hours inside the reopened 50-200 nm band, per month", "Apparent fishing hours", scales::label_comma(1)) +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(c(0, 0.12)), labels = scales::label_comma()) +
    ggplot2::annotate("text", x = as.Date("2024-12-01"), y = Inf, label = "Reopening, Apr 25 - Aug 8, 2025\n(shaded: Apr-Aug, April and August partial)", hjust = 1, vjust = 1.3, size = 4.6, colour = gg_col$ink2)
  p2 <- base(v, "US vessels fishing inside the reopened 50-200 nm band, per month", "Vessels", function(x) x) +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(c(0, 0.15)), breaks = scales::breaks_pretty())
  p <- patchwork::wrap_plots(p1, p2, ncol = 1, guides = "collect") & ggplot2::theme(legend.position = "bottom")
  gg_save(p, path, 13, 6.6, note = TRUE)
}

# ---- Slide: monthly share inside, where it happened in 2025, monthly hours by where they happened ----
# part = "top": monthly share + where it happened; part = "area": monthly hours by where they happened
fig_gg_share_where <- function(d, reopening, hours_w2025, trips, path, part = c("top", "area")) {
  part <- match.arg(part)
  ms <- q1_months(); md <- as.Date(paste0(ms, "-01"))
  tot <- sapply(ms, function(m) val(d$total_month, month = m)); mon <- sapply(ms, function(m) val(d$mon_month, month = m))
  sh <- data.frame(date = md, pct = ifelse(tot > 0, 100 * mon / tot, 0))
  win <- sh[sh$date >= as.Date("2025-04-01") & sh$date <= as.Date("2025-08-01"), ]
  # exact reopening window (Apr 25 - Aug 8) from the W2025 pull, not the calendar months
  wh <- dplyr::filter(hours_w2025, period_id == "W2025")
  wmon <- sum(wh$fishing_hours[wh$layer == "monument" & grepl("^PIHMNM-", wh$area_id)])
  wtot <- sum(wh$fishing_hours[wh$layer == "eez" | wh$area_id %in% c("REGION-HS", "REGION-OTHER")])
  win_lab <- paste0(sprintf("Exact reopening window, Apr 25 - Aug 8: %.1f%%\n", 100 * wmon / wtot), "Calendar months: ",
                    paste(sprintf("%s %.1f%%", month.abb[as.integer(format(win$date, "%m"))], win$pct), collapse = " · "))
  p1 <- ggplot2::ggplot(sh, ggplot2::aes(date + 14, pct)) +
    ggplot2::geom_col(fill = gg_col$total, width = 26) + gg_window_front() +
    ggplot2::annotate("label", x = as.Date("2025-01-01"), y = max(sh$pct) * 0.97, label = win_lab, hjust = 1, vjust = 1,
                      size = 4.3, colour = gg_col$ink, fill = "white", label.size = 0, lineheight = 1.05) +
    ggplot2::scale_y_continuous(labels = function(x) paste0(x, "%"), expand = ggplot2::expansion(c(0, 0.08))) +
    ggplot2::labs(title = "Share of US apparent fishing hours inside PIHMNM, per month",
                  subtitle = "Hours inside PIHMNM / all US hours in the WCPFC Convention Area\n(both gears). Shaded: the 2025 reopening", x = NULL, y = NULL) +
    gg_theme(15) + gg_bars_theme() + gg_month_axis()
  units <- c(`PIHMNM-JO-expansion` = "Johnston", `PIHMNM-JV-expansion` = "Jarvis", `PIHMNM-WK-expansion` = "Wake")
  w <- data.frame(area_id = names(units), unit = factor(units, levels = units))
  w$hours <- sapply(w$area_id, function(id) val(reopening, "fishing_hours", area_id = id, year = 2025))
  w$vessels <- sapply(w$area_id, function(id) val(reopening, "n_vessels", area_id = id, year = 2025))
  w$trips <- sapply(w$area_id, function(id) sum(trips$area_id == id))
  w$lab <- sprintf("%s h\n%d vessel%s · %d trip%s", scales::comma(w$hours, 1), w$vessels, ifelse(w$vessels == 1, "", "s"),
                   w$trips, ifelse(w$trips == 1, "", "s"))
  p2 <- ggplot2::ggplot(w, ggplot2::aes(hours, unit)) +
    ggplot2::geom_col(fill = gg_col$total, width = 0.6) +
    ggplot2::geom_text(ggplot2::aes(label = lab), hjust = 0, nudge_x = 25, size = 4.4, lineheight = 0.95, colour = gg_col$ink) +
    ggplot2::scale_y_discrete(limits = rev) +
    ggplot2::scale_x_continuous(labels = scales::label_comma(), expand = ggplot2::expansion(c(0, 0.6)), breaks = c(0, 500, 1000)) +
    ggplot2::labs(title = "Where it happened: Apr 25 - Aug 8, 2025",
                  subtitle = "US hours, vessels and trips (from Hawaiʻi)\ninside each 50-200 nm band (all drifting longline)", x = "Apparent fishing hours", y = NULL) +
    gg_theme(15) + ggplot2::theme(panel.grid.major.y = ggplot2::element_blank(), panel.grid.minor = ggplot2::element_blank())
  g <- function(x) sapply(ms, function(m) val(x, month = m))
  monm <- g(d$dom_month$mon); k <- names(gg_area)
  dm <- data.frame(date = rep(md, 4), where = factor(rep(k, each = length(ms)), levels = rev(k)),
                   hours = c(monm, pmax(0, g(d$dom_month$eez) - monm), g(d$dom_month$other), g(d$dom_month$hs)))
  p3 <- ggplot2::ggplot(dm, ggplot2::aes(date, hours, fill = where)) +
    ggplot2::geom_area(position = "stack") + gg_window_front() +
    # arrow to the small PIHMNM peak (May 2025, the bottom layer of the stack)
    ggplot2::annotate("segment", x = as.Date("2024-09-01"), y = 30000, xend = as.Date("2025-05-01"), yend = 1200,
                      colour = gg_col$mon, linewidth = 0.7, arrow = grid::arrow(length = grid::unit(0.12, "inches"), type = "closed")) +
    ggplot2::annotate("text", x = as.Date("2024-08-01"), y = 30500, hjust = 1, vjust = 0, size = 4.6, colour = gg_col$mon,
                      label = sprintf("PIHMNM, May 2025: %s h", scales::comma(val(d$dom_month$mon, month = "2025-05")))) +
    ggplot2::scale_fill_manual(values = gg_area, breaks = k, name = NULL, guide = ggplot2::guide_legend(nrow = 1)) +
    ggplot2::scale_y_continuous(labels = scales::label_comma(), expand = ggplot2::expansion(c(0, 0.05))) +
    ggplot2::labs(title = "US apparent fishing hours per month, by where they happened",
                  subtitle = "WCPFC Convention Area split into areas that don't overlap (both gears). Shaded: the 2025 reopening", x = NULL, y = "Apparent fishing hours") +
    gg_theme(15) + gg_bars_theme() + gg_month_axis()
  if (part == "top") return(gg_save(patchwork::wrap_plots(p1, p2, widths = c(1.45, 1)), path, 14, 4.6, trim = TRUE, note = TRUE))
  gg_save(p3, path, 14, 6.2, trim = TRUE, note = TRUE)
}

# ---- Slide: where it happened (study area -> region inset -> Johnston and Jarvis insets) ----
# reopening_only = TRUE (report figure): all US fishing during the 2025 reopening dates only (bins$W2025), in blue on
# its own scale, no red layer (`red` is ignored), insets aligned with the top of the main map and the legend in one
# row below them, monuments named only "Monuments" in the legend.
fig_gg_where_map <- function(bins, red, areas_all, wcpfc, high_seas, land, path, reopening_only = FALSE) {
  crs <- gg_crs(0, -150); dg <- 6378137 * pi / 180
  L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  all <- gg_clip_cells(sum_bins(bins, if (reopening_only) "W2025" else grep("^Y", names(bins), value = TRUE)), wcpfc)
  cap <- if (reopening_only) 25 else 500
  ttl <- sprintf("US apparent fishing hours per 0.1° cell, %s", if (reopening_only) "Apr 25 - Aug 8, 2025" else "2015-2026")
  br <- gg_tot_br; labs <- gg_tot_labs
  rbr <- c(0, 1, 2.5, 5, 10, Inf); rlabs <- c("<1", "1-2.5", "2.5-5", "5-10", "10+")
  fine <- gg_cells(all, 0.1, crs); fine$k <- gg_cut(fine$v, br, labs)
  if (!reopening_only) { rc <- gg_cells(red, 0.1, crs); rc$k <- gg_cut(rc$v, rbr, rlabs) }
  lin <- gg_linear()
  main <- list(x = sf::st_bbox(L$wc)[c(1, 3)] + c(-1, 1) * dg, y = sf::st_bbox(L$wc)[c(2, 4)] + c(-1, 1) * dg)
  layers <- function(cells, res, e, lw = 1) {
    cs <- gg_cell_size(res, crs); rs <- gg_cell_size(0.1, crs)
    c(list(
      gg_ocean(L),
      ggplot2::geom_tile(data = cells, ggplot2::aes(x, y, fill = if (lin) v else k), width = cs[1], height = cs[2]),
      if (lin) gg_linear_fill(gg_blues, cap, ttl, order = 1)
      else ggplot2::scale_fill_manual(values = stats::setNames(gg_blues, labs), name = ttl,
                                      guide = ggplot2::guide_legend(nrow = 1, title.position = "top", order = 1))),
      if (!reopening_only) list(
        ggnewscale::new_scale_fill(),
        ggplot2::geom_tile(data = rc, ggplot2::aes(x, y, fill = if (lin) v else k), width = rs[1], height = rs[2]),
        if (lin) gg_linear_fill(gg_reds, 10, "Inside the reopened band, Apr 25 - Aug 8, 2025 (hours per 0.1° cell)", order = 2)
        else ggplot2::scale_fill_manual(values = stats::setNames(gg_reds, rlabs), name = "Inside the reopened band, Apr 25 - Aug 8, 2025 (hours per 0.1° cell)",
                                        guide = ggplot2::guide_legend(nrow = 1, title.position = "top", order = 2))),
      gg_lines(L, e, lw, nrow = 2, mon_names = !reopening_only))
  }
  inset_theme <- ggplot2::theme_void() + ggplot2::theme(legend.position = "none", plot.margin = ggplot2::margin(0, 0, 0, 0),
    panel.border = ggplot2::element_rect(fill = NA, colour = gg_col$ink, linewidth = 0.7), panel.background = ggplot2::element_rect(fill = "white", colour = NA))
  lab <- function(lon, lat, text, ...) { p <- gg_proj(lon, lat, crs); ggplot2::annotate("text", x = p[1, 1], y = p[1, 2], label = text, ...) }
  reg <- gg_ext(c(161, -155), c(-19, 24), crs); jo <- gg_ext(c(-176.5, -162.5), c(10.5, 23), crs); jv <- gg_ext(c(-165, -155), c(-5, 4), crs)
  # layout to the right of the main map, from large to small: region inset, then Johnston over Jarvis
  asp <- function(e) diff(e$x) / diff(e$y)
  H <- diff(main$y); gap <- 4 * dg; avail <- 179.5 * dg - main$x[2]
  ma <- max(asp(jo), asp(jv))
  f <- min(1, (avail - 2 * gap + ma * gap / 2) / (H * asp(reg) + ma * H / 2))
  hr <- f * H; wr <- hr * asp(reg); hz <- (hr - gap) / 2; wcol <- hz * ma; ymid <- mean(main$y)
  # insets centred on the main map, or aligned with its top (reopening_only, legend below them)
  ytop <- if (reopening_only) main$y[2] else ymid + hr / 2
  r_reg <- list(x = main$x[2] + gap + c(0, wr), y = ytop - c(hr, 0))
  c0 <- r_reg$x[2] + gap
  r_jo <- list(x = c0 + (wcol - hz * asp(jo)) / 2 + c(0, hz * asp(jo)), y = ytop - c(hz, 0))
  r_jv <- list(x = c0 + (wcol - hz * asp(jv)) / 2 + c(0, hz * asp(jv)), y = ytop - hz - gap - c(hz, 0))
  to_canvas <- function(e, from, to) list(x = to$x[1] + (e$x - from$x[1]) / diff(from$x) * diff(to$x),
                                         y = to$y[1] + (e$y - from$y[1]) / diff(from$y) * diff(to$y))
  jo_c <- to_canvas(jo, reg, r_reg); jv_c <- to_canvas(jv, reg, r_reg)
  seg <- function(x1, y1, x2, y2) ggplot2::annotate("segment", x = x1, y = y1, xend = x2, yend = y2, colour = gg_col$ink,
                                                    linewidth = 0.6, linetype = "dashed") # same colour and width as the inset outlines
  box <- function(e, lw = 0.6) ggplot2::annotate("rect", xmin = e$x[1], xmax = e$x[2], ymin = e$y[1], ymax = e$y[2], fill = NA, colour = gg_col$ink, linewidth = lw)
  inset <- function(cells, res, e, extra = NULL) {
    p <- ggplot2::ggplot() + layers(cells, res, e, lw = 1.3) + extra +
      ggplot2::coord_sf(crs = crs, xlim = e$x, ylim = e$y, expand = FALSE, datum = NA) + inset_theme
    # build the grob on a throwaway device: ggplotGrob() otherwise opens (and leaves open) the default pdf
    # device, which writes Rplots.pdf and changes text layout in the figures built after it
    grDevices::pdf(NULL); on.exit(grDevices::dev.off(), add = TRUE)
    ggplot2::ggplotGrob(p)
  }
  reg_g <- inset(fine, 0.1, reg, list(box(jo, 0.5), box(jv, 0.5),
    lab(167.6, 14.3, if (reopening_only) "Wake" else "Wake: no US fishing", size = 3.2, colour = gg_col$ink, fontface = "bold"),
    lab(-169.5, 21.6, "Johnston", size = 3.2, fontface = "bold"), lab(-160, -5.8, "Jarvis", size = 3.2, fontface = "bold"),
    lab(-176.5, -4.4, "Howland\n& Baker", size = 2.9), lab(-167.6, 6.6, "Kingman\n& Palmyra", size = 2.9),
    lab(-168.2, -18.2, "Rose Atoll", size = 2.9)))
  jo_g <- inset(fine, 0.1, jo, list(lab(-169.5, 22.4, "Johnston", size = 3.2, fontface = "bold")))
  jv_g <- inset(fine, 0.1, jv, list(lab(-160, 3.5, "Jarvis", size = 3.2, fontface = "bold")))
  p <- ggplot2::ggplot() + layers(fine, 0.1, main) +
    ggplot2::annotate("rect", xmin = main$x[2], xmax = Inf, ymin = -Inf, ymax = Inf, fill = "white") +
    box(main, 0.4) + box(reg) +
    ggplot2::annotation_custom(reg_g, r_reg$x[1], r_reg$x[2], r_reg$y[1], r_reg$y[2]) +
    ggplot2::annotation_custom(jo_g, r_jo$x[1], r_jo$x[2], r_jo$y[1], r_jo$y[2]) +
    ggplot2::annotation_custom(jv_g, r_jv$x[1], r_jv$x[2], r_jv$y[1], r_jv$y[2]) +
    seg(reg$x[2], reg$y[2], r_reg$x[1], r_reg$y[2]) + seg(reg$x[2], reg$y[1], r_reg$x[1], r_reg$y[1]) +
    seg(jo_c$x[2], jo_c$y[2], r_jo$x[1], r_jo$y[2]) + seg(jo_c$x[2], jo_c$y[1], r_jo$x[1], r_jo$y[1]) +
    seg(jv_c$x[2], jv_c$y[2], r_jv$x[1], r_jv$y[2]) + seg(jv_c$x[2], jv_c$y[1], r_jv$x[1], r_jv$y[1]) +
    ggplot2::scale_x_continuous(breaks = c(120, 140, 160, 180, -160, -140)) +
    ggplot2::coord_sf(crs = crs, xlim = c(main$x[1], c0 + wcol + dg), ylim = main$y, expand = FALSE) +
    ggplot2::labs(x = NULL, y = NULL) + gg_theme(11) +
    ggplot2::theme(panel.border = ggplot2::element_blank(), panel.background = ggplot2::element_blank(),
                   legend.box = "horizontal", legend.box.just = "top", legend.spacing.x = grid::unit(18, "pt"))
  if (!reopening_only) return(gg_save(p, path, 17, 7))
  # legend in one row below the insets (position in npc of the panel, which spans xlim x ylim)
  lx <- (r_reg$x[1] - main$x[1]) / (c0 + wcol + dg - main$x[1]); ly <- (r_reg$y[1] - gap / 2 - main$y[1]) / diff(main$y)
  p <- p + ggplot2::theme(legend.spacing.x = grid::unit(14, "pt"), legend.position = "inside",
                          legend.position.inside = c(lx, ly), legend.justification = c(0, 1))
  gg_save(p, path, 14.8, 6)
}

# ---- per-unit detail maps ----
# total hours per 0.1 deg cell (overview map and the single-period unit maps)
gg_tot_br <- c(0, 2.5, 10, 25, 100, 250, 500, Inf)
gg_tot_labs <- c("<2.5", "2.5-10", "10-25", "25-100", "100-250", "250-500", "500+")
gg_int_br <- c(0, 0.0025, 0.005, 0.01, 0.025, 0.05, 0.1, Inf)
# labels in thousandths of an hour (the legend titles carry the x10^-3 factor)
gg_int_labs <- c("<2.5", "2.5-5", "5-10", "10-25", "25-50", "50-100", "100+")
gg_int_unit <- "US apparent fishing hours per day per 0.1° cell, ×10⁻³"
gg_unit_ext <- list(JO = list(x = c(-176.5, -162.5), y = c(10.5, 23)), JV = list(x = c(-165, -155), y = c(-5, 4)),
                    HB = list(x = c(-179.95, -172.3), y = c(-3.7, 4.9)), PK = list(x = c(-166.5, -158.5), y = c(2, 10.5)),
                    RA = list(x = c(-174.3, -164.7), y = c(-18.2, -9.5)), PM = list(x = c(-183, -159.5), y = c(17.8, 33)))
gg_unit_name <- c(JO = "Johnston", JV = "Jarvis", HB = "Howland & Baker", PK = "Kingman & Palmyra", RA = "Rose Atoll",
                  PM = "Papahānaumokuākea")
gg_unit_crs <- function(code) gg_crs(round(mean(gg_unit_ext[[code]]$y)), 180)

# Maps on linear gradients (default) or on the classes: pipeline 00 (gfwr preliminary analysis) keeps the classes
# with options(pihc.linear_maps = FALSE)
gg_linear <- function() isTRUE(getOption("pihc.linear_maps", TRUE))

# Linear continuous fill for the maps: a class palette as one gradient from 0 to `cap` (values above it squished into
# the top colour, labelled "cap+"). mult rescales the labels (e.g. 1000 for the x10^-3 per-day units).
# title_position: "top" (default) or "left" (title beside the bar, on the same row)
gg_linear_fill <- function(cols, cap, name, mult = 1, order = 1, direction = "horizontal", aesthetics = "fill",
                           guide = TRUE, title_position = "top", guide_obj = NULL) {
  br <- pretty(c(0, cap), 4); br <- br[br <= cap]
  lab <- function(x) { l <- format(x * mult, big.mark = ",", trim = TRUE, drop0trailing = TRUE, scientific = FALSE)
                       ifelse(abs(x - cap) < 1e-12, paste0(l, "+"), l) }
  g <- if (!guide) "none" else if (direction == "horizontal")
    ggplot2::guide_colourbar(title.position = title_position, title.vjust = if (title_position == "left") 0.9 else 0.5,
                             order = order, direction = "horizontal",
                             barwidth = grid::unit(14, "lines"), barheight = grid::unit(0.8, "lines"))
  else ggplot2::guide_colourbar(title.position = "top", order = order, direction = "vertical",
                                barheight = grid::unit(5.5, "lines"), barwidth = grid::unit(0.9, "lines"))
  if (!is.null(guide_obj)) g <- guide_obj
  ggplot2::scale_fill_gradientn(colours = cols, limits = c(0, cap), oob = scales::squish, breaks = br, labels = lab,
                                name = name, guide = g, aesthetics = aesthetics)
}
# bins split by gear (build_bq_grid_bins_gear): a named list per gear of grid_bins-like lists
gg_by_gear <- function(bins) length(bins) > 0 && all(names(bins) %in% names(gg_gear))
# f(bins) for each gear, rows tagged with a gear column
gg_gear_cells <- function(bins, f) dplyr::bind_rows(lapply(names(bins), function(g) dplyr::mutate(f(bins[[g]]), gear = g)))
# map cells coloured by gear, as on Figure 2.1: purse seine under drifting longline, one linear colour bar per gear,
# only for the gears with cells in `cells` (already cut to the map extent). title: the colour bar title without the gear
gg_gear_tiles <- function(cells, cs, cap, title, mult = 1, guide = NULL, direction = "horizontal", title_position = "top",
                          alpha = 0.8) {
  gs <- intersect(c("purse_seine", "longline"), unique(cells$gear))
  unlist(lapply(seq_along(gs), function(i) { g <- gs[i]
    list(if (i > 1) ggnewscale::new_scale_fill(),
         ggplot2::geom_tile(data = cells[cells$gear == g, ], ggplot2::aes(x, y, fill = v), width = cs[1], height = cs[2], alpha = alpha),
         gg_linear_fill(gg_gear_ramp[[g]], cap, paste0(gg_gear[[g]], ", ", sub("^US apparent fishing,? ?", "", title)), mult, order = if (g == "longline") 1 else 2,
                        direction = direction, title_position = title_position,
                        guide_obj = if (!is.null(guide)) guide(if (g == "longline") 1 else 2)))
  }), recursive = FALSE)
}
# cap of the linear scale for a known class set: the top class break
gg_cap_of <- function(labs) {
  if (identical(labs, gg_int_labs)) return(list(cap = 0.1, mult = 1000))
  if (all(labs %in% gg_tot_labs)) return(list(cap = 500, mult = 1))
  stop("gg_unit_map: give fill_cap for these classes")
}

# colour bar with its title on the left, framed, for the band and Papahānaumokuākea maps (one per gear when by gear)
gg_framed_bar <- function(order = 1) ggplot2::guide_colourbar(title.position = "left", title.vjust = 0.9, direction = "horizontal", order = order,
  barwidth = grid::unit(12, "lines"), barheight = grid::unit(0.8, "lines"),
  theme = ggplot2::theme(legend.frame = ggplot2::element_rect(colour = "black", linewidth = 0.4),
                         legend.ticks = ggplot2::element_line(colour = "black", linewidth = 0.4)))

# linear = TRUE (default): cells$v on a linear gradient through fill_values (0 to fill_cap, see gg_linear_fill);
# FALSE: the classes cells$k (fill_labs) as before
gg_unit_map <- function(cells, L, code, crs, facet = FALSE, lw = 1.6, fill_nrow = 1, line_nrow = 1, base = 11, box = "vertical", mon_names = TRUE,
                        fill_title = gg_int_unit, fill_labs = gg_int_labs, fill_drop = TRUE,
                        fill_values = gg_blues, ext = NULL, linear = gg_linear(), fill_cap = NULL, fill_mult = NULL,
                        fill_direction = "horizontal", fill_title_position = "top", monuments_only = FALSE, rings = TRUE,
                        fill_guide = NULL, open = NULL) {
  e0 <- if (is.null(ext)) gg_unit_ext[[code]] else ext; e <- gg_ext(e0$x, e0$y, crs); cs <- gg_cell_size(0.1, crs)
  cells <- gg_in_ext(cells, e)
  if (linear) {
    cm <- if (is.null(fill_cap)) gg_cap_of(fill_labs) else list(cap = fill_cap, mult = if (is.null(fill_mult)) 1 else fill_mult)
    if (!is.null(fill_mult)) cm$mult <- fill_mult
  }
  # cells with a gear column (and linear): coloured by gear (gg_gear_tiles), fill_values ignored
  by_gear <- linear && "gear" %in% names(cells)
  ggplot2::ggplot() +
    (if (by_gear) gg_gear_tiles(cells, cs, cm$cap, fill_title, cm$mult, fill_guide,
                                fill_direction, fill_title_position, alpha = 1)
     else if (linear) ggplot2::geom_tile(data = cells, ggplot2::aes(x, y, fill = v), width = cs[1], height = cs[2])
     else ggplot2::geom_tile(data = cells, ggplot2::aes(x, y, fill = k), width = cs[1], height = cs[2], show.legend = c(fill = TRUE, colour = FALSE))) +
    (if (by_gear) list()
     else if (linear) gg_linear_fill(fill_values, cm$cap, fill_title, cm$mult, 1, fill_direction, title_position = fill_title_position,
                                     guide_obj = if (!is.null(fill_guide)) fill_guide(1))
     else ggplot2::scale_fill_manual(values = stats::setNames(fill_values, fill_labs), name = fill_title, drop = fill_drop,
                                     guide = ggplot2::guide_legend(nrow = fill_nrow, title.position = "top", order = 1))) +
    gg_lines(L, e, lw, rings = if (rings) code, sectors = code == "RA", wcpfc = FALSE, nrow = line_nrow, mon_names = mon_names,
             monuments_only = monuments_only, open = open) +
    (if (facet) ggplot2::facet_wrap(~period)) +
    ggplot2::coord_sf(crs = crs, xlim = e$x, ylim = e$y, expand = FALSE) +
    ggplot2::scale_x_continuous(breaks = if (code == "PM") c(180, -175, -170, -165, -160) else scales::breaks_pretty(4)) +
    ggplot2::labs(x = NULL, y = NULL) + gg_theme(base) +
    ggplot2::theme(panel.background = ggplot2::element_rect(fill = gg_col$ocean), panel.grid = ggplot2::element_blank(),
                   legend.box = box, legend.box.just = if (box == "vertical") "left" else "bottom")
}
gg_per_day_cells <- function(bins, ps, days, code, crs, br = gg_int_br, labs = gg_int_labs) {
  e0 <- gg_unit_ext[[code]]
  m <- sum_bins(bins, ps)
  lon <- ifelse(m$lon > 0 & e0$x[1] < -179, m$lon - 360, m$lon)
  m <- m[lon >= e0$x[1] - 0.1 & lon <= e0$x[2] & m$lat >= e0$y[1] - 0.1 & m$lat <= e0$y[2] & m$h > 0, ]
  m <- gg_cells(m, 0.1, crs, days); m$k <- gg_cut(m$v, br, labs); m
}

# Johnston / Jarvis: monthly hours in the band (top) + intensity maps, band closed vs reopening (bottom)
# by_period = TRUE (single-gear sites like Johnston): bars blue while closed, red in the reopening months, and the
# reopening map panel shows the cells inside the band in red over the blue effort (as on the overview map)
# red_map = TRUE: red reopening cells on the map (also for mixed-gear sites, whose bars keep the gear colours)
# continuous = TRUE: the map cells on a continuous linear gradient (capped at cont_max hours per day per cell)
# instead of the 7 classes
# single_colour = TRUE (public comment): one blue palette only. Bars in one blue with no legend (the shading marks the
# reopening), no red cells on the map (red_map ignored), and only the monument boundaries on the map
# open_ids: monument areas open in the reopening panel (dashed there, with a closed / open boundary legend)
fig_gg_band_unit <- function(d, bins, areas_all, wcpfc, high_seas, land, code, path, red = NULL, by_period = FALSE,
                             red_map = by_period, continuous = gg_linear(), cont_max = 0.1, single_colour = FALSE,
                             gear_bars = FALSE, pal = gg_blues, open_ids = NULL) {
  if (single_colour) red_map <- FALSE
  crs <- gg_unit_crs(code); L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  n_closed <- as.numeric(as.Date("2025-04-01") - as.Date("2015-01-01")); n_win <- as.numeric(diff(gg_window))
  cl <- c("Jan 2015 - Mar 2025 (closed)", "Apr 25 - Aug 8, 2025 (reopening)")
  # bins split by gear (gg_by_gear): map cells coloured by gear
  pdc <- function(ps, days) if (gg_by_gear(bins)) gg_gear_cells(bins, function(b) gg_per_day_cells(b, ps, days, code, crs))
                            else gg_per_day_cells(bins, ps, days, code, crs)
  cells <- dplyr::bind_rows(
    dplyr::mutate(pdc(c(sprintf("Y%d", 2015:2024), "Jan2025toMar2025"), n_closed), period = cl[1]),
    dplyr::mutate(pdc("W2025", n_win), period = cl[2]))
  cells$period <- factor(cells$period, levels = cl)
  # through all 7 colours of the class palette, so the gradient keeps the same blues / reds as the class maps
  cont_fill <- function(cols, name, order) gg_linear_fill(cols, cont_max, name, 1000, order)
  # document version: shorter colour bar titles (both bars on one row), no legend for the boundary lines (in the caption)
  map <- gg_unit_map(cells, L, code, crs, facet = TRUE, line_nrow = 1, base = 15, box = if (single_colour) "vertical" else "horizontal", mon_names = FALSE,
                     linear = continuous, fill_cap = cont_max, fill_mult = 1000, fill_values = pal,
                     fill_title_position = if (single_colour) "left" else "top", monuments_only = single_colour,
                     fill_guide = if (single_colour) gg_framed_bar,
                     open = if (!is.null(open_ids)) list(ids = open_ids, period = cl[2], levels = cl),
                     fill_title = if (gg_titles()) gg_int_unit else "US apparent fishing, hours per day per 0.1° cell, ×10⁻³") +
    ggplot2::theme(legend.key.spacing.x = grid::unit(2, "pt"), legend.spacing.x = grid::unit(10, "pt"), legend.location = "plot",
                   legend.key.size = grid::unit(13, "pt"), legend.text = ggplot2::element_text(size = 12.5, margin = ggplot2::margin(l = 3, r = 1)),
                   legend.title = ggplot2::element_text(size = 15))
  if (red_map && !is.null(red)) {
    reds7 <- c("#fbd5d0", "#f5aaa1", "#ec8073", "#de5a4f", "#c0392b", "#952418", "#5e140c")
    rc <- gg_per_day_cells(list(R = red), "R", n_win, code, crs)
    rc$period <- factor(cl[2], levels = cl)
    cs <- gg_cell_size(0.1, crs)
    map <- map + ggnewscale::new_scale_fill() +
      ggplot2::geom_tile(data = rc, ggplot2::aes(x, y, fill = if (continuous) v else k), width = cs[1], height = cs[2]) +
      (if (continuous) cont_fill(reds7, if (gg_titles()) "Inside the band during the reopened period, ×10⁻³"
                                      else "Inside the band during the reopening, ×10⁻³", 2)
       else ggplot2::scale_fill_manual(values = stats::setNames(reds7, gg_int_labs), drop = TRUE,
                                       name = "Inside the band during the reopened period, ×10⁻³",
                                       guide = ggplot2::guide_legend(nrow = 1, title.position = "top", order = 2))) +
      # both gradients side by side on one line, the boundary lines in a short block next to them
      ggplot2::guides(colour = ggplot2::guide_legend(nrow = 4, order = 9, override.aes = list(linewidth = 0.8))) +
      ggplot2::theme(legend.box = "horizontal", legend.box.just = "bottom", legend.spacing.x = grid::unit(12, "pt"),
                     legend.text = ggplot2::element_text(size = 11, margin = ggplot2::margin(l = 2, r = 1)),
                     legend.title = ggplot2::element_text(size = 13), legend.key.size = grid::unit(11, "pt"),
                     legend.key.spacing.y = grid::unit(1, "pt")) +
      (if (!gg_titles()) list(ggplot2::guides(colour = "none"),
                              ggplot2::theme(legend.box = "horizontal", legend.box.just = "bottom", legend.spacing.x = grid::unit(24, "pt"))))
  }
  # document version: no legend for the boundary lines (in the caption), also without the red cells
  if (!gg_titles() && is.null(open_ids)) map <- map + ggplot2::guides(colour = "none")
  # single_colour: the colour bar title on the left of the bar (one line), labels further from the bar, centred
  # under the two map panels
  if (single_colour) map <- map +
    ggplot2::theme(legend.location = "panel", legend.justification.bottom = "center", legend.box.just = "right",
                   legend.title = ggplot2::element_text(size = 13, margin = ggplot2::margin(r = 10)),
                   legend.text = ggplot2::element_text(size = 11, margin = ggplot2::margin(t = 6)))
  x <- dplyr::filter(d$band_month_site, site == code, gear %in% names(gg_gear)) |>
    dplyr::mutate(date = as.Date(paste0(month, "-01")), gear = factor(gg_gear[gear], levels = gg_gear))
  x$gear_raw <- names(gg_gear)[match(as.character(x$gear), gg_gear)]
  if (by_period) {
    x$gear <- factor(ifelse(x$date >= as.Date("2025-04-01") & x$date <= as.Date("2025-08-01"), "Reopening", "Band closed"),
                     levels = c("Band closed", "Reopening"))
    fill_vals <- c(`Band closed` = pal[4], Reopening = gg_col$mon)
    if (single_colour) fill_vals[] <- pal[4]
  } else fill_vals <- gg_gear_col
  # by_period: shading behind the bars, so the red is the same red as the daily chart
  shade <- if (by_period) list(ggplot2::annotate("rect", xmin = as.Date("2025-04-01"), xmax = as.Date("2025-09-01"),
                                                 ymin = -Inf, ymax = Inf, fill = gg_col$shade)) else list()
  bars <- ggplot2::ggplot(x, ggplot2::aes(date + 14, hours, fill = gear)) + shade +
    ggplot2::geom_col(width = 26) + (if (by_period) list() else gg_window_front()) +
    ggplot2::scale_fill_manual(values = fill_vals, name = NULL, guide = if (single_colour && !gear_bars) "none" else "legend") +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(c(0, 0.1)), labels = scales::label_comma()) +
    ggplot2::labs(title = if (gg_titles()) sprintf("%s: US apparent fishing hours per month inside the 50-200 nm band", gg_unit_name[[code]]),
                  subtitle = paste0(if (by_period && all(x$gear_raw == "longline")) "Only drifting longliners fished in this band (no purse seiners). " else "",
                                    "Shaded: reopening months, Apr 25 - Aug 8, 2025 (April and August partial)"),
                  x = NULL, y = if (single_colour) "Apparent fishing hours" else "Apparent fishing\nhours") + gg_theme(15) + gg_bars_theme() +
    gg_month_axis() +
    (if (single_colour) ggplot2::theme(axis.title.y = ggplot2::element_text(size = 11))) +
    ggplot2::theme(legend.position = "inside", legend.position.inside = c(0.01, 0.97), legend.justification = c(0, 1),
                   legend.background = ggplot2::element_blank(), legend.direction = "horizontal") +
    # 2015 note right under the monthly chart (its axis has the 2015* label)
    ggplot2::labs(caption = gg_2015_note) +
    ggplot2::theme(plot.caption = ggplot2::element_text(size = 10, colour = gg_col$ink2, hjust = 0), plot.caption.position = "plot")
  # size the figure so the two map panels span the same width as the monthly chart
  e <- gg_ext(gg_unit_ext[[code]]$x, gg_unit_ext[[code]]$y, crs)
  W <- 12; panel_w <- (W - 0.9) / 2; map_h <- panel_w / (diff(e$x) / diff(e$y)); bars_h <- if (single_colour) 2.3 else 1.9
  p <- patchwork::wrap_plots(bars, map, ncol = 1, heights = c(bars_h, map_h))
  # document version: the legends are stacked under the maps, so more height
  gg_save(p, path, W, bars_h + map_h + if (gg_titles()) 2.9 else 3.1)
}

# hours per year inside a monument, its rings and (optionally) the rest of its EEZ
gg_unit_year <- function(hy, code, rest_eez = FALSE, yrs = 2015:2026) {
  pre <- switch(code, RA = "RAMNM-RA", PM = "PMNM-PM", paste0("PIHMNM-", code))
  inside <- if (code == "PM") c(Monument = "PMNM-PM-expansion") else c(Monument = paste0(pre, "-core"))
  ids <- c(inside, `0-10 km` = paste0(pre, "-buf10"), `10-25 km` = paste0(pre, "-buf25"), `25-50 km` = paste0(pre, "-buf50"))
  extra <- c(if (code == "PM") "PMNM-PM-core", if (rest_eez) paste0("EEZ-", code))
  y <- dplyr::filter(hy, area_id %in% c(ids, extra), year %in% yrs) |>
    dplyr::group_by(area_id, year) |> dplyr::summarise(hours = sum(fishing_hours), .groups = "drop")
  full <- expand.grid(area_id = c(unname(ids), extra), year = yrs, stringsAsFactors = FALSE)
  y <- dplyr::left_join(full, y, by = c("area_id", "year")); y$hours[is.na(y$hours)] <- 0
  core06 <- if (code == "PM") y[y$area_id == "PMNM-PM-core", c("year", "hours")]
  if (rest_eez) {
    eez <- y[y$area_id == paste0("EEZ-", code), c("year", "hours")]
    inner <- dplyr::summarise(dplyr::group_by(y[y$area_id %in% ids, ], year), h = sum(hours))
    rest <- dplyr::left_join(eez, inner, by = "year"); rest$hours <- pmax(0, rest$hours - rest$h)
    y <- rbind(y[y$area_id %in% ids, ], data.frame(area_id = "rest", year = rest$year, hours = rest$hours))
    ids <- c(ids, `Rest of EEZ` = "rest")
  } else y <- y[y$area_id %in% ids, ]
  y$zone <- factor(names(ids)[match(y$area_id, ids)], levels = names(ids))
  y$inside <- y$zone == names(inside)
  attr(y, "core06") <- core06
  y
}
# grouped bars; the value inside the monument is written in red above its bar every year (0 when none)
# split_year: monument bars up to that year in red ("before"), later years in blue ("after"), e.g. Papahanaumokuakea 2016
gg_unit_bars <- function(y, title, subtitle, split_year = NULL) {
  cols <- c(stats::setNames(gg_col$mon, levels(y$zone)[1]), gg_rings, `Rest of EEZ` = gg_col$eez_fill)[levels(y$zone)]
  y$fillk <- as.character(y$zone); y$labcol <- gg_col$mon
  if (!is.null(split_year)) {
    m1 <- levels(y$zone)[1]; lb <- c(paste(m1, "(before the expansion)"), paste(m1, "(after the expansion)"))
    after <- y$inside & y$year > split_year
    y$fillk[y$inside] <- ifelse(after[y$inside], lb[2], lb[1]); y$labcol[after] <- gg_blues[5]
    cols <- c(stats::setNames(c(gg_col$mon, gg_blues[4]), lb), cols[-1])
  }
  y$fillk <- factor(y$fillk, levels = names(cols))
  y$lab <- ifelse(y$inside, gg_num(y$hours), NA)
  top <- max(y$hours)
  p <- ggplot2::ggplot(y, ggplot2::aes(factor(year), hours, fill = fillk, group = zone)) + gg_year_axis() +
    ggplot2::geom_col(position = ggplot2::position_dodge(0.85), width = 0.8, show.legend = TRUE) +
    ggplot2::geom_text(ggplot2::aes(label = lab, y = hours + 0.02 * top, colour = I(labcol)), position = ggplot2::position_dodge(0.85),
                       vjust = 0, size = 3, fontface = "bold", na.rm = TRUE) +
    ggplot2::scale_fill_manual(values = cols, name = NULL, drop = FALSE) +
    ggplot2::scale_y_continuous(labels = scales::label_comma(), expand = ggplot2::expansion(c(0, 0.1))) +
    ggplot2::labs(title = title, subtitle = subtitle, x = NULL, y = "Apparent fishing hours") +
    gg_theme(11) + gg_bars_theme() + ggplot2::theme(legend.position = "bottom")
  p
}
gg_inside_txt <- function(y, what = "the monument", from = 2015) {
  h <- sum(y$hours[y$inside])
  if (h > 0) sprintf("Red numbers: hours inside %s (%d - Sep 2026 total: %s h)", what, from, gg_num(h))
  else sprintf("Red numbers: hours inside %s (none in %d - Sep 2026)", what, from)
}

# Howland & Baker and Kingman & Palmyra: a maps figure (stacked, one legend) and a bars figure (stacked, one legend)
fig_gg_hb_pk_maps <- function(bins, areas_all, wcpfc, high_seas, land, path) {
  br <- gg_tot_br; labs <- gg_tot_labs # same classes as the overview map
  codes <- c("HB", "PK")
  crs <- stats::setNames(lapply(codes, gg_unit_crs), codes)
  # total hours per 0.1 deg cell, Jan 2016 - Sep 2026
  cells <- stats::setNames(lapply(codes, function(code) {
    x <- gg_per_day_cells(bins, sprintf("Y%d", 2015:2026), 1, code, crs[[code]], br, labs)
    gg_in_ext(x, gg_ext(gg_unit_ext[[code]]$x, gg_unit_ext[[code]]$y, crs[[code]]))
  }), codes)
  # legend: only the classes seen in either map, the same set in both so the two legends merge into one
  seen <- labs[labs %in% unique(unlist(lapply(cells, function(x) as.character(x$k))))]
  m <- lapply(codes, function(code) {
    L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs[[code]])
    x <- cells[[code]]; x$k <- factor(as.character(x$k), levels = seen)
    gg_unit_map(x, L, code, crs[[code]], fill_nrow = length(seen), line_nrow = 4, base = 12,
                fill_labs = if (gg_linear()) labs else seen,
                fill_values = if (gg_linear()) gg_blues else gg_blues[match(seen, labs)], fill_drop = FALSE,
                fill_direction = "vertical",
                fill_title = "US apparent fishing hours\nper 0.1° cell,\nJan 2015 - Sep 2026") +
      ggplot2::labs(title = gg_unit_name[[code]])
  })
  # one shared legend on the right, one item per row
  p <- patchwork::wrap_plots(m, ncol = 1, guides = "collect") &
    ggplot2::theme(legend.position = "right", legend.box = "vertical", legend.justification = c(0, 0.5),
                   legend.spacing.y = grid::unit(4, "pt"), legend.box.just = "left")
  gg_save(p, path, 5.6, 7.4, dpi = 230, trim = TRUE)
}
fig_gg_hb_pk_bars <- function(d, path) {
  b <- lapply(c("HB", "PK"), function(code) {
    y <- gg_unit_year(d$zone_y, code, rest_eez = TRUE)
    gg_unit_bars(y, sprintf("%s: US apparent fishing hours per year", gg_unit_name[[code]]), gg_inside_txt(y))
  })
  p <- patchwork::wrap_plots(b, ncol = 1, guides = "collect") &
    ggplot2::theme(legend.position = "right", legend.direction = "vertical", legend.justification = c(0, 0.5))
  p <- p & ggplot2::guides(fill = ggplot2::guide_legend(ncol = 1)) & ggplot2::theme(text = ggplot2::element_text(size = 12.5))
  gg_save(p, path, 7.6, 7.4, dpi = 230, trim = TRUE, note = TRUE)
}

# Rose Atoll: map figure, and a plots figure (monument/buffer areas per year + American Samoa EEZ sectors per year, all gears)
# American Samoa EEZ sector colours, shared by the map labels and the sector line plot
gg_sector_col <- c(`AS-N` = "#c9ab85", `AS-C` = "#a68a63", `AS-SE` = "#6e5636") # brown shades, like the US EEZs
gg_sector_name <- c(`AS-N` = "North", `AS-C` = "Central", `AS-SE` = "South-east")
fig_gg_rose_map <- function(bins, areas_all, wcpfc, high_seas, land, path) {
  crs <- gg_unit_crs("RA"); L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  # sector names placed just outside each sector (lon, lat chosen by hand for this map extent)
  pos <- data.frame(area_id = c("AS-N", "AS-C", "AS-SE"), lon = c(-171.2, -172.15, -167.6), lat = c(-9.82, -15.25, -17.85))
  xy <- gg_proj(pos$lon, pos$lat, crs)
  lab <- data.frame(area_id = pos$area_id, X = xy[, 1], Y = xy[, 2], name = gg_sector_name[pos$area_id])
  # legends on the right, one item per row
  # total hours per 0.1 deg cell, Jan 2016 - Sep 2026 (not per day)
  # same classes as the overview map and slide 9; the legend lists only the classes seen here
  labs <- gg_tot_labs
  cells <- gg_per_day_cells(bins, sprintf("Y%d", 2015:2026), 1, "RA", crs, gg_tot_br, labs)
  cells <- gg_in_ext(cells, gg_ext(gg_unit_ext[["RA"]]$x, gg_unit_ext[["RA"]]$y, crs))
  seen <- labs[labs %in% unique(as.character(cells$k))]
  cells$k <- factor(as.character(cells$k), levels = seen)
  p <- gg_unit_map(cells, L, "RA", crs, fill_nrow = length(seen), line_nrow = 4,
                   fill_labs = if (gg_linear()) labs else seen,
                   fill_values = if (gg_linear()) gg_blues else gg_blues[match(seen, labs)], fill_drop = FALSE,
                   fill_direction = "vertical",
                   fill_title = "US apparent fishing hours\nper 0.1° cell,\nJan 2015 - Sep 2026") +
    ggplot2::labs(title = "Rose Atoll: all dates, Jan 2015 - Sep 2026") +
    ggplot2::theme(legend.position = "right", legend.justification = c(0, 0.5)) +
    ggplot2::geom_label(data = lab, ggplot2::aes(X, Y, label = name, colour = I(gg_sector_col[area_id])), fill = "white",
                        fontface = "bold", size = 4, border.colour = NA, show.legend = FALSE, inherit.aes = FALSE)
  gg_save(p, path, 8.2, 6.2, dpi = 230, trim = TRUE)
}
fig_gg_rose_plots <- function(d, path) {
  y <- gg_unit_year(d$zone_y, "RA")
  bars <- gg_unit_bars(y, "Rose Atoll: US apparent fishing hours per year, monument and buffer areas", gg_inside_txt(y))
  # sectors per year; the south-east sector excludes the Rose Atoll monument (shown in the bars above)
  s <- dplyr::filter(d$zone_y, layer == "as_sector" | area_id == "RAMNM-RA-core") |> dplyr::group_by(area_id, year) |>
    dplyr::summarise(hours = sum(fishing_hours), .groups = "drop") |>
    tidyr::complete(area_id, year, fill = list(hours = 0))
  ra <- dplyr::filter(s, area_id == "RAMNM-RA-core") |> dplyr::select(year, ra = hours)
  s <- dplyr::filter(s, area_id != "RAMNM-RA-core") |> dplyr::left_join(ra, by = "year") |>
    dplyr::mutate(hours = ifelse(area_id == "AS-SE", hours - ra, hours), ra = NULL) |>
    dplyr::mutate(sector = factor(c(`AS-N` = "North", `AS-C` = "Central", `AS-SE` = "South-east (excl. Rose Atoll monument)")[area_id],
                                  levels = c("North", "Central", "South-east (excl. Rose Atoll monument)")))
  sec <- ggplot2::ggplot(s, ggplot2::aes(factor(year), hours, colour = sector, group = sector)) + gg_year_axis() +
    ggplot2::geom_line(linewidth = 0.9) + ggplot2::geom_point(size = 1.8) +
    ggplot2::scale_colour_manual(values = unname(gg_sector_col), name = NULL) +
    ggplot2::scale_y_continuous(labels = scales::label_comma(), limits = c(0, NA), expand = ggplot2::expansion(c(0, 0.08))) +
    ggplot2::labs(title = "American Samoa EEZ: US apparent fishing hours per year by sector", subtitle = "All gears, whole sectors", x = NULL, y = "Apparent fishing hours") +
    gg_theme(11) + ggplot2::theme(panel.grid.minor = ggplot2::element_blank())
  side <- ggplot2::theme(legend.position = "right", legend.direction = "vertical", legend.justification = c(0, 0.5))
  gg_save(patchwork::wrap_plots(bars + side + ggplot2::guides(fill = ggplot2::guide_legend(ncol = 1)), sec + side,
                                ncol = 1, heights = c(1.2, 0.8)), path, 7.8, 6.2, dpi = 230, trim = TRUE, note = TRUE)
}

# Papahānaumokuākea: map figure and bars figure (2016 expansion + rings; the 2006 monument only flagged if fished)
# Papahānaumokuākea map: blue = all US fishing after the proclamation (Sep 2016 - Sep 2026), red = fishing inside the
# 2016 expansion before it (Jan 2015 - Aug 2016); both in hours per day per 0.1 deg cell with the same classes.
# Monthly cells come from the cached pulls (`pulls`, so targets tracks them); no API calls.
fig_gg_pmnm_map <- function(bins, pulls, areas_all, wcpfc, high_seas, land, path) {
  # all tiles touching the map extent (17.8-33N): the expansion reaches south to 19.2N
  tiles <- c("W180_N20", "E160_N20", "W160_N20", "W180_N00", "E160_N00", "W160_N00")
  rd <- function(year) dplyr::bind_rows(lapply(pulls[grepl(sprintf("/Y%d/(%s)\\.rds$", year, paste(tiles, collapse = "|")), pulls)], readRDS))
  bin01 <- function(d) d |> dplyr::mutate(lon = floor(round(lon * 10, 6)) / 10, lat = floor(round(lat * 10, 6)) / 10) |>
    dplyr::group_by(lon, lat) |> dplyr::summarise(h = sum(apparent_fishing_hours), .groups = "drop")
  w15 <- rd(2015); w16 <- rd(2016)
  pre <- dplyr::bind_rows(w15, w16[w16$time_range < "2016-09", ])
  old <- sf::sf_use_s2(FALSE); on.exit(suppressMessages(sf::sf_use_s2(old)), add = TRUE)
  pts <- sf::st_as_sf(transform(pre, x = lon + 0.005, y = lat + 0.005), coords = c("x", "y"), crs = 4326)
  exp16 <- areas_all[areas_all$area_id == "PMNM-PM-expansion", ]
  pre <- pre[lengths(suppressMessages(sf::st_intersects(pts, exp16))) > 0, ]
  n_pre <- as.numeric(as.Date("2016-09-01") - as.Date("2015-01-01"))
  n_post <- as.numeric(as.Date("2026-10-01") - as.Date("2016-09-01"))
  post <- dplyr::bind_rows(bin01(w16[w16$time_range >= "2016-09", ]), sum_bins(bins, sprintf("Y%d", 2017:2026))) |>
    dplyr::group_by(lon, lat) |> dplyr::summarise(h = sum(h), .groups = "drop")
  crs <- gg_unit_crs("PM"); L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  e0 <- gg_unit_ext[["PM"]]; lon <- ifelse(post$lon > 0, post$lon - 360, post$lon)
  post <- post[lon >= e0$x[1] - 0.1 & lon <= e0$x[2] & post$lat >= e0$y[1] - 0.1 & post$lat <= e0$y[2] & post$h > 0, ]
  bc <- gg_cells(post, 0.1, crs, n_post); bc$k <- gg_cut(bc$v, gg_int_br, gg_int_labs)
  rc <- gg_cells(bin01(pre), 0.1, crs, n_pre); rc$k <- gg_cut(rc$v, gg_int_br, gg_int_labs)
  reds7 <- c("#fbd5d0", "#f5aaa1", "#ec8073", "#de5a4f", "#c0392b", "#952418", "#5e140c")
  rs <- gg_cell_size(0.1, crs); units <- "hours per day\nper 0.1° cell, ×10⁻³"
  # legends on the right, one item per row
  p <- gg_unit_map(bc, L, "PM", crs, fill_nrow = 7, line_nrow = 4) +
    ggplot2::labs(title = "Papahānaumokuākea: before and after the 2016 expansion") +
    ggplot2::guides(fill = ggplot2::guide_legend(title = paste0("All US fishing,\nSep 2016 - Sep 2026,\n", units), ncol = 1,
                                                 title.position = "top", order = 1)) +
    ggnewscale::new_scale_fill() +
    ggplot2::geom_tile(data = rc, ggplot2::aes(x, y, fill = k), width = rs[1], height = rs[2]) +
    ggplot2::scale_fill_manual(values = stats::setNames(reds7, gg_int_labs), drop = TRUE,
      name = paste0("Inside the 2016 expansion\nbefore the proclamation,\nJan 2015 - Aug 2016,\n", units),
      guide = ggplot2::guide_legend(ncol = 1, title.position = "top", order = 2)) +
    ggplot2::theme(legend.position = "right", legend.box = "vertical", legend.justification = c(0, 0.5),
                   legend.box.just = "left", legend.spacing.y = grid::unit(6, "pt"))
  gg_save(p, path, 10.4, 6.4, dpi = 230, trim = TRUE)
}
fig_gg_pmnm_bars <- function(pm_hours, path) {
  hy <- dplyr::filter(pm_hours, period_type == "year")
  y <- gg_unit_year(hy, "PM", yrs = 2015:2026)
  bars <- gg_unit_bars(y, "US longline apparent fishing hours per year: monument and buffer areas",
                       sub("^Red numbers", "Numbers", gg_inside_txt(y, "the monument", 2015)), split_year = 2016) +
    ggplot2::guides(fill = ggplot2::guide_legend(nrow = 2)) +
    # 2016 monument bar (year 2, first of 4 dodged bars): all of it Feb-Aug, before the Aug 26 proclamation
    ggplot2::annotate("segment", x = 1.55, y = 2190, xend = 1.68, yend = 1540, colour = gg_col$mon, linewidth = 0.6,
                      arrow = grid::arrow(length = grid::unit(0.09, "inches"), type = "closed")) +
    ggplot2::annotate("text", x = 0.55, y = 2250, label = "All 2016 hours happened\nbefore the proclamation", hjust = 0, vjust = 0,
                      size = 3.6, colour = gg_col$mon, lineheight = 0.95)
  m <- dplyr::filter(hy, area_id == "PMNM-PM-expansion") |>
    dplyr::mutate(gear = factor(gg_gear[gear_group(geartype)], levels = gg_gear), date = as.Date(paste0(time_range, "-01"))) |>
    dplyr::group_by(date, gear) |> dplyr::summarise(hours = sum(fishing_hours), .groups = "drop")
  pdate <- as.Date("2016-08-26")
  only_ll <- all(m$gear == gg_gear[["longline"]])
  # all longline: colour by period like the map (red = before the expansion, blue = after), as on the Johnston slide
  m$period <- factor(ifelse(m$date < as.Date("2016-09-01"), "Before the expansion", "After the expansion"),
                     levels = c("Before the expansion", "After the expansion"))
  mon <- ggplot2::ggplot(m, ggplot2::aes(date + 14, hours, fill = period)) +
    ggplot2::geom_col(width = 26) +
    ggplot2::geom_vline(xintercept = pdate, linetype = "22", colour = gg_col$ink2, linewidth = 0.4) +
    ggplot2::annotate("text", x = pdate + 60, y = Inf, label = "Expansion proclaimed\nAug 26, 2016", hjust = 0, vjust = 1.3,
                      size = 3.8, colour = gg_col$ink2, lineheight = 1) +
    ggplot2::scale_fill_manual(values = c(`Before the expansion` = gg_col$mon, `After the expansion` = gg_blues[4]), name = NULL) +
    ggplot2::scale_y_continuous(labels = scales::label_comma(), expand = ggplot2::expansion(c(0, 0.1))) +
    ggplot2::labs(title = "US longline apparent fishing hours per month inside the 2016 expansion",
                  subtitle = if (only_ll) "Only drifting longliners fished in this area (no purse seiners)" else NULL,
                  x = NULL, y = "Apparent fishing hours") +
    gg_theme(11) + gg_bars_theme() + gg_month_axis() +
    ggplot2::theme(legend.position = "inside", legend.position.inside = c(0.99, 0.62), legend.justification = c(1, 1),
                   legend.background = ggplot2::element_blank(), legend.direction = "horizontal")
  p <- patchwork::wrap_plots(mon, bars, ncol = 1, heights = c(0.8, 1)) & ggplot2::theme(text = ggplot2::element_text(size = 14))
  gg_save(p, path, 6.7, 6.9, dpi = 230, trim = TRUE, note = TRUE)
}

# Fleet context: US vessels per year by gear, and where the purse seiners fished
# Fleet context, 2 x 2: map of where each fleet fishes | US vessels per year
#                       where purse seiners fished       | where longliners fished
build_gear_bins <- function(pulls) {
  dplyr::bind_rows(lapply(pulls[grepl("/Y20(1[5-9]|2[0-6])/", pulls)], function(f) {
    d <- readRDS(f); if (!nrow(d)) return(NULL)
    d |> dplyr::mutate(gear = gear_group(geartype), lon = floor(round(lon * 10, 6)) / 10, lat = floor(round(lat * 10, 6)) / 10) |>
      dplyr::group_by(gear, lon, lat) |> dplyr::summarise(h = sum(apparent_fishing_hours), .groups = "drop")
  })) |> dplyr::group_by(gear, lon, lat) |> dplyr::summarise(h = sum(h), .groups = "drop")
}
# part = "map": where the two fleets fish; part = "vessels": US vessels per year (two images, placed side by side on the slide)
fig_gg_fleet <- function(d, gear_bins, areas_all, wcpfc, high_seas, land, path, part = c("map", "vessels")) {
  part <- match.arg(part)
  crs <- gg_crs(0, -150); dg <- 6378137 * pi / 180
  L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  ext <- gg_ext(c(118, -128), c(-50, 50), crs)
  cs <- gg_cell_size(0.1, crs, pad = 1) # no overlap under alpha
  # total hours per 0.1 deg cell, Jan 2016 - Sep 2026, same classes as the overview map (slide 5), one colour ramp per fleet
  cells <- function(g) {
    x <- gg_clip_cells(dplyr::filter(gear_bins, gear == g), wcpfc)
    x <- gg_cells(x, 0.1, crs, 1); x$k <- gg_cut(x$v, gg_tot_br, gg_tot_labs); x
  }
  lin <- gg_linear()
  # one ramp per gear, built from the gear colours
  gear_ramp <- function(col) grDevices::colorRampPalette(c("#f2f2f2", col, "#101010"))(11)[2:8]
  oranges <- gear_ramp(gg_col$ps)
  ps <- cells("purse_seine"); ll <- cells("longline")
  a <- 0.8
  leg <- function(title, ord) ggplot2::guide_legend(title = title, nrow = 1, title.position = "left", order = ord,
                                                     override.aes = list(alpha = a))
  map <- ggplot2::ggplot() +
    ggplot2::geom_tile(data = ps, ggplot2::aes(x, y, fill = if (lin) v else k), width = cs[1], height = cs[2], alpha = a) +
    (if (lin) gg_linear_fill(oranges, 500, "Tuna purse seine", order = 2)
     else ggplot2::scale_fill_manual(values = stats::setNames(oranges, gg_tot_labs), drop = TRUE, guide = leg("Tuna purse seine", 2))) +
    ggnewscale::new_scale_fill() +
    ggplot2::geom_tile(data = ll, ggplot2::aes(x, y, fill = if (lin) v else k), width = cs[1], height = cs[2], alpha = a) +
    (if (lin) gg_linear_fill(gear_ramp(gg_col$ll), 500, "Drifting longline", order = 1)
     else ggplot2::scale_fill_manual(values = stats::setNames(gear_ramp(gg_col$ll), gg_tot_labs), drop = TRUE,
                                     guide = leg("Drifting longline", 1))) +
    gg_lines(L, ext, 0.8, wcpfc = TRUE, mon_names = FALSE) +
    ggplot2::guides(colour = ggplot2::guide_legend(nrow = 1, order = 9, override.aes = list(linewidth = 0.8))) +
    ggplot2::scale_x_continuous(breaks = c(120, 140, 160, 180, -160, -140)) +
    ggplot2::coord_sf(crs = crs, xlim = ext$x, ylim = ext$y, expand = FALSE) +
    ggplot2::labs(title = "Where the two US fleets fish, Jan 2015 - Sep 2026",
                  subtitle = "US apparent fishing hours per 0.1° cell, inside the WCPFC Convention Area", x = NULL, y = NULL) +
    gg_theme(14) + ggplot2::theme(legend.position = "bottom", legend.box = "vertical", legend.box.just = "left",
                                  legend.justification = "left", legend.spacing.y = grid::unit(8, "pt"),
                                  legend.key.spacing.x = grid::unit(10, "pt"), legend.title = ggplot2::element_text(margin = ggplot2::margin(r = 12)))
  if (part == "map") return(gg_save(map, path, 8.4, 8.6, dpi = 200, trim = TRUE))
  f <- dplyr::filter(d$fleet_year, gear %in% names(gg_gear), year >= 2015) |> dplyr::mutate(gear = factor(gg_gear[gear], levels = gg_gear))
  yrs <- sort(unique(f$year))
  lab <- dplyr::filter(f, gear == gg_gear[["purse_seine"]], year %in% c(2017, 2018, 2025, 2026))
  p1 <- ggplot2::ggplot(f, ggplot2::aes(factor(year), vessels, fill = gear)) + gg_year_axis() +
    ggplot2::geom_col(position = ggplot2::position_dodge(0.8), width = 0.75) +
    ggplot2::geom_text(data = lab, ggplot2::aes(x = as.numeric(factor(year, levels = yrs)) + 0.2, label = vessels),
                       vjust = -0.4, size = 4.4, colour = gg_col$ps, fontface = "bold") +
    ggplot2::scale_fill_manual(values = gg_gear_col, name = NULL) +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(c(0, 0.08))) +
    ggplot2::labs(title = "US vessels fishing in the WCPFC area, per year", subtitle = "Distinct vessels with any apparent fishing",
                  x = NULL, y = "Vessels") +
    gg_theme(11) + gg_bars_theme() + ggplot2::theme(legend.position = "inside", legend.position.inside = c(0.99, 0.98),
                                                    legend.justification = c(1, 1), legend.background = ggplot2::element_blank())
  p1 <- p1 + ggplot2::theme(text = ggplot2::element_text(size = 15))
  if (!gg_titles()) p1 <- p1 + ggplot2::theme(legend.position = "top", legend.justification = "left", legend.direction = "horizontal")
  gg_save(p1, path, 8.2, 4.6, dpi = 200, trim = TRUE, note = TRUE)
}

# Hours inside the Papahānaumokuākea areas, from the cached 0.01 deg cells (no API calls). Pipeline 00 only
# summarised the Q1 areas, so these tiles are re-read and assigned to the PMNM areas here.
build_pmnm_hours <- function(pulls, requests, areas_all) {
  a <- areas_all[areas_all$site_code %in% "PM" | areas_all$area_id == "EEZ-HI", ]
  tiles <- c("W180_N20", "E160_N20", "W160_N20", "W180_N00", "E160_N00", "W160_N00")
  k <- which(requests$tile_id %in% tiles)
  out <- dplyr::bind_rows(lapply(k, function(i) assign_cells_to_areas(pulls[[i]], requests[i, ], a)))
  summarise_hours_by_area(out)
}

# ---- Slide: small daily chart of US fishing hours inside one band (from a daily vessel report) ----
# Days are coloured by trip: trips that left port before the reopening began (Apr 25) vs later trips.
fig_gg_unit_daily <- function(paths, trips, from, to, path) {
  d <- dplyr::bind_rows(lapply(paths, readRDS))
  stopifnot(nrow(d) > 0, length(unique(d$area_id)) == 1)
  d <- dplyr::mutate(d, day = as.Date(date))
  tr <- dplyr::filter(trips, area_id == d$area_id[1])
  j <- dplyr::inner_join(d, dplyr::select(tr, vessel_id, departure, return), by = "vessel_id", relationship = "many-to-many") |>
    dplyr::filter(day >= as.Date(departure), day <= as.Date(return))
  stopifnot(nrow(j) == nrow(d)) # every day with band fishing belongs to exactly one trip
  early <- as.Date(tr$departure) < gg_window[1]
  labs <- c(sprintf("First %d trips", sum(early)), sprintf("%d later trips", sum(!early)))
  j$group <- factor(ifelse(as.Date(j$departure) < gg_window[1], labs[1], labs[2]), levels = rev(labs))
  h <- dplyr::summarise(dplyr::group_by(j, day, group), hours = sum(hours), .groups = "drop")
  h <- h[h$day >= as.Date(from) & h$day <= as.Date(to), ]
  starts <- seq(as.Date(cut(as.Date(from), "month")), as.Date(to) + 1, by = "month")
  starts <- starts[starts > as.Date(from) & starts <= as.Date(to)]
  edges <- c(as.Date(from) - 0.5, starts - 0.5, as.Date(to) + 0.5)
  mids <- edges[-length(edges)] + diff(edges) / 2
  starts <- starts - 0.5
  p <- ggplot2::ggplot(h, ggplot2::aes(day, hours, fill = group)) +
    ggplot2::annotate("rect", xmin = gg_window[1] - 0.5, xmax = gg_window[2] - 0.5, ymin = -Inf, ymax = Inf, fill = gg_col$shade) +
    ggplot2::geom_col(width = 1) +
    ggplot2::scale_fill_manual(values = stats::setNames(c(gg_col$mon, "#ec8f86"), labs), breaks = labs, name = NULL) +
    # month labels centred on the visible part of each month, ticks at month boundaries (like the yearly axes)
    ggplot2::scale_x_date(breaks = mids, labels = format(mids, "%b"), minor_breaks = starts, expand = c(0, 0),
                          limits = c(as.Date(from) - 0.5, as.Date(to) + 0.5), guide = ggplot2::guide_axis(minor.ticks = TRUE)) +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(c(0, 0.06))) +
    ggplot2::labs(title = "US apparent fishing hours per day inside the band", subtitle = "Shaded: reopening, Apr 25 - Aug 8, 2025",
                  x = NULL, y = NULL) +
    gg_theme(19) + ggplot2::theme(panel.grid.minor = ggplot2::element_blank(), panel.grid.major.x = ggplot2::element_blank(),
                                  plot.title.position = "plot", axis.ticks.length.x = grid::unit(0, "pt"),
                                  axis.minor.ticks.length.x = grid::unit(6, "pt"),
                                  legend.position = "inside", legend.position.inside = c(0.92, 0.96), legend.justification = c(1, 1),
                                  legend.direction = "horizontal", legend.background = ggplot2::element_blank(),
                                  legend.key.size = grid::unit(14, "pt"), legend.text = ggplot2::element_text(size = 15))
  gg_save(p, path, 6.4, 3.45)
}

# ---- Title slide: a clean banner map (all US effort + monument outlines; no legend, labels or axes) ----
fig_gg_title_map <- function(bins, areas_all, wcpfc, high_seas, land, path, hatch = FALSE) {
  crs <- gg_crs(0, -150)
  L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  # oversized panel (1056 x 1500 px) placed so it overflows the slide on the left, top and bottom: whatever the window
  # shape, the left side is covered with no white margins. Right edge at the 150W data limit (= the panel's right edge).
  e <- gg_ext(c(134.5, -150), c(0, 0), crs)
  e$y <- 8.2 * 6378137 * pi / 180 + c(-1, 1) * diff(e$x) * 1500 / 1056 / 2 # metres; centred on 8.2N
  b <- sum_bins(bins, grep("^Y", names(bins), value = TRUE))
  cells <- gg_cells(b, 0.1, crs)
  cells$k <- gg_cut(cells$v, gg_tot_br, gg_tot_labs)
  cells <- gg_in_ext(cells, e)
  cs <- gg_cell_size(0.1, crs)
  lin <- gg_linear()
  # each monument as one outline (core + expansion dissolved, no inner lines)
  old <- sf::sf_use_s2(FALSE); on.exit(suppressMessages(sf::sf_use_s2(old)), add = TRUE)
  m <- L$mon[L$mon$area_type %in% c("core", "expansion"), ]
  mon <- suppressWarnings(suppressMessages(sf::st_buffer(sf::st_buffer(dplyr::summarise(dplyr::group_by(m, site_code)), 50), -50)))
  # optional diagonal hatching inside the monuments: parallel lines clipped to the monument outlines
  hl <- NULL
  if (hatch) {
    bb <- sf::st_bbox(mon); sp <- 120000; d <- diff(bb[c("xmin", "xmax")]) + diff(bb[c("ymin", "ymax")])
    off <- seq(-d, d, by = sp)
    ln <- sf::st_sfc(lapply(off, function(o) sf::st_linestring(rbind(c(bb[["xmin"]] + o, bb[["ymin"]]),
      c(bb[["xmin"]] + o + d, bb[["ymin"]] + d)))), crs = sf::st_crs(mon))
    hl <- suppressWarnings(sf::st_intersection(ln, sf::st_union(mon)))
  }
  p <- ggplot2::ggplot() +
    ggplot2::geom_tile(data = cells, ggplot2::aes(x, y, fill = if (lin) v else k), width = cs[1], height = cs[2], show.legend = FALSE) +
    (if (lin) gg_linear_fill(gg_blues, 500, NULL, guide = FALSE) else ggplot2::scale_fill_manual(values = stats::setNames(gg_blues, gg_tot_labs))) +
    ggplot2::geom_sf(data = L$land, fill = "#dcd7cc", colour = "#b3a994", linewidth = 0.3) +
    ggplot2::geom_sf(data = L$hs, fill = NA, colour = gg_col$hs, linewidth = 0.35) +
    ggplot2::geom_sf(data = L$eez, fill = NA, colour = gg_col$eez, linewidth = 0.45) +
    (if (!is.null(hl)) ggplot2::geom_sf(data = hl, colour = "#6b7780", linewidth = 0.45)) +
    ggplot2::geom_sf(data = mon, fill = NA, colour = if (hatch) "#6b7780" else gg_col$ink, linewidth = if (hatch) 0.45 else 0.55) +
    ggplot2::coord_sf(crs = crs, xlim = e$x, ylim = e$y, expand = FALSE, datum = NA) +
    ggplot2::theme_void() +
    ggplot2::theme(panel.background = ggplot2::element_rect(fill = "#f4f8fa", colour = NA),
                   plot.background = ggplot2::element_rect(fill = "#f4f8fa", colour = NA), plot.margin = ggplot2::margin(0, 0, 0, 0))
  w <- 10.56; h <- 15
  gg_save(p, path, w, h, dpi = 150)
}
