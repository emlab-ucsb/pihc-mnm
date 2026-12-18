#!/bin/sh
# Overleaf copy of the report: renders the PDF keeping its LaTeX source, then puts it in ../overleaf/
# as main.tex, with the figures it uses (images/), and zips that folder into ../overleaf.zip for
# Overleaf's New Project > Upload Project. In Overleaf, set Menu > Compiler to XeLaTeX.
# ../overleaf/ is tracked in git, for Overleaf's GitHub sync (main document: overleaf/main.tex).
# Rerunning replaces ../overleaf/, which would wipe the edits made in Overleaf and synced to the repo,
# so the script stops if it exists; ./export-overleaf.sh --force replaces it anyway.
set -e
cd "$(dirname "$0")"
out=../overleaf
if [ -e "$out/main.tex" ] && [ "$1" != "--force" ]; then
  echo "$out/main.tex exists and may hold edits made in Overleaf. Run with --force to replace it." >&2
  exit 1
fi
quarto render --to pdf -M keep-tex:true
rm -rf "$out" ../overleaf.zip
mkdir -p "$out"
mv US-Fishing-In-and-Around-the-Pacific-Marine-National-Monuments.tex "$out/main.tex"
# figures found both when compiling inside overleaf/ and from the root of the synced repo
perl -pi -e 's/^\\begin\{document\}/\\graphicspath{{.\/}{overleaf\/}}\n\\begin{document}/' "$out/main.tex"
grep -oE '\\includegraphics(\[[^]]*\])?\{[^}]*\}' "$out/main.tex" | sed -E 's/.*\{(.*)\}$/\1/' | sort -u |
  while read -r f; do
    mkdir -p "$out/$(dirname "$f")"
    cp "$f" "$out/$f"
  done
(cd "$out" && zip -qr ../overleaf.zip .)
echo "Overleaf files in $(cd "$out" && pwd) and overleaf.zip"
