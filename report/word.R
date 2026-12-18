# Post-render (see _quarto.yml): the Word version of the book (quarto render --profile word --to docx,
# see _quarto-word.yml), which Quarto writes into ../docs/, moves to ../pihc_mnm.docx, out of the
# published site. Does nothing when no Word file was rendered.
#
# On the way it fixes what the styles in reference.docx cannot:
# - Quarto puts every figure, and every table with its caption, inside a one-cell table. Google Docs
#   draws the table style's rules around those cells and shows them as tables; they are unwrapped
#   into plain paragraphs (figures) or the bare table (tables).
# - Quarto fixes the column grid of tables at 5.5 in (7920 twips), while reference.docx gives a
#   6.5 in text width (9360 twips). Google Docs follows the grid and squeezed the tables, so the
#   grid is scaled up to the text width.
# - Table cells use the Compact paragraph style, which lists use too; cells get TableText instead
#   (smaller type) and figure images CaptionedFigure. List items keep Compact (they carry a numPr).
# - Each appendix starts on a new page.

# Content of every top-level table that is a single-cell wrapper, in place of the table.
unwrap_single_cell_tables <- function(doc) {
  tags <- gregexpr("<w:tbl>|</w:tbl>|<w:tc>", doc)[[1]]
  len <- attr(tags, "match.length")
  depth <- 0
  spans <- list()
  for (k in seq_along(tags)) {
    tag <- substr(doc, tags[k], tags[k] + len[k] - 1)
    if (tag == "<w:tbl>") {
      if (depth == 0) {
        start <- tags[k]
        cells <- 0
      }
      depth <- depth + 1
    } else if (tag == "</w:tbl>") {
      depth <- depth - 1
      if (depth == 0 && cells == 1) spans[[length(spans) + 1]] <- c(start, tags[k] + len[k] - 1)
    } else if (depth == 1) {
      cells <- cells + 1
    }
  }
  for (s in rev(spans)) {
    tbl <- substr(doc, s[1], s[2])
    inner <- sub("(?s)^<w:tbl>.*?<w:tc>(<w:tcPr */>|<w:tcPr>.*?</w:tcPr>)?", "", tbl, perl = TRUE)
    inner <- sub("</w:tc></w:tr></w:tbl>$", "", inner)
    doc <- paste0(substr(doc, 1, s[1] - 1), inner, substr(doc, s[2] + 1, nchar(doc)))
  }
  doc
}

files <- strsplit(Sys.getenv("QUARTO_PROJECT_OUTPUT_FILES"), "\n", fixed = TRUE)[[1]]
for (f in files[grepl("[.]docx$", files)]) {
  dir <- tempfile("docx")
  utils::unzip(f, exdir = dir)
  doc_xml <- file.path(dir, "word", "document.xml")
  doc <- readChar(doc_xml, file.size(doc_xml), useBytes = TRUE)
  Encoding(doc) <- "UTF-8"
  n_tbl <- lengths(regmatches(doc, gregexpr("<w:tbl>", doc)))
  doc <- unwrap_single_cell_tables(doc)
  stopifnot(lengths(regmatches(doc, gregexpr("<w:tbl>", doc))) < n_tbl)
  m <- gregexpr('(?<=<w:gridCol w:w=")[0-9]+', doc, perl = TRUE)
  regmatches(doc, m) <- lapply(regmatches(doc, m), \(w) as.character(round(as.numeric(w) * 9360 / 7920)))
  # figure images, then captions (Quarto writes two pPr, the first only centring)
  doc <- gsub('<w:pStyle w:val="Compact" />(?=<w:jc w:val="center" /></w:pPr><w:r><w:drawing>)',
              '<w:pStyle w:val="CaptionedFigure" />', doc, perl = TRUE)
  doc <- gsub('<w:pPr><w:jc w:val="center" /></w:pPr><w:pPr>', "<w:pPr>", doc, fixed = TRUE)
  doc <- gsub('<w:pStyle w:val="Compact" />(?!<w:numPr>)', '<w:pStyle w:val="TableText" />', doc, perl = TRUE)
  doc <- gsub('(<w:pStyle w:val="Heading1" />)(</w:pPr><w:r><w:t xml:space="preserve">Appendix )',
              "\\1<w:pageBreakBefore />\\2", doc)
  writeChar(doc, doc_xml, eos = NULL, useBytes = TRUE)
  out <- normalizePath(file.path("..", "pihc_mnm.docx"), mustWork = FALSE)
  unlink(out)
  # zip from inside the folder so the paths in the archive are word/..., not the temp path
  withr::with_dir(dir, utils::zip(out, list.files(all.files = TRUE, recursive = TRUE, no.. = TRUE), flags = "-q -X"))
  unlink(c(f, dir), recursive = TRUE)
}
