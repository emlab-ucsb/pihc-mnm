# Checks for a rebuild: compare downloads (compare_csv()) and whole targets stores (compare_stores()) with a previous
# version. Not sourced by the pipelines; source() it in a session. History: notes/2026-12-15-sql-pipeline-plan.md.

# Compare two downloads (e.g. a rebuilt one with the previous one), as values (row order and number formatting do not matter). Both files are
# read as text. `keys` (default: every column that is not numeric with decimals) must match exactly and pair the rows;
# the other numeric columns are compared within `tol`: |x - y| <= tol * max(1, |x|, |y|) (absolute below 1, relative
# above, so floating-point residues around zero, e.g. REGION-OTHER = total - US - high seas, do not count). Returns one
# row: rows in each file, rows only in one of them, paired rows whose numbers differ, and the largest such difference.
compare_csv <- function(new_path, old_path, keys = NULL, tol = 1e-9, ignore = NULL) {
  rd <- function(p) readr::read_csv(p, col_types = readr::cols(.default = "c"), na = "", progress = FALSE)
  a <- rd(new_path)
  b <- rd(old_path)
  a <- a[setdiff(names(a), ignore)]  # columns left out of the comparison (e.g. dropped on purpose)
  b <- b[setdiff(names(b), ignore)]
  out <- function(...) data.frame(file = basename(new_path), ...)
  if (!identical(sort(names(a)), sort(names(b)))) {
    return(out(same_columns = FALSE, rows_new = nrow(a), rows_old = nrow(b), only_new = NA, only_old = NA,
               differing = NA, max_diff = NA))
  }
  b <- b[names(a)]
  is_num <- function(v) { v <- v[!is.na(v) & v != "NA"]; length(v) > 0 && !anyNA(suppressWarnings(as.numeric(v))) }
  num <- names(a)[vapply(names(a), function(n) is_num(c(a[[n]], b[[n]])), logical(1))]
  if (is.null(keys)) keys <- setdiff(names(a), num[vapply(num, function(n) any(grepl("[.eE]", c(a[[n]], b[[n]]))), logical(1))])
  vals <- setdiff(names(a), keys)
  for (k in keys) { a[[k]][is.na(a[[k]])] <- "<NA>"; b[[k]][is.na(b[[k]])] <- "<NA>" }
  j <- dplyr::full_join(dplyr::mutate(a, .in_new = TRUE), dplyr::mutate(b, .in_old = TRUE), by = keys,
                        suffix = c(".new", ".old"), relationship = "many-to-many")
  both <- j[!is.na(j$.in_new) & !is.na(j$.in_old), ]
  diff <- vapply(vals, function(n) {
    x <- both[[paste0(n, ".new")]]; y <- both[[paste0(n, ".old")]]
    if (n %in% num) {
      x <- suppressWarnings(as.numeric(x)); y <- suppressWarnings(as.numeric(y))
      d <- abs(x - y) / pmax(1, abs(x), abs(y))
      d[is.na(x) & is.na(y)] <- 0
      d[xor(is.na(x), is.na(y))] <- Inf
    } else d <- ifelse(is.na(x) & is.na(y), 0, ifelse(!is.na(x) & !is.na(y) & x == y, 0, Inf))
    d
  }, numeric(nrow(both)))
  diff <- matrix(diff, nrow = nrow(both))
  out(same_columns = TRUE, rows_new = nrow(a), rows_old = nrow(b),
      only_new = sum(is.na(j$.in_old)), only_old = sum(is.na(j$.in_new)),
      differing = if (nrow(both) && ncol(diff)) sum(apply(diff, 1, max) > tol) else 0,
      max_diff = if (length(diff)) max(diff) else 0)
}

# ---- Two targets stores of the same pipeline (e.g. before / after a change): every target compared --------------------------------------------
# For each target built in both stores: R objects with identical() (or all.equal() within `tol` for numbers); file
# targets (figures, tables) by the MD5 checksum of each file. Returns one row per target with its status.
compare_stores <- function(store_a, store_b, tol = 1e-9, skip = c("report")) {
  ma <- targets::tar_meta(store = store_a, fields = c("name", "type", "format", "error"))
  mb <- targets::tar_meta(store = store_b, fields = c("name", "type", "format", "error"))
  ok <- function(m) m$name[m$type %in% c("stem", "branch") & is.na(m$error)]
  names <- setdiff(intersect(ok(ma), ok(mb)), skip)
  fmt <- stats::setNames(ma$format, ma$name)
  res <- lapply(names, function(n) {
    a <- targets::tar_read_raw(n, store = store_a)
    b <- targets::tar_read_raw(n, store = store_b)
    if (identical(fmt[[n]], "file")) {
      if (length(a) != length(b)) return(data.frame(name = n, kind = "file", status = "differ", detail = "number of files"))
      ma5 <- unname(tools::md5sum(a)); mb5 <- unname(tools::md5sum(b))
      same <- !is.na(ma5) & !is.na(mb5) & ma5 == mb5 # NA: file missing
      data.frame(name = n, kind = "file", status = if (all(same)) "identical" else "differ",
                 detail = if (all(same)) "" else paste(basename(a[!same]), collapse = ", "))
    } else if (identical(a, b)) {
      data.frame(name = n, kind = "object", status = "identical", detail = "")
    } else {
      eq <- tryCatch(all.equal(a, b, tolerance = tol, check.attributes = FALSE), error = function(e) conditionMessage(e))
      data.frame(name = n, kind = "object", status = if (isTRUE(eq)) "equal_within_tol" else "differ",
                 detail = if (isTRUE(eq)) "" else substr(paste(eq, collapse = "; "), 1, 200))
    }
  })
  out <- do.call(rbind, res)
  attr(out, "only_a") <- setdiff(ok(ma), c(names, skip))
  attr(out, "only_b") <- setdiff(ok(mb), c(names, skip))
  out
}

# Order-insensitive comparison of two target values: data frames (and the data frames inside lists) are sorted by all
# their columns first (row order is not part of the result when the source query has no unique ORDER BY), then
# compared with all.equal() within `tol`. Returns TRUE or the all.equal() message.
same_unordered <- function(a, b, tol = 1e-9) {
  norm <- function(x) {
    if (inherits(x, "sf")) x <- sf::st_drop_geometry(x)
    if (is.data.frame(x)) {
      x <- as.data.frame(x)
      keys <- lapply(x, function(v) if (is.list(v)) rep(NA, length(v)) else if (is.numeric(v)) signif(v, 9) else as.character(v))
      x <- x[do.call(order, c(keys, list(na.last = TRUE))), , drop = FALSE]
      rownames(x) <- NULL
      x
    } else if (is.list(x)) lapply(x, norm) else x
  }
  eq <- all.equal(norm(a), norm(b), tolerance = tol, check.attributes = FALSE)
  if (isTRUE(eq)) TRUE else paste(eq, collapse = "; ")
}
