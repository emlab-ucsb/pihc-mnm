-- PDF (format latex, see _quarto.yml) and Word (format docx, see _quarto-word.yml) only.
-- Does nothing in the HTML pages.
local latex = quarto.doc.is_format("latex")
if not latex and not quarto.doc.is_format("docx") then return {} end

-- Links to appendix sections (labels sec-app-*) read "Appendix A.x" instead of "Section A.x".
-- The HTML pages get the same fix in appendix-xref.R (post-render). This filter runs before Quarto's
-- cross-references: in LaTeX it writes the reference itself, in Word it keeps only the number
-- ([-@sec-app-x]) after the word Appendix.
-- Vessel and trip lists (tbl-app-*-list) are left out of the PDF and Word, which only link their CSV;
-- the sentence that introduces each one ("@tbl-app-closed-list shows the trips ...") names the CSV instead.
function Cite(el)
  if #el.citations ~= 1 then return nil end
  local id = el.citations[1].id
  if id:match("^sec%-app%-") then
    if latex then return pandoc.RawInline("latex", "Appendix~\\ref{" .. id .. "}") end
    el.citations[1].mode = "SuppressAuthor"
    return { pandoc.Str("Appendix"), pandoc.Space(), el }
  end
  if id:match("^tbl%-app%-.*%-list$") then return pandoc.Str("The supplementary file") end
end

-- Word: images at most 8 in high. Pandoc fits them to the 6.5 in text width only, so a tall figure
-- (Figure A.1, 2250 x 5399 px) would run past the page. (The PDF caps them in \pandocbounded.)
function Image(img)
  if latex then return nil end
  local f = io.open(img.src, "rb")
  if not f then return nil end
  local s = pandoc.image.size(f:read("a"))
  f:close()
  local dpi = (s.dpi_horz and s.dpi_horz > 0) and s.dpi_horz or 96
  if math.min(s.width / dpi, 6.5) * s.height / s.width > 8 then
    img.attributes.width = nil
    img.attributes.height = "8in"
    return img
  end
end

-- The CSV links, relative in the HTML pages, point to the published site.
function Link(el)
  if el.target:match("^supplementary/") then
    el.target = "https://emlab-ucsb.github.io/pihc-mnm/" .. el.target
    return el
  end
end

-- Column widths from the content: each column is at least as wide as its longest word (header included)
-- plus 2 characters, for capitals and digits, which are wider than average,
-- and as wide as its longest cell up to `cap` characters, where longer cells wrap.
local function fit_columns(tb, cap)
  local word, cell = {}, {}
  local function measure(row, is_head)
    for i, c in ipairs(row.cells) do
      local s = pandoc.utils.stringify(c.contents)
      for w in s:gmatch("%S+") do word[i] = math.max(word[i] or 0, utf8.len(w) or #w) end
      if not is_head then cell[i] = math.max(cell[i] or 0, utf8.len(s) or #s) end
    end
  end
  for _, row in ipairs(tb.head.rows) do measure(row, true) end
  for _, body in ipairs(tb.bodies) do for _, row in ipairs(body.body) do measure(row, false) end end
  local w, total = {}, 0
  for i = 1, #tb.colspecs do
    w[i] = math.max((word[i] or 1) + 2, math.min(cell[i] or 1, cap))
    total = total + w[i]
  end
  for i, cs in ipairs(tb.colspecs) do cs[2] = w[i] / total end
  return tb
end

-- The vessel and trip lists themselves (see Cite). The other wide tables (classes: nowrap-table,
-- which scroll sideways in HTML) get columns sized to their content, in smaller type in the PDF.
function Div(el)
  if el.identifier:match("^tbl%-app%-.*%-list$") then return {} end
  if el.classes:includes("nowrap-table") then
    el = el:walk({ Table = function(tb) return fit_columns(tb, 14) end })
    if not latex then return el end
    return { pandoc.RawBlock("latex", "\\begingroup\\footnotesize\\setlength{\\tabcolsep}{3pt}"), el,
             pandoc.RawBlock("latex", "\\endgroup") }
  end
end
