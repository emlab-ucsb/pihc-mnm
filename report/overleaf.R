# Post-render (see _quarto.yml): the LaTeX version of the book, which Quarto writes into
# ../docs/book-latex/, moves to ../overleaf/ as main.tex with the figures it uses (images/).
# Overleaf, synced with this repository on GitHub, compiles overleaf/main.tex into the PDF (compiler XeLaTeX).
# ../overleaf/ is replaced on each render: edit the report in the .qmd files, not in Overleaf.
src <- file.path(Sys.getenv("QUARTO_PROJECT_OUTPUT_DIR"), "book-latex")
if (dir.exists(src)) {
  out <- file.path("..", "overleaf")
  unlink(out, recursive = TRUE)
  dir.create(out)
  tex <- readLines(list.files(src, "[.]tex$", full.names = TRUE), warn = FALSE, encoding = "UTF-8")
  # figures found both when Overleaf compiles inside overleaf/ and from the root of the repository
  tex <- sub("^\\\\begin\\{document\\}", "\\\\graphicspath{{./}{overleaf/}}\n\\\\begin{document}", tex)
  writeLines(tex, file.path(out, "main.tex"), useBytes = TRUE)
  file.copy(file.path(src, "images"), out, recursive = TRUE)
  unlink(src, recursive = TRUE)
}
