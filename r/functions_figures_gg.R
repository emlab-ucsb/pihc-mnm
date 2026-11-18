# ggplot2 figures for the Q1 slides --------------------------------------------------------------
# Maps use coord_sf with ggplot's default graticule axes, in an equirectangular projection centred on
# the Pacific (so it draws in one piece). Insets are drawn the standard way: a box on the parent map,
# connector lines, and the zoomed map as an inset panel. All figures share one palette:
#   gear:  drifting longline blue, tuna purse seine orange
#   areas: monuments red, rest of US EEZs mustard, other EEZs taupe, high seas green (same colours as the map lines)
#   rings: purples (10/25/50 km outside a monument)
# Map legends only list what can be seen in that map.

gg_col <- list(ll = "#2a78d6", ps = "#eb6834", ink = "#12202a", ink2 = "#4b5a64", ocean = "#f3f6f8",
               land = "#d8d4cb", land_line = "#b9b3a6", ring = "#9aa7b0", shade = "#e3eff4", connector = "#8a96a0",
               mon = "#c0392b", eez = "#d4a106", other = "#4e3d33", hs = "#1f8a5c", hs_area = "#8fcfbd", wcpfc = "#4b5a64", total = "#3d4650")
gg_area <- c(Monuments = gg_col$mon, `Rest of US EEZs` = gg_col$eez, `Other EEZs` = gg_col$other, `High seas` = gg_col$hs_area)
gg_rings <- c(`0-10 km` = "#4b3aa8", `10-25 km` = "#8b7fd9", `25-50 km` = "#c9c1f0")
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
                        breaks = seq(as.Date("2015-07-01"), as.Date("2026-07-01"), by = "year"), date_labels = "%Y",
                        minor_breaks = seq(as.Date("2015-01-01"), as.Date("2026-01-01"), by = "year"),
                        guide = ggplot2::guide_axis(minor.ticks = TRUE)),
  ggplot2::theme(axis.ticks.length.x = grid::unit(0, "pt"), axis.minor.ticks.length.x = grid::unit(5, "pt"),
                 panel.grid.major.x = ggplot2::element_blank(),
                 panel.grid.minor.x = ggplot2::element_line(colour = "#e3e8eb", linewidth = 0.3)))
g_window_rect <- function() ggplot2::annotate("rect", xmin = gg_window[1], xmax = gg_window[2], ymin = -Inf, ymax = Inf, fill = gg_col$shade)
# reopening window drawn in front of the data (translucent, dashed edges), so it can't hide behind areas
# the whole months touched by the reopening are shaded (monthly bars span whole months; April and August
# are partial: Apr 25-30 and Aug 1-8); no lines at the exact dates, since a monthly bar cannot be split
gg_window_front <- function() list(
  ggplot2::annotate("rect", xmin = as.Date("2025-04-01"), xmax = as.Date("2025-09-01"), ymin = -Inf, ymax = Inf, fill = "#5b8db8", alpha = 0.18))
gg_save <- function(p, path, w, h, dpi = 160) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  ggplot2::ggsave(path, p, width = w, height = h, dpi = dpi, bg = "white")
  path
}
# yearly axes: the data end in September 2026
gg_year_labels <- function(x) ifelse(x == "2026", "2026\n(Jan-Sep)", x)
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
gg_cell_size <- function(res, crs) { p <- gg_proj(c(-170, -170 + res), c(0, res), crs); abs(p[2, ] - p[1, ]) }
# hours -> hours per 1,000 km2 (optionally per day), with projected cell centres
gg_cells <- function(b, res, crs, days = 1) {
  km2 <- (res * 111.32)^2 * cos((b$lat + res / 2) * pi / 180)
  p <- gg_proj(b$lon + res / 2, b$lat + res / 2, crs)
  dplyr::mutate(b, v = 1000 * h / km2 / days, x = p[, 1], y = p[, 2])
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
gg_lines <- function(L, e, lw = 1, rings = NULL, sectors = FALSE, wcpfc = TRUE, nrow = 1, mon_names = TRUE) {
  a <- L$a
  sets <- list(
    `10/25/50 km rings` = if (!is.null(rings)) list(d = a[a$layer == "buffer" & a$site_code %in% rings, ], w = 0.25, lt = "solid", col = gg_col$ring),
    `American Samoa EEZ sectors` = if (sectors) list(d = a[a$layer == "as_sector", ], w = 0.3, lt = "22", col = gg_col$eez),
    `High seas boundary` = list(d = L$hs, w = 0.25, lt = "solid", col = gg_col$hs),
    `US EEZs` = list(d = L$eez, w = 0.35, lt = "solid", col = gg_col$eez),
    Monuments = list(d = L$mon, w = 0.45, lt = "solid", col = gg_col$ink),
    `WCPFC Convention Area` = if (wcpfc) list(d = L$wc, w = 0.4, lt = "solid", col = gg_col$wcpfc))
  sets <- Filter(Negate(is.null), sets)
  for (k in names(sets)) sets[[k]]$d <- gg_visible(sets[[k]]$d, e)
  sets <- Filter(function(s) nrow(s$d) > 0, sets)
  labs <- stats::setNames(names(sets), names(sets))
  if ("Monuments" %in% names(sets) && mon_names) {
    m <- unique(sets$Monuments$d$monument); m <- gg_mon_names[intersect(names(gg_mon_names), m)]
    labs["Monuments"] <- sprintf("Monument%s (%s)", if (length(m) > 1) "s" else "", paste(m, collapse = ", "))
  }
  c(lapply(names(sets), function(k) ggplot2::geom_sf(data = sets[[k]]$d, ggplot2::aes(colour = !!k), fill = NA,
                                                      linewidth = sets[[k]]$w * lw, linetype = sets[[k]]$lt)),
    list(ggplot2::geom_sf(data = L$land, fill = gg_col$land, colour = gg_col$land_line, linewidth = 0.1),
         ggplot2::scale_colour_manual(values = vapply(sets, `[[`, "", "col"), breaks = names(sets), labels = labs, name = NULL,
                                      guide = ggplot2::guide_legend(nrow = nrow, order = 9,
                                                                    override.aes = list(linewidth = 0.8, linetype = vapply(sets, `[[`, "", "lt"))))))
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
                         vjust = -0.4, size = 3.2, colour = gg_col$ink) +
      ggplot2::scale_fill_manual(values = gg_gear_col, name = NULL, drop = FALSE) +
      ggplot2::labs(title = ttl, x = NULL, y = ylab) + gg_theme() + gg_bars_theme() + gg_month_axis()
  }
  p1 <- base(h, "US fishing hours inside the reopened 50-200 nm band, per month", "Fishing hours", scales::label_comma(1)) +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(c(0, 0.12)), labels = scales::label_comma()) +
    ggplot2::annotate("text", x = as.Date("2025-03-15"), y = Inf, label = "Reopening, Apr 25 - Aug 8, 2025\n(shaded: Apr-Aug; April and August partial)", hjust = 1, vjust = 1.3, size = 3.2, colour = gg_col$ink2)
  p2 <- base(v, "US vessels fishing inside the band, per month", "Vessels", function(x) x) +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(c(0, 0.15)), breaks = scales::breaks_pretty())
  p <- patchwork::wrap_plots(p1, p2, ncol = 1, guides = "collect") & ggplot2::theme(legend.position = "bottom")
  gg_save(p, path, 13, 6.6)
}

# ---- Slide: monthly share inside, where it happened in 2025, monthly hours by where they happened ----
fig_gg_share_where <- function(d, reopening, hours_w2025, path) {
  ms <- q1_months(); md <- as.Date(paste0(ms, "-01"))
  tot <- sapply(ms, function(m) val(d$total_month, month = m)); mon <- sapply(ms, function(m) val(d$mon_month, month = m))
  sh <- data.frame(date = md, pct = ifelse(tot > 0, 100 * mon / tot, 0))
  win <- sh[sh$date >= as.Date("2025-04-01") & sh$date <= as.Date("2025-08-01"), ]
  # exact reopening window (Apr 25 - Aug 8) from the W2025 pull, not the calendar months
  wh <- dplyr::filter(hours_w2025, period_id == "W2025")
  wmon <- sum(wh$fishing_hours[wh$layer == "monument"])
  wtot <- sum(wh$fishing_hours[wh$layer == "eez" | wh$area_id %in% c("REGION-HS", "REGION-OTHER")])
  win_lab <- paste0(sprintf("Exact reopening window, Apr 25 - Aug 8: %.1f%%\n", 100 * wmon / wtot), "Calendar months: ",
                    paste(sprintf("%s %.1f%%", month.abb[as.integer(format(win$date, "%m"))], win$pct), collapse = " · "))
  p1 <- ggplot2::ggplot(sh, ggplot2::aes(date + 14, pct)) +
    ggplot2::geom_col(fill = gg_col$mon, width = 26) + gg_window_front() +
    ggplot2::annotate("label", x = as.Date("2025-01-01"), y = max(sh$pct) * 0.97, label = win_lab, hjust = 1, vjust = 1,
                      size = 3.3, colour = gg_col$mon, fill = "white", label.size = 0, lineheight = 1.05) +
    ggplot2::scale_y_continuous(labels = function(x) paste0(x, "%"), expand = ggplot2::expansion(c(0, 0.08))) +
    ggplot2::labs(title = "Share of US fishing hours inside the monuments, per month",
                  subtitle = "Hours inside PIHMNM and Rose Atoll / all US hours in the WCPFC Convention Area (both gears). Shaded: the 2025 reopening", x = NULL, y = NULL) +
    gg_theme(11) + gg_bars_theme() + gg_month_axis()
  units <- c(`PIHMNM-JO-expansion` = "Johnston", `PIHMNM-JV-expansion` = "Jarvis", `PIHMNM-WK-expansion` = "Wake")
  w <- data.frame(area_id = names(units), unit = factor(units, levels = units))
  w$hours <- sapply(w$area_id, function(id) val(reopening, "fishing_hours", area_id = id, year = 2025))
  w$vessels <- sapply(w$area_id, function(id) val(reopening, "n_vessels", area_id = id, year = 2025))
  w$lab <- sprintf("%s h · %d vessel%s", scales::comma(w$hours, 1), w$vessels, ifelse(w$vessels == 1, "", "s"))
  p2 <- ggplot2::ggplot(w, ggplot2::aes(hours, unit)) +
    ggplot2::geom_col(fill = gg_col$total, width = 0.6) +
    ggplot2::geom_text(ggplot2::aes(label = lab), hjust = -0.08, size = 3.4, colour = gg_col$ink) +
    ggplot2::scale_y_discrete(limits = rev) +
    ggplot2::scale_x_continuous(labels = scales::label_comma(), expand = ggplot2::expansion(c(0, 0.55))) +
    ggplot2::labs(title = "Where it happened: Apr 25 - Aug 8, 2025",
                  subtitle = "US hours and vessels inside each 50-200 nm band (all drifting longline)", x = "Fishing hours", y = NULL) +
    gg_theme(11) + ggplot2::theme(panel.grid.major.y = ggplot2::element_blank(), panel.grid.minor = ggplot2::element_blank())
  g <- function(x) sapply(ms, function(m) val(x, month = m))
  monm <- g(d$dom_month$mon); k <- names(gg_area)
  dm <- data.frame(date = rep(md, 4), where = factor(rep(k, each = length(ms)), levels = rev(k)),
                   hours = c(monm, pmax(0, g(d$dom_month$eez) - monm), g(d$dom_month$other), g(d$dom_month$hs)))
  p3 <- ggplot2::ggplot(dm, ggplot2::aes(date, hours, fill = where)) +
    ggplot2::geom_area(position = "stack") + gg_window_front() +
    ggplot2::scale_fill_manual(values = gg_area, breaks = k, name = NULL, guide = ggplot2::guide_legend(nrow = 1)) +
    ggplot2::scale_y_continuous(labels = scales::label_comma(), expand = ggplot2::expansion(c(0, 0.05))) +
    ggplot2::labs(title = "US fishing hours per month, by where they happened",
                  subtitle = "WCPFC Convention Area split into areas that don't overlap (both gears). Shaded: the 2025 reopening", x = NULL, y = "Fishing hours") +
    gg_theme(11) + gg_bars_theme() + gg_month_axis()
  p <- (patchwork::wrap_plots(p1, p2, widths = c(1.45, 1)) / p3) + patchwork::plot_layout(heights = c(1, 1))
  gg_save(p, path, 14, 8.4)
}

# ---- Slide: where it happened (study area -> region inset -> Johnston and Jarvis insets) ----
fig_gg_where_map <- function(bins, red, areas_all, wcpfc, high_seas, land, path) {
  crs <- gg_crs(0, -150); dg <- 6378137 * pi / 180
  L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  all <- gg_clip_cells(sum_bins(bins, grep("^Y", names(bins), value = TRUE)), wcpfc)
  br <- c(0, 25, 100, 250, 1000, 2500, 5000, Inf); labs <- c("<25", "25-100", "100-250", "250-1k", "1k-2.5k", "2.5k-5k", "5k+")
  rbr <- c(0, 10, 25, 50, 100, Inf); rlabs <- c("<10", "10-25", "25-50", "50-100", "100+")
  fine <- gg_cells(all, 0.1, crs); fine$k <- gg_cut(fine$v, br, labs)
  rc <- gg_cells(red, 0.1, crs); rc$k <- gg_cut(rc$v, rbr, rlabs)
  main <- list(x = sf::st_bbox(L$wc)[c(1, 3)] + c(-1, 1) * dg, y = sf::st_bbox(L$wc)[c(2, 4)] + c(-1, 1) * dg)
  layers <- function(cells, res, e, lw = 1) {
    cs <- gg_cell_size(res, crs); rs <- gg_cell_size(0.1, crs)
    c(list(
      gg_ocean(L),
      ggplot2::geom_tile(data = cells, ggplot2::aes(x, y, fill = k), width = cs[1], height = cs[2]),
      ggplot2::scale_fill_manual(values = stats::setNames(gg_blues, labs), name = "US fishing hours per 1,000 km², 2015-2026",
                                 guide = ggplot2::guide_legend(nrow = 1, title.position = "top", order = 1)),
      ggnewscale::new_scale_fill(),
      ggplot2::geom_tile(data = rc, ggplot2::aes(x, y, fill = k), width = rs[1], height = rs[2]),
      ggplot2::scale_fill_manual(values = stats::setNames(gg_reds, rlabs), name = "Inside the reopened band, Apr 25 - Aug 8, 2025 (hours per 1,000 km²)",
                                 guide = ggplot2::guide_legend(nrow = 1, title.position = "top", order = 2))),
      gg_lines(L, e, lw, nrow = 2))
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
  r_reg <- list(x = main$x[2] + gap + c(0, wr), y = ymid + c(-hr, hr) / 2)
  c0 <- r_reg$x[2] + gap
  r_jo <- list(x = c0 + (wcol - hz * asp(jo)) / 2 + c(0, hz * asp(jo)), y = ymid + gap / 2 + c(0, hz))
  r_jv <- list(x = c0 + (wcol - hz * asp(jv)) / 2 + c(0, hz * asp(jv)), y = ymid - gap / 2 - c(hz, 0))
  to_canvas <- function(e, from, to) list(x = to$x[1] + (e$x - from$x[1]) / diff(from$x) * diff(to$x),
                                         y = to$y[1] + (e$y - from$y[1]) / diff(from$y) * diff(to$y))
  jo_c <- to_canvas(jo, reg, r_reg); jv_c <- to_canvas(jv, reg, r_reg)
  seg <- function(x1, y1, x2, y2) ggplot2::annotate("segment", x = x1, y = y1, xend = x2, yend = y2, colour = gg_col$connector,
                                                    linewidth = 0.35, linetype = "dashed")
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
    lab(167.6, 14.3, "Wake: no US fishing", size = 3.2, colour = gg_col$ink, fontface = "bold"),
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
  gg_save(p, path, 17, 7)
}

# ---- per-unit detail maps ----
gg_int_br <- c(0, 0.025, 0.05, 0.1, 0.25, 0.5, 1, Inf)
gg_int_labs <- c("<0.025", "0.025-0.05", "0.05-0.1", "0.1-0.25", "0.25-0.5", "0.5-1", "1+")
gg_unit_ext <- list(JO = list(x = c(-176.5, -162.5), y = c(10.5, 23)), JV = list(x = c(-165, -155), y = c(-5, 4)),
                    HB = list(x = c(-179.95, -172.3), y = c(-3.7, 4.9)), PK = list(x = c(-166.5, -158.5), y = c(2, 10.5)),
                    RA = list(x = c(-174.3, -164.7), y = c(-18.2, -9.5)), PM = list(x = c(-183, -159.5), y = c(17.8, 33)))
gg_unit_name <- c(JO = "Johnston", JV = "Jarvis", HB = "Howland & Baker", PK = "Kingman & Palmyra", RA = "Rose Atoll",
                  PM = "Papahānaumokuākea")
gg_unit_crs <- function(code) gg_crs(round(mean(gg_unit_ext[[code]]$y)), 180)

gg_unit_map <- function(cells, L, code, crs, facet = FALSE, lw = 1.6, fill_nrow = 1, line_nrow = 1) {
  e0 <- gg_unit_ext[[code]]; e <- gg_ext(e0$x, e0$y, crs); cs <- gg_cell_size(0.1, crs)
  cells <- gg_in_ext(cells, e)
  ggplot2::ggplot() +
    ggplot2::geom_tile(data = cells, ggplot2::aes(x, y, fill = k), width = cs[1], height = cs[2], show.legend = c(fill = TRUE, colour = FALSE)) +
    ggplot2::scale_fill_manual(values = stats::setNames(gg_blues, gg_int_labs), name = "US fishing hours per day per 1,000 km² (0.1° cells)",
                               guide = ggplot2::guide_legend(nrow = fill_nrow, title.position = "top", order = 1)) +
    gg_lines(L, e, lw, rings = code, sectors = code == "RA", wcpfc = FALSE, nrow = line_nrow) +
    (if (facet) ggplot2::facet_wrap(~period)) +
    ggplot2::coord_sf(crs = crs, xlim = e$x, ylim = e$y, expand = FALSE) +
    ggplot2::scale_x_continuous(breaks = if (code == "PM") c(180, -175, -170, -165, -160) else scales::breaks_pretty(4)) +
    ggplot2::labs(x = NULL, y = NULL) + gg_theme(11) +
    ggplot2::theme(panel.background = ggplot2::element_rect(fill = gg_col$ocean), panel.grid = ggplot2::element_blank(),
                   legend.box = "vertical", legend.box.just = "left")
}
gg_per_day_cells <- function(bins, ps, days, code, crs) {
  e0 <- gg_unit_ext[[code]]
  m <- sum_bins(bins, ps)
  lon <- ifelse(m$lon > 0 & e0$x[1] < -179, m$lon - 360, m$lon)
  m <- m[lon >= e0$x[1] - 0.1 & lon <= e0$x[2] & m$lat >= e0$y[1] - 0.1 & m$lat <= e0$y[2] & m$h > 0, ]
  m <- gg_cells(m, 0.1, crs, days); m$k <- gg_cut(m$v, gg_int_br, gg_int_labs); m
}
gg_unit_map_all <- function(bins, L, code, crs, ...) {
  nd <- as.numeric(as.Date("2026-10-01") - as.Date("2016-01-01"))
  gg_unit_map(gg_per_day_cells(bins, sprintf("Y%d", 2016:2026), nd, code, crs), L, code, crs, ...) +
    ggplot2::labs(title = sprintf("%s: all dates, Jan 2016 - Sep 2026", gg_unit_name[[code]]))
}

# Johnston / Jarvis: monthly hours in the band (top) + intensity maps, band closed vs reopening (bottom)
fig_gg_band_unit <- function(d, bins, areas_all, wcpfc, high_seas, land, code, path) {
  crs <- gg_unit_crs(code); L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  n_closed <- as.numeric(as.Date("2025-01-01") - as.Date("2016-01-01")); n_win <- as.numeric(diff(gg_window))
  cl <- c("All dates 2016-2024 (band closed)", "Apr 25 - Aug 8, 2025 (reopening)")
  cells <- dplyr::bind_rows(
    dplyr::mutate(gg_per_day_cells(bins, sprintf("Y%d", 2016:2024), n_closed, code, crs), period = cl[1]),
    dplyr::mutate(gg_per_day_cells(bins, "W2025", n_win, code, crs), period = cl[2]))
  cells$period <- factor(cells$period, levels = cl)
  map <- gg_unit_map(cells, L, code, crs, facet = TRUE, line_nrow = 1)
  x <- dplyr::filter(d$band_month_site, site == code, gear %in% names(gg_gear)) |>
    dplyr::mutate(date = as.Date(paste0(month, "-01")), gear = factor(gg_gear[gear], levels = gg_gear))
  bars <- ggplot2::ggplot(x, ggplot2::aes(date + 14, hours, fill = gear)) +
    ggplot2::geom_col(width = 26) + gg_window_front() +
    ggplot2::scale_fill_manual(values = gg_gear_col, name = NULL) +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(c(0, 0.1)), labels = scales::label_comma()) +
    ggplot2::labs(title = sprintf("%s: US fishing hours per month inside the 50-200 nm band", gg_unit_name[[code]]),
                  subtitle = "Shaded: reopening months (Apr 25 - Aug 8, 2025; April and August partial)", x = NULL, y = "Fishing hours") + gg_theme(11) + gg_bars_theme() +
    gg_month_axis() +
    ggplot2::theme(legend.position = "inside", legend.position.inside = c(0.01, 0.97), legend.justification = c(0, 1),
                   legend.background = ggplot2::element_blank(), legend.direction = "horizontal")
  # size the figure so the two map panels span the same width as the monthly chart
  e <- gg_ext(gg_unit_ext[[code]]$x, gg_unit_ext[[code]]$y, crs)
  W <- 12; panel_w <- (W - 0.9) / 2; map_h <- panel_w / (diff(e$x) / diff(e$y)); bars_h <- 1.9
  p <- patchwork::wrap_plots(bars, map, ncol = 1, heights = c(bars_h, map_h))
  gg_save(p, path, W, bars_h + map_h + 2.9)
}

# hours per year inside a monument, its rings and (optionally) the rest of its EEZ
gg_unit_year <- function(hy, code, rest_eez = FALSE, yrs = 2016:2026) {
  pre <- switch(code, RA = "RAMNM-RA", PM = "PMNM-PM", paste0("PIHMNM-", code))
  inside <- if (code == "PM") c(`2016 expansion` = "PMNM-PM-expansion") else c(Monument = paste0(pre, "-core"))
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
gg_unit_bars <- function(y, title, subtitle) {
  cols <- c(stats::setNames(gg_col$mon, levels(y$zone)[1]), gg_rings, `Rest of EEZ` = gg_col$eez)[levels(y$zone)]
  y$lab <- ifelse(y$inside, gg_num(y$hours), NA)
  top <- max(y$hours)
  p <- ggplot2::ggplot(y, ggplot2::aes(factor(year), hours, fill = zone, group = zone)) + gg_year_axis() +
    ggplot2::geom_col(position = ggplot2::position_dodge(0.85), width = 0.8, show.legend = TRUE) +
    ggplot2::geom_text(ggplot2::aes(label = lab, y = hours + 0.02 * top), position = ggplot2::position_dodge(0.85),
                       vjust = 0, size = 3, colour = gg_col$mon, fontface = "bold", na.rm = TRUE) +
    ggplot2::scale_fill_manual(values = cols, name = NULL, drop = FALSE) +
    ggplot2::scale_y_continuous(labels = scales::label_comma(), expand = ggplot2::expansion(c(0, 0.1))) +
    ggplot2::labs(title = title, subtitle = subtitle, x = NULL, y = "Fishing hours") +
    gg_theme(11) + gg_bars_theme() + ggplot2::theme(legend.position = "bottom")
  p
}
gg_inside_txt <- function(y, what = "the monument", from = 2016) {
  h <- sum(y$hours[y$inside])
  if (h > 0) sprintf("Red numbers: hours inside %s (%d - Sep 2026 total: %s h)", what, from, gg_num(h))
  else sprintf("Red numbers: hours inside %s (none in %d - Sep 2026)", what, from)
}

# Rose Atoll: map figure, and a plots figure (monument/rings per year + American Samoa EEZ sectors per year, all gears)
fig_gg_rose_map <- function(bins, areas_all, wcpfc, high_seas, land, path) {
  crs <- gg_unit_crs("RA"); L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  gg_save(gg_unit_map_all(bins, L, "RA", crs, fill_nrow = 2, line_nrow = 2), path, 6.2, 7, dpi = 230)
}
fig_gg_rose_plots <- function(d, path) {
  y <- gg_unit_year(d$zone_y16, "RA")
  bars <- gg_unit_bars(y, "Rose Atoll: US fishing hours per year, monument and rings", gg_inside_txt(y))
  s <- dplyr::filter(d$zone_y16, layer == "as_sector") |> dplyr::group_by(area_id, year) |>
    dplyr::summarise(hours = sum(fishing_hours), .groups = "drop") |>
    dplyr::mutate(sector = factor(c(`AS-N` = "North", `AS-C` = "Central", `AS-SE` = "South-east (incl. Rose Atoll)")[area_id],
                                  levels = c("North", "Central", "South-east (incl. Rose Atoll)")))
  sec <- ggplot2::ggplot(s, ggplot2::aes(factor(year), hours, colour = sector, group = sector)) + gg_year_axis() +
    ggplot2::geom_line(linewidth = 0.9) + ggplot2::geom_point(size = 1.8) +
    ggplot2::scale_colour_manual(values = c("#e8c35a", "#d4a106", "#8a6800"), name = NULL) +
    ggplot2::scale_y_continuous(labels = scales::label_comma(), limits = c(0, NA), expand = ggplot2::expansion(c(0, 0.08))) +
    ggplot2::labs(title = "American Samoa EEZ: US fishing hours per year by sector", subtitle = "All gears; whole sectors", x = NULL, y = "Fishing hours") +
    gg_theme(11) + ggplot2::theme(panel.grid.minor = ggplot2::element_blank())
  gg_save(patchwork::wrap_plots(bars, sec, ncol = 1), path, 7.2, 7, dpi = 230)
}

# Howland & Baker and Kingman & Palmyra: a maps figure (stacked, one legend) and a bars figure (stacked, one legend)
fig_gg_hb_pk_maps <- function(bins, areas_all, wcpfc, high_seas, land, path) {
  m <- lapply(c("HB", "PK"), function(code) {
    crs <- gg_unit_crs(code); L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
    gg_unit_map_all(bins, L, code, crs, fill_nrow = 2, line_nrow = 2)
  })
  p <- patchwork::wrap_plots(m, ncol = 1, guides = "collect") & ggplot2::theme(legend.position = "bottom", legend.box = "vertical")
  gg_save(p, path, 5.2, 8.6, dpi = 230)
}
fig_gg_hb_pk_bars <- function(d, path) {
  b <- lapply(c("HB", "PK"), function(code) {
    y <- gg_unit_year(d$zone_y16, code, rest_eez = TRUE)
    gg_unit_bars(y, sprintf("%s: US fishing hours per year", gg_unit_name[[code]]), gg_inside_txt(y))
  })
  p <- patchwork::wrap_plots(b, ncol = 1, guides = "collect") & ggplot2::theme(legend.position = "bottom")
  gg_save(p, path, 10, 8.6, dpi = 230)
}

# Papahānaumokuākea: map figure and bars figure (2016 expansion + rings; the 2006 monument only flagged if fished)
# Papahānaumokuākea map: blue = all US fishing after the proclamation (Sep 2016 - Sep 2026), red = fishing inside the
# 2016 expansion before it (Jan 2015 - Aug 2016); both in hours per day per 1,000 km2 with the same classes.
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
  rs <- gg_cell_size(0.1, crs); units <- "(hours per day per 1,000 km², 0.1° cells)"
  p <- gg_unit_map(bc, L, "PM", crs, fill_nrow = 1, line_nrow = 1) +
    ggplot2::labs(title = "Papahānaumokuākea: before and after the 2016 expansion") +
    ggplot2::guides(fill = ggplot2::guide_legend(title = paste("All US fishing, Sep 2016 - Sep 2026", units), nrow = 1,
                                                 title.position = "top", order = 1)) +
    ggnewscale::new_scale_fill() +
    ggplot2::geom_tile(data = rc, ggplot2::aes(x, y, fill = k), width = rs[1], height = rs[2]) +
    ggplot2::scale_fill_manual(values = stats::setNames(reds7, gg_int_labs), drop = TRUE,
      name = paste("Inside the 2016 expansion before the proclamation, Jan 2015 - Aug 2016", units),
      guide = ggplot2::guide_legend(nrow = 1, title.position = "top", order = 2))
  gg_save(p, path, 9.4, 7.2, dpi = 230)
}
fig_gg_pmnm_bars <- function(pm_hours, path) {
  hy <- dplyr::filter(pm_hours, period_type == "year")
  y <- gg_unit_year(hy, "PM", yrs = 2015:2026)
  bars <- gg_unit_bars(y, "US fishing hours per year: 2016 expansion and rings",
                       gg_inside_txt(y, "the 2016 expansion", 2015))
  m <- dplyr::filter(hy, area_id == "PMNM-PM-expansion") |>
    dplyr::mutate(gear = factor(gg_gear[gear_group(geartype)], levels = gg_gear), date = as.Date(paste0(time_range, "-01"))) |>
    dplyr::group_by(date, gear) |> dplyr::summarise(hours = sum(fishing_hours), .groups = "drop")
  pdate <- as.Date("2016-08-26")
  mon <- ggplot2::ggplot(m, ggplot2::aes(date + 14, hours, fill = gear)) +
    ggplot2::geom_col(width = 26) +
    ggplot2::geom_vline(xintercept = pdate, linetype = "22", colour = gg_col$ink2, linewidth = 0.4) +
    ggplot2::annotate("text", x = pdate + 60, y = Inf, label = "Expansion proclaimed\nAug 26, 2016", hjust = 0, vjust = 1.3,
                      size = 3, colour = gg_col$ink2, lineheight = 1) +
    ggplot2::scale_fill_manual(values = gg_gear_col, name = NULL) +
    ggplot2::scale_y_continuous(labels = scales::label_comma(), expand = ggplot2::expansion(c(0, 0.1))) +
    ggplot2::labs(title = "Papahānaumokuākea: US fishing hours per month inside the 2016 expansion", x = NULL, y = "Fishing hours") +
    gg_theme(11) + gg_bars_theme() + gg_month_axis() +
    ggplot2::theme(legend.position = "inside", legend.position.inside = c(0.99, 0.97), legend.justification = c(1, 1),
                   legend.background = ggplot2::element_blank(), legend.direction = "horizontal")
  gg_save(patchwork::wrap_plots(mon, bars, ncol = 1, heights = c(0.8, 1)), path, 7.4, 7.6, dpi = 230)
}

# Fleet context: US vessels per year by gear, and where the purse seiners fished
# Fleet context, 2 x 2: map of where each fleet fishes | US vessels per year
#                       where purse seiners fished       | where longliners fished
build_gear_bins <- function(pulls) {
  dplyr::bind_rows(lapply(pulls[grepl("/Y20(1[6-9]|2[0-6])/", pulls)], function(f) {
    d <- readRDS(f); if (!nrow(d)) return(NULL)
    d |> dplyr::mutate(gear = gear_group(geartype), lon = floor(round(lon * 10, 6)) / 10, lat = floor(round(lat * 10, 6)) / 10) |>
      dplyr::group_by(gear, lon, lat) |> dplyr::summarise(h = sum(apparent_fishing_hours), .groups = "drop")
  })) |> dplyr::group_by(gear, lon, lat) |> dplyr::summarise(h = sum(h), .groups = "drop")
}
fig_gg_fleet <- function(d, gear_bins, areas_all, wcpfc, high_seas, land, path) {
  crs <- gg_crs(0, -150); dg <- 6378137 * pi / 180
  L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  ext <- gg_ext(c(118, -128), c(-50, 50), crs)
  nd <- as.numeric(as.Date("2026-10-01") - as.Date("2016-01-01")); cs <- gg_cell_size(0.1, crs)
  cells <- function(g, br, labs) {
    x <- gg_clip_cells(dplyr::filter(gear_bins, gear == g), wcpfc)
    x <- gg_cells(x, 0.1, crs, nd); x$k <- gg_cut(x$v, br, labs); x
  }
  oranges <- c("#fde3cf", "#fbc9a2", "#f7a56f", "#eb6834", "#c94f1d", "#9a3a12", "#622407")
  ps_labs <- c("<0.0025", "0.0025-0.005", "0.005-0.01", "0.01-0.025", "0.025-0.05", "0.05-0.1", "0.1+")
  ps <- cells("purse_seine", c(0, 0.0025, 0.005, 0.01, 0.025, 0.05, 0.1, Inf), ps_labs)
  ll <- cells("longline", gg_int_br, gg_int_labs)
  a <- 0.8
  map <- ggplot2::ggplot() + gg_ocean(L) +
    ggplot2::geom_tile(data = ps, ggplot2::aes(x, y, fill = k), width = cs[1], height = cs[2], alpha = a) +
    ggplot2::scale_fill_manual(values = stats::setNames(oranges, ps_labs), guide = "none") +
    ggnewscale::new_scale_fill() +
    ggplot2::geom_tile(data = ll, ggplot2::aes(x, y, fill = k), width = cs[1], height = cs[2], alpha = a) +
    ggplot2::scale_fill_manual(values = stats::setNames(gg_blues, gg_int_labs), guide = "none") +
    ggnewscale::new_scale_fill() +
    ggplot2::geom_point(data = data.frame(x = ext$x[1], y = ext$y[1], fleet = factor(gg_gear, levels = gg_gear)),
                        ggplot2::aes(x, y, fill = fleet), shape = 22, size = 0, alpha = 0, stroke = 0) +
    ggplot2::scale_fill_manual(values = c(`Drifting longline` = "#2a6fc4", `Tuna purse seine` = "#c94f1d"),
      name = "Darker = more fishing (each fleet on its own scale)",
      guide = ggplot2::guide_legend(nrow = 1, title.position = "top", order = 1, override.aes = list(size = 6, alpha = a, stroke = 0))) +
    gg_lines(L, ext, 0.8, wcpfc = FALSE, mon_names = FALSE) +
    ggplot2::guides(colour = ggplot2::guide_legend(nrow = 1, order = 9, override.aes = list(linewidth = 0.8))) +
    ggplot2::scale_x_continuous(breaks = c(120, 140, 160, 180, -160, -140)) +
    ggplot2::coord_sf(crs = crs, xlim = ext$x, ylim = ext$y, expand = FALSE) +
    ggplot2::labs(title = "Where the two US fleets fish, Jan 2016 - Sep 2026",
                  subtitle = "Hours per day per 1,000 km² (0.1° cells), inside the WCPFC Convention Area", x = NULL, y = NULL) +
    gg_theme(11) + ggplot2::theme(legend.position = "bottom", legend.box = "horizontal", legend.box.just = "top")
  f <- dplyr::filter(d$fleet_year, gear %in% names(gg_gear), year >= 2016) |> dplyr::mutate(gear = factor(gg_gear[gear], levels = gg_gear))
  yrs <- sort(unique(f$year))
  lab <- dplyr::filter(f, gear == gg_gear[["purse_seine"]], year %in% c(2017, 2018, 2025, 2026))
  p1 <- ggplot2::ggplot(f, ggplot2::aes(factor(year), vessels, fill = gear)) + gg_year_axis() +
    ggplot2::geom_col(position = ggplot2::position_dodge(0.8), width = 0.75) +
    ggplot2::geom_text(data = lab, ggplot2::aes(x = as.numeric(factor(year, levels = yrs)) + 0.2, label = vessels),
                       vjust = -0.4, size = 3.2, colour = gg_col$ps, fontface = "bold") +
    ggplot2::scale_fill_manual(values = gg_gear_col, name = NULL) +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(c(0, 0.08))) +
    ggplot2::labs(title = "US vessels fishing in the WCPFC Convention Area, per year", subtitle = "Distinct vessels with any apparent fishing",
                  x = NULL, y = "Vessels") +
    gg_theme(11) + gg_bars_theme() + ggplot2::theme(legend.position = "inside", legend.position.inside = c(0.99, 0.98),
                                                    legend.justification = c(1, 1), legend.background = ggplot2::element_blank())
  where <- function(g, ttl) {
    w <- dplyr::filter(d$where_year, gear == g, year >= 2016) |> dplyr::group_by(year, k) |> dplyr::summarise(hours = sum(hours), .groups = "drop") |>
      dplyr::mutate(k = factor(c(`US EEZs` = "US EEZs (incl. monuments)", `Other EEZs` = "Other EEZs", `High seas` = "High seas")[k],
                               levels = c("US EEZs (incl. monuments)", "Other EEZs", "High seas")))
    ggplot2::ggplot(w, ggplot2::aes(factor(year), hours, colour = k, group = k)) + gg_year_axis() +
      ggplot2::geom_line(linewidth = 0.9) + ggplot2::geom_point(size = 1.8) +
      ggplot2::scale_colour_manual(values = c(`US EEZs (incl. monuments)` = gg_col$eez, `Other EEZs` = gg_col$other, `High seas` = gg_col$hs), name = NULL) +
      ggplot2::scale_y_continuous(labels = scales::label_comma(), limits = c(0, NA), expand = ggplot2::expansion(c(0, 0.08))) +
      ggplot2::labs(title = ttl, x = NULL, y = "Fishing hours") +
      gg_theme(11) + ggplot2::theme(panel.grid.minor = ggplot2::element_blank())
  }
  p2 <- where("purse_seine", "Where US tuna purse seiners fished: hours per year")
  p3 <- where("longline", "Where US drifting longliners fished: hours per year")
  bottom <- patchwork::wrap_plots(p2, p3, nrow = 1, guides = "collect") & ggplot2::theme(legend.position = "bottom")
  p <- (patchwork::wrap_plots(map, p1, nrow = 1, widths = c(1.45, 1)) / bottom) + patchwork::plot_layout(heights = c(1.45, 1))
  gg_save(p, path, 15, 10.4, dpi = 170)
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
