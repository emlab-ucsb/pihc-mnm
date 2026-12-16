# Post-render (see _quarto.yml): in the rendered pages, links to appendix sections (labels sec-app-*)
# read "Appendix A.x" instead of Quarto's "Section A.x". Quarto writes that text while it builds the HTML,
# after any Lua filter has run, so it is fixed here in the output files.
files <- strsplit(Sys.getenv("QUARTO_PROJECT_OUTPUT_FILES"), "\n", fixed = TRUE)[[1]]
for (f in files[grepl("[.]html$", files)]) {
  x <- readLines(f, warn = FALSE, encoding = "UTF-8")
  y <- gsub('(href="[^"]*#sec-app-[^"]*" class="quarto-xref"><span>)Section', "\\1Appendix", x, perl = TRUE)
  if (!identical(x, y)) writeLines(y, f, useBytes = TRUE)
}
