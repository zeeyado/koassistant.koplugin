--[[--
Displays some text in a scrollable view.

@usage
    local chatgptviewer = ChatGPTViewer:new{
        title = _("I can scroll!"),
        text = _("I'll need to be longer than this example to scroll."),
    }
    UIManager:show(chatgptviewer)
]]
local BD = require("ui/bidi")
local Bidi = require("koassistant.ui.bidi")
local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local CheckButton = require("ui/widget/checkbutton")
local Device = require("device")
local logger = require("koassistant.core.logger")
local Geom = require("ui/geometry")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local GestureRange = require("ui/gesturerange")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local MovableContainer = require("ui/widget/container/movablecontainer")
local Notification = require("koassistant.ui.notice")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local ScrollHtmlWidget = require("ui/widget/scrollhtmlwidget")
local Size = require("ui/size")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local T = require("ffi/util").template
local util = require("util")
local _ = require("koassistant.core.gettext")
local Screen = Device.screen
local MD = require("apps/filemanager/lib/md")
local MathRender = require("koassistant.ui.math")
local SpinWidget = require("ui/widget/spinwidget")
local UIConstants = require("koassistant.ui.constants")
local Languages = require("koassistant.core.languages")
local Constants = require("koassistant.core.constants")
local ScriptFonts = require("koassistant.ui.script_fonts")
local Place = require("koassistant.ui.viewer_place")

-- What a long press on a button says about it
local function holdNotice(text)
  require("koassistant.ui.window_buttons").holdNotice(text)
end

-- Task lists ("- [ ] to do", "- [x] done", GitHub's extension): the Markdown
-- library knows no task items and MuPDF draws no form controls, so the box is
-- written as a character at the item's start. Lines inside a code fence are
-- left as typed. One copy for both views (the plain-text view strips through
-- it too).
local TASK_OPEN, TASK_DONE = "☐", "☑"
local function taskListBoxes(text)
    if not text or not text:find("%[[ xX]%]") then return text end
    local out, in_fence = {}, false
    for typed in (text .. "\n"):gmatch("([^\n]*)\n") do
        local line = typed
        if line:match("^%s*```") then in_fence = not in_fence end
        if not in_fence then
            line = line:gsub("^(%s*[-*+]%s+)%[([ xX])%](%s)", function(lead, mark, gap)
                return lead .. (mark == " " and TASK_OPEN or TASK_DONE) .. gap
            end, 1)
            line = line:gsub("^(%s*%d+[.)]%s+)%[([ xX])%](%s)", function(lead, mark, gap)
                return lead .. (mark == " " and TASK_OPEN or TASK_DONE) .. gap
            end, 1)
        end
        out[#out + 1] = line
    end
    return table.concat(out, "\n")
end

-- A task item draws its box in the bullet's place: an item of a bulleted
-- list of the Markdown view's HTML that begins with a box gets no marker
-- (inline, which MuPDF applies). A numbered item keeps its number.
local function taskListItems(html)
    if not html:find(TASK_OPEN, 1, true) and not html:find(TASK_DONE, 1, true) then return html end
    return (html:gsub("<ul>.-</ul>", function(list)
        for _i, box in ipairs({ TASK_OPEN, TASK_DONE }) do
            list = list:gsub("<li>(%s*)" .. box, '<li style="list-style-type: none">%1' .. box)
            list = list:gsub("<li>(%s*<p>%s*)" .. box, '<li style="list-style-type: none">%1' .. box)
        end
        return list
    end))
end

-- Strip markdown syntax for text mode (preserves readability without formatting)
-- Used when render_markdown is false - converts markdown to plain text with visual hints
-- Uses universal symbols that work for ALL scripts (Arabic, CJK, etc.)
-- Uses PTF (Poor Text Formatting) for bold text - TextBoxWidget renders these as actual bold
local function stripMarkdown(text, is_rtl)
    if not text then return "" end

    -- PTF (Poor Text Formatting) markers - TextBoxWidget interprets these as bold
    -- See frontend/ui/widget/textboxwidget.lua in KOReader
    local PTF_HEADER = "\u{FFF1}"      -- Put at start to signal PTF is in use
    local PTF_BOLD_START = "\u{FFF2}"  -- Start a bold sequence
    local PTF_BOLD_END = "\u{FFF3}"    -- End a bold sequence

    -- Directional marker for BiDi text (RTL headwords followed by LTR IPA/definitions)
    -- In RTL mode, skip LRM to let para_direction_rtl control paragraph direction
    local LRM = is_rtl and "" or "\u{200E}"  -- Left-to-Right Mark - resets direction after RTL text

    -- task boxes while the code fences still stand (lines inside one are left)
    local result = taskListBoxes(text)

    -- Code blocks FIRST (before other transformations can affect content inside)
    -- ```lang\ncode\n``` → indented with 4 spaces
    result = result:gsub("```[^\n]*\n(.-)```", function(code)
        -- Indent each line
        local indented = code:gsub("([^\n]+)", "    %1")
        return "\n" .. indented
    end)

    -- Inline code: `code` → 'code'
    result = result:gsub("`([^`]+)`", "'%1'")

    -- Tables: Remove separator rows (|---|---|), keep header and data rows
    -- Separator rows contain only |, -, :, and whitespace
    result = result:gsub("\n%s*|[%s%-:]+|[%s%-:|]*\n", "\n")

    -- Headers: Hierarchical symbols (shifted from Wikipedia-style, removing heavy full block)
    -- Header text is bolded using PTF markers for emphasis
    local header_symbols = {
        "▉",   -- H1: Seven Eighths Block (U+2589)
        "◤",   -- H2: Black Upper Left Triangle (U+25E4)
        "◆",   -- H3: Black Diamond (U+25C6)
        "✿",   -- H4: Black Florette (U+273F)
        "❖",   -- H5: Black Diamond Minus White X (U+2756)
        "·",   -- H6: Middle Dot (U+00B7)
    }
    local lines = {}
    for line in result:gmatch("([^\n]*)\n?") do
        local hashes, content = line:match("^(#+)%s*(.-)%s*$")
        if hashes and content and #content > 0 then
            local level = math.min(#hashes, 6)
            local symbol = header_symbols[level]
            -- Bold the header text for emphasis
            local bold_content = PTF_BOLD_START .. content .. PTF_BOLD_END
            -- H3+ get slight indent for hierarchy
            if level >= 3 then
                table.insert(lines, " " .. symbol .. " " .. bold_content)
            else
                table.insert(lines, symbol .. " " .. bold_content)
            end
        else
            table.insert(lines, line)
        end
    end
    result = table.concat(lines, "\n")

    -- Emphasis: Convert to PTF bold markers (TextBoxWidget renders these as actual bold!)
    -- Order matters: bold-italic first, then bold, then italic
    -- Italic becomes plain text (no italic support in PTF)

    -- Bold-italic: ***text*** or ___text___ → bold text (no italic in PTF)
    -- LRM after bold helps with RTL headwords followed by LTR content (IPA, definitions)
    result = result:gsub("%*%*%*(.-)%*%*%*", PTF_BOLD_START .. "%1" .. PTF_BOLD_END .. LRM)
    result = result:gsub("___(.-)___", PTF_BOLD_START .. "%1" .. PTF_BOLD_END .. LRM)

    -- Bold: **text** or __text__ → bold text
    result = result:gsub("%*%*(.-)%*%*", PTF_BOLD_START .. "%1" .. PTF_BOLD_END .. LRM)
    result = result:gsub("__(.-)__", PTF_BOLD_START .. "%1" .. PTF_BOLD_END .. LRM)

    -- Italic handling:
    -- *italic* with asterisks → kept as-is (visual hint for prose italics)
    -- _italic_ with underscores → bold (used for part of speech in dictionary entries)
    -- Must use word boundary patterns to avoid matching mid-word underscores (like variable_name)
    result = result:gsub("(%s)_([^_\n]+)_([%s%p])", "%1" .. PTF_BOLD_START .. "%2" .. PTF_BOLD_END .. "%3")
    result = result:gsub("(%s)_([^_\n]+)_$", "%1" .. PTF_BOLD_START .. "%2" .. PTF_BOLD_END)
    result = result:gsub("^_([^_\n]+)_([%s%p])", PTF_BOLD_START .. "%1" .. PTF_BOLD_END .. "%2")
    result = result:gsub("^_([^_\n]+)_$", PTF_BOLD_START .. "%1" .. PTF_BOLD_END)

    -- Blockquotes: > text → │ text (box drawing character)
    result = result:gsub("\n>%s*", "\n│ ")
    result = result:gsub("^>%s*", "│ ")

    -- Unordered lists: - item or * item → • item
    result = result:gsub("\n[%-]%s+", "\n• ")
    result = result:gsub("^[%-]%s+", "• ")
    -- For * lists, only at start of line (not mid-line asterisks)
    result = result:gsub("\n%*%s+", "\n• ")
    -- a task item shows its box in the bullet's place
    result = result:gsub("• " .. TASK_OPEN, TASK_OPEN):gsub("• " .. TASK_DONE, TASK_DONE)

    -- Horizontal rules: --- or *** or ___ → line (15 chars, subtle separator)
    local hr_line = "───────────────"
    result = result:gsub("\n%-%-%-+%s*\n", "\n" .. hr_line .. "\n")
    result = result:gsub("\n%*%*%*+%s*\n", "\n" .. hr_line .. "\n")
    result = result:gsub("\n___+%s*\n", "\n" .. hr_line .. "\n")

    -- Images: ![alt](url) → [Image: alt]
    result = result:gsub("!%[([^%]]*)%]%([^)]+%)", "[Image: %1]")

    -- Links: [text](url) → text
    result = result:gsub("%[([^%]]+)%]%([^)]+%)", "%1")

    -- Clean up multiple blank lines
    result = result:gsub("\n\n\n+", "\n\n")

    -- A line that mixes right-to-left and Latin letters takes the direction
    -- the Markdown view gives its block (Bidi.blockDirection: the line's own
    -- words, and the language of the message it stands in), said with a mark
    -- at its start, since the text widget reads a paragraph's direction from
    -- its first letter alone. An English definition that opens with an Arabic
    -- headword stays left-to-right (the left-to-right mark); an Arabic
    -- sentence with an English name in it stays right-to-left (the
    -- right-to-left mark: until 2026-11-17 EVERY mixed line was made
    -- left-to-right, and such a sentence came out in the wrong order in the
    -- Plain Text view and the minimal popup). Lines of one script and headers
    -- keep the widget's own reading.
    -- Skip in RTL mode: para_direction_rtl already sets the base direction
    if not is_rtl then
        local RLM = "\u{200F}"
        local latin_pattern = "[a-zA-Z]"  -- Latin letters indicate mixed content
        local header_pattern = "^%s*[▉◤◆✿❖·]"  -- Header symbols from header processing above
        local rows = {}
        for line in result:gmatch("([^\n]*)\n?") do rows[#rows + 1] = line end
        -- A message runs from one "▶" / "◉" marker to the next
        local main, piece_end = nil, 0
        for i, row in ipairs(rows) do
            if i > piece_end then
                piece_end = #rows
                for j = i + 1, #rows do
                    if rows[j]:find("^\226\150\182") or rows[j]:find("^\226\151\137") then
                        piece_end = j - 1
                        break
                    end
                end
                main = Bidi.mainDirection(table.concat(rows, "\n", i, piece_end))
            end
            if Bidi.hasRTL(row) and not row:match(header_pattern) then
                local line = row
                local rtl = Bidi.blockDirection(line, { main = main }) == "rtl"
                -- The left-to-right mark after a bold word (above) is for a
                -- right-to-left headword in a left-to-right line; in a
                -- right-to-left line it turned what follows the word around
                -- ("**word** (Name)," lost its space to the far side)
                if rtl then line = line:gsub(PTF_BOLD_END .. LRM, PTF_BOLD_END) end
                if line:match(latin_pattern) then line = (rtl and RLM or LRM) .. line end
                rows[i] = line
            end
        end
        result = table.concat(rows, "\n")
    end

    -- Trim the trailing newline the line-loops above append (gmatch's final
    -- empty capture): invisible in this viewer's scroll window, but the minimal
    -- popup height-adjusts to its lines, so it showed as a blank bottom line —
    -- and the popup's fit test counted it against capacity.
    result = result:gsub("%s+$", "")

    -- Add PTF header at start to signal TextBoxWidget to interpret PTF markers
    return PTF_HEADER .. result
end

-- Fix BiDi issues in dictionary RTL compact view
-- In RTL paragraphs, LTR content displays left-to-right internally, so the
-- last element of an LTR sequence sits at the right edge (read first in RTL).
-- For Latin headwords followed by IPA, this puts IPA rightmost (wrong).
-- Fix: swap IPA before headword in logical order so headword ends up rightmost.
local function fixIPABidi(text)
    if not text then return text end
    local LRM = "\226\128\142"            -- U+200E Left-to-Right Mark
    local PTF_BOLD_START = "\239\191\178" -- U+FFF2 in UTF-8
    local PTF_BOLD_END = "\239\191\179"   -- U+FFF3 in UTF-8
    -- The slashes of a tag, of a link's address and of an address written out
    -- are no pronunciation's: a mark in one broke the link (B645). These are
    -- out of the text until the marks are in it
    local kept = {}
    local function keep(piece)
        kept[#kept + 1] = piece
        return "\1" .. #kept .. "\2"
    end
    for _idx, pattern in ipairs({ "</?%a[^<>\n]*>", "%]%b()", "%a[%w+.-]*://%S+", "www%.%S+" }) do
        text = text:gsub(pattern, keep)
    end
    -- For Latin headwords: swap IPA before headword in logical order
    -- so headword appears rightmost (read first) in RTL paragraph
    text = text:gsub(
        PTF_BOLD_START .. "(.-)" .. PTF_BOLD_END .. " (/[^/\n]+/)",
        function(bold_content, ipa)
            if bold_content:match("[a-zA-Z]") then
                return ipa .. " " .. PTF_BOLD_START .. bold_content .. PTF_BOLD_END
            end
            return PTF_BOLD_START .. bold_content .. PTF_BOLD_END .. " " .. ipa
        end
    )
    -- Wrap IPA in LRM to anchor slashes correctly (don't touch surrounding spaces)
    text = text:gsub("(/[^/\n]+/)", LRM .. "%1" .. LRM)
    -- (the last one first: a piece can hold one that was taken before it)
    for i = #kept, 1, -1 do
        text = text:gsub("\1" .. i .. "\2", function() return kept[i] end)
    end
    return text
end

-- The minimal popup's direction test (exported below): right-to-left letters
-- of any script (Arabic, Hebrew, Persian, Urdu, Syriac ...) outnumber Latin
-- ones, so English text that merely quotes Arabic stays as it is. Optional
-- sample_size limits the scan to the first N bytes (large cached content).
local hasDominantRTL = Bidi.hasDominantRTL

-- "Latest reply on new page" (default on since 2026-08-12): a CSS page break
-- after the newest reply's label makes the reply start at a physical page top
-- in the paginated HTML view, so the landing jump is EXACT instead of
-- page-granular. MuPDF's plain-HTML layout honours page-break-AFTER only (the
-- -before rule is a no-op there, probed 2026-08-12 and again 2026-10-28), so
-- the break rides an empty spacer div (applyExchangePageBreaks below and
-- div.koa-exchange-break in getViewerCSS). Non-transcript viewers carry no
-- marker, so this is a structural no-op for them.
-- Reading-position carry: extract a render-safe VERBATIM anchor from a raw
-- stream snippet. The snippet is raw response text whose markdown syntax
-- disappears in the rendered view (**bold**, # headings, [links](url), table
-- pipes) and may be stripped in plain-text mode. Split on syntax chars and
-- newlines, take the first clean run's first ~4 words with their original
-- inter-word punctuation — every search that uses the anchor is literal.
-- UTF-8 aware char count / prefix. The anchor gates below are CHARACTER
-- counts: byte counts passed 6-character Arabic runs as "long enough to be
-- unique" (2-3 bytes per char) and rejected every CJK run outright, so Arabic
-- landings split at the wrong paragraph and CJK carries never fired
-- (2026-08-15 device round).
local function ulen(s)
  local _stripped, n = s:gsub("[^\128-\191]", "")
  return n
end
local function uprefix(s, n)
  local count, i, len = 0, 1, #s
  while i <= len do
    local c = s:byte(i)
    local step = (c >= 240 and 4) or (c >= 224 and 3) or (c >= 192 and 2) or 1
    count = count + 1
    if count == n then return s:sub(1, i + step - 1) end
    i = i + step
  end
  return s
end

-- The text the plain-text view counts in. That view shows the transcript with
-- its Markdown stripped (a rule drawn as a line of fifteen characters, the
-- bold marks taken out by the widget itself), so a position found in the
-- transcript is somewhere else in it: every search for a place in the
-- plain-text view reads this, never self.text.
local function shownPlainText(viewer)
  local tw = viewer.scroll_text_w and viewer.scroll_text_w.text_widget
  if tw and type(tw.text) == "string" then return tw.text end
  return viewer.text
end

-- Put a line of the plain-text view at the top of the window, through the
-- widget's own scroll path (free, render, layout): scrollToRatio(r, false)
-- shows line 1 + floor(r * #lines - lines_per_page / 2), solved here for
-- `line` with half a line of margin. The widget never scrolls past a full
-- last screen. No cursor is placed: TextBoxWidget:moveCursorToCharPos draws
-- one and scrolls the view back to a character above it.
local function topAlignLine(scroll_text_w, line)
  local tw = scroll_text_w.text_widget
  scroll_text_w:scrollToRatio(
    (line - 1 + tw.lines_per_page / 2 + 0.5) / #tw.vertical_string_list, false)
end

local function extractCarryAnchor(snippet)
  if type(snippet) ~= "string" then return nil end
  for raw_run in snippet:gmatch("[^\n%*_#>|~%[%]%(%)`]+") do
    local run = raw_run:match("^%s*(.-)%s*$") or ""
    -- List markers render as bullets/numbers the search would never see
    run = run:gsub("^[-+]%s+", ""):gsub("^%d+%.%s+", "")
    if ulen(run) >= 12 and not run:find("://", 1, true) then
      -- Prefer ~6 words (4 was ambiguity-prone in Arabic, where short words
      -- are the norm), fall back to 4. A spaceless script (CJK) matches
      -- neither and takes a bounded character prefix of the run instead —
      -- the old whole-run candidate always overflowed the byte cap there.
      local words = run:match("%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+")
        or run:match("%S+%s+%S+%s+%S+%s+%S+")
      local candidate = (words and ulen(words) >= 12) and words or run
      if ulen(candidate) > 100 then
        candidate = uprefix(candidate, 32)
      end
      return candidate
    end
  end
  return nil
end

-- Reading-position carry, markdown half (rounds 15b/15c — logged device
-- rounds): the paused reader's spot must be the TOP of the landed page, and a
-- paginated HTML view can only top a page at a break. The anchor is the EXACT
-- text the reader had at the top of their streaming view, so for prose the
-- holding <p> is SPLIT at the anchor (close it, spacer div, reopen — MuPDF
-- takes the block sequence; an inline-tag balance walk keeps <strong>/<em>/<a>
-- nesting intact by backing the split to the last balanced point when needed).
-- Non-paragraph blocks (list items, headings, pre, quotes) take the break
-- BEFORE the block — short blocks, so near-exact. Never table cells. Guards:
-- nothing-above-the-spot (a break would strand a blank/marker-only page — the
-- 15b 500-char version of this skip ate the first-message carry entirely) and
-- spot-at-the-reply-start (the reply marker break already tops it).
-- Display-only, like the reply break.
local function applyCarryPageBreak(html_body, carry_anchor, carry_occurrence)
  if not carry_anchor then return html_body end
  -- The anchor came from the NEWEST reply, so scope the search to it: the
  -- reader's occurrence AFTER the newest reply marker. "Last occurrence
  -- overall" mis-split when the phrase repeats INSIDE the reply itself
  -- (device 2026-08-13: a duplicated sentence landed the reader on the
  -- second copy). 2026-08-15: short anchors (Arabic especially) repeat more
  -- than long English ones, so the capture side now counts the anchor's
  -- ordinal BEFORE the reader's line and this walks to THAT occurrence
  -- (fewer hits than counted keeps the last one found — best effort; no
  -- ordinal = 1 = the old first-after-marker rule). A body with no marker is
  -- one answer whole (a streamed artifact's text, a first answer with nothing
  -- above it, MessageHistory:createResultText): counted from its start.
  local marker = "<p>◉ KOAssistant:</p>"
  local mpos, msearch = nil, 1
  while true do
    local s = html_body:find(marker, msearch, true)
    if not s then break end
    mpos = s
    msearch = s + 1
  end
  local anchor_pos
  local remaining = tonumber(carry_occurrence) or 1
  local from = mpos and mpos + #marker or 1
  while remaining > 0 do
    local s = html_body:find(carry_anchor, from, true)
    if not s then break end
    anchor_pos = s
    remaining = remaining - 1
    from = s + 1
  end
  if not anchor_pos then
    local search_start = 1
    while true do
      local s = html_body:find(carry_anchor, search_start, true)
      if not s then break end
      anchor_pos = s
      search_start = s + 1
    end
  end
  if not anchor_pos then
    logger.dbg("KOAssistant: carry page break — anchor not in html")
    return html_body
  end
  -- Nearest block-open tag before the anchor
  local best, best_tag
  local i = 1
  while true do
    local s = html_body:find("<", i, true)
    if not s or s >= anchor_pos then break end
    local tag = html_body:match("^<(%a+)", s)
    if tag then
      tag = tag:lower()
      if tag == "p" or tag == "li" or tag == "pre" or tag == "blockquote"
          or tag:match("^h%d$") then
        best, best_tag = s, tag
      end
    end
    i = s + 1
  end
  if not best then
    logger.dbg("KOAssistant: carry page break — no block open before anchor")
    return html_body
  end
  -- Nothing-above guard: whitespace-collapsed visible text before the spot
  -- under ~40 CHARS means at most a bare marker line would fill the page
  local visible_prefix = html_body:sub(1, anchor_pos - 1):gsub("<[^>]*>", ""):gsub("%s+", "")
  if ulen(visible_prefix) < 40 then
    logger.dbg("KOAssistant: carry page break — skipped, nothing above the spot")
    return html_body
  end
  -- Marker-less text (artifact views): the composed prefix is viewer-only
  -- notices ("*Response generated without: ...*") rendered as emphasis-only
  -- paragraphs — 46-73 chars, so they beat the 40-char guard and the break
  -- put a notice alone on page 1
  -- (recon 2b, 2026-08-16). When everything above the anchor's block is
  -- emphasis-only, nothing the reader was keeping their place in sits above
  -- the spot — skip the break.
  if not mpos then
    local residue = html_body:sub(1, best - 1)
      :gsub("<em>.-</em>", ""):gsub("<i>.-</i>", "")
      :gsub("<[^>]*>", ""):gsub("\226\128\143", "")
      :gsub("\226\129[\167\169]", ""):gsub("%s+", "")
    if ulen(residue) < 40 then
      logger.dbg("KOAssistant: carry page break — skipped, only notice lines above the spot")
      return html_body
    end
  end
  -- Spot at the newest reply's very start: the marker break already tops it
  -- (marker/mpos computed at the top for the scoped anchor search). Bidi
  -- marks (RLM/RLI/PDI) count as nothing — this runs POST-bidi since
  -- 2026-08-15, and an RTL first paragraph starts with an inserted mark.
  local RLM = "\226\128\143"
  if mpos and mpos < anchor_pos then
    local between = html_body:sub(mpos + #marker, anchor_pos - 1):gsub("<[^>]*>", "")
      :gsub(RLM, ""):gsub("\226\129[\167\169]", "")
    if between:match("^%s*$") then
      logger.dbg("KOAssistant: carry page break — spot is the reply start, marker break suffices")
      return html_body
    end
  end
  local DIV = '<div class="koa-exchange-break"></div>'
  if best_tag == "p" then
    local content_start = html_body:find(">", best, true)
    content_start = content_start and (content_start + 1) or best
    -- Post-bidi paragraphs may carry attributes (text-align for RTL) and a
    -- leading direction mark: the reopened half must copy the opening tag
    -- verbatim (and the RLM) or the landed half flips to LTR — the visible
    -- "Arabic starts a line" mis-render (2026-08-15 device round)
    local open_tag = html_body:sub(best, content_start - 1)
    local starts_rli = html_body:sub(content_start, content_start + 2) == "\226\129\167"
    local before_in_block = html_body:sub(content_start, anchor_pos - 1):gsub("<[^>]*>", "")
      :gsub(RLM, "")
    if starts_rli then
      -- RLI-isolated paragraph (bullet conversion): a mid-split would strand
      -- the isolate unbalanced across the break — fall through to the
      -- before-block break below (bullets are short; near-exact anyway)
      logger.dbg("KOAssistant: carry page break — isolate paragraph, breaking before block")
    elseif not before_in_block:match("^%s*$") then
      -- Mid-paragraph spot: split at the anchor. Balance walk over inline tags
      -- between the paragraph's start and the anchor — depth 0 at the anchor
      -- means a clean cut; otherwise back the split to just before the open run
      local depth, last_balanced = 0, anchor_pos
      local j = content_start
      while true do
        local ts = html_body:find("<", j, true)
        if not ts or ts >= anchor_pos then break end
        local closing, name = html_body:match("^<(/?)(%a+)", ts)
        if name then
          name = name:lower()
          if name ~= "br" and name ~= "hr" and name ~= "img" then
            if closing == "/" then
              depth = math.max(0, depth - 1)
            else
              if depth == 0 then last_balanced = ts end
              depth = depth + 1
            end
          end
        end
        j = ts + 1
      end
      local split_at = depth > 0 and last_balanced or anchor_pos
      local reopen = open_tag
      if html_body:sub(content_start, content_start + 2) == RLM then
        -- Keep the original base-direction mark on the landed half
        reopen = reopen .. RLM
      end
      logger.dbg("KOAssistant: carry page break — paragraph split at reader's line",
        depth > 0 and "(backed to tag-balanced point)" or "(exact)",
        "anchor chars:", ulen(carry_anchor), "occurrence:", tonumber(carry_occurrence) or 1)
      return html_body:sub(1, split_at - 1) .. "</p>" .. DIV .. reopen .. html_body:sub(split_at)
    end
    -- Spot at the paragraph's first words: plain break before the block
  end
  logger.dbg("KOAssistant: carry page break before reader's block: yes")
  return html_body:sub(1, best - 1) .. DIV .. html_body:sub(best)
end

local function applyExchangePageBreaks(html_body, configuration, carry_anchor, carry_occurrence, lands)
  -- Runs AFTER addHtmlBidiAttributes since 2026-08-15: splitting a mixed
  -- Arabic paragraph BEFORE the bidi pass made the two halves classify
  -- differently (isPureRTL = has-RTL AND no-Latin), so the landed half
  -- rendered left-aligned. Post-bidi, the splitter copies the classified
  -- opening tag onto the reopened half instead.
  -- The carry break rides its own setting (stream_keep_read_position, gated at
  -- capture time) — it must not die with the exchange-break toggle below
  html_body = applyCarryPageBreak(html_body, carry_anchor, carry_occurrence)
  local f = configuration and configuration.features
  -- Default ON since 2026-08-12 (maintainer: no longer experimental)
  if f and f.chat_exchange_page_breaks == false then return html_body, false end
  -- LAST reply only (maintainer 2026-08-12): the goal is the NEWEST reply
  -- presented from a page top — older exchanges stay compact, so the
  -- transcript never accumulates whitespace; every re-render (each reply)
  -- moves the single break forward. Display-only by construction: the spacer
  -- exists in the rendered HTML, never in the transcript, saves or exports.
  -- MuPDF's plain-HTML layout only implements page-break-AFTER (headless
  -- probe), so an empty spacer div carrying the -after rule does the split
  -- (see div.koa-exchange-break in getViewerCSS). luamd emits the marker as
  -- its own plain paragraph (verified against the bundled lib).
  -- The break comes AFTER the reply's label (maintainer 2026-11-06, B561):
  -- the question and the label stay on the page before, and the landed page
  -- opens with the reply's first line. Three rules from the audit of
  -- 2026-11-12, each seen as a defect in the real widget
  -- (tests/scenarios/s09_reply_landing.lua):
  -- 1. The label goes to the page before only where the window lands on the
  --    reply. A window that opens at the top (`lands` false: Open Chats at
  --    Latest Reply off, the Chat button of a dictionary or translate
  --    window, a saved chat of one exchange) showed a first page holding the
  --    question and the label, the reply a page turn away: it keeps the rule
  --    of every release up to v0.24.1 (the break BEFORE the label, so the
  --    label and its reply start the new page together, and none after a
  --    short prefix, where the reply belongs under its question).
  -- 2. Nothing before the label: no break, or a page would hold the label
  --    alone (an answer that is the first thing in its window has no label,
  --    MessageHistory:createResultText; an empty line may stand above one).
  -- 3. Where the window lands, the break rides the label's own paragraph.
  --    As an empty spacer block after it, the block spilled onto a page of
  --    its own whenever the label was a page's last line, and the window
  --    landed on that empty page.
  -- 4. The reply's first block keeps its top margin (B696): MuPDF gives the
  --    first block after a forced break none, while the same block at a
  --    document's start has it, so the reply sat higher in this window than
  --    in the stream window it takes over from (18 to 24 pixels on a 300 dpi
  --    screen: "finished stream shifts a bit up"). An empty block after the
  --    label's paragraph, with no break of its own, restores the margin for
  --    every kind of block (probed through the app's MuPDF: heading,
  --    paragraph, list, table, code, quote, formula); a sibling rule with a
  --    padding missed code blocks and formulas.
  -- Returns the body and whether the landing's break went in (the landing
  -- reads it: the reply is then on the page after the label's).
  local marker = "<p>◉ KOAssistant:</p>"
  local last_pos, search_start = nil, 1
  while true do
    local s = html_body:find(marker, search_start, true)
    if not s then break end
    last_pos = s
    search_start = s + 1
  end
  if not last_pos then
    logger.dbg("KOAssistant: exchange page break — no marker")
    return html_body, false
  end
  local after = last_pos + #marker
  -- Nothing visible after the label (an empty reply): a break would end the
  -- transcript with a blank page
  if not html_body:sub(after):gsub("<[^>]*>", ""):match("%S") then
    logger.dbg("KOAssistant: exchange page break — nothing after the label")
    return html_body, false
  end
  -- Nothing visible before the label: the page before would hold it alone
  local visible_prefix = html_body:sub(1, last_pos - 1):gsub("<[^>]*>", "")
  if not visible_prefix:match("%S") then
    logger.dbg("KOAssistant: exchange page break — nothing before the label")
    return html_body, false
  end
  if lands == false then
    -- Rough visible-text length of the prefix is the proxy for "fits the
    -- first page" (the released rule, 2026-08-12)
    if #visible_prefix < 500 then
      logger.dbg("KOAssistant: exchange page break — opens at the top, short prefix, none")
      return html_body, false
    end
    logger.dbg("KOAssistant: exchange page break before the last reply's label (opens at the top): yes")
    return html_body:sub(1, last_pos - 1)
      .. '<div class="koa-exchange-break"></div>'
      .. html_body:sub(last_pos), false
  end
  logger.dbg("KOAssistant: exchange page break after the last reply's label: yes")
  return html_body:sub(1, last_pos - 1)
    .. '<p class="koa-exchange-break">◉ KOAssistant:</p><div></div>'
    .. html_body:sub(after), true
end

-- The direction pass (koassistant/ui/bidi.lua): every paragraph, heading,
-- list item, quote and table cell in the Markdown view takes a dir attribute
-- by the majority of its words, so a chat that mixes directions reads right
-- paragraph by paragraph; a list with a right-to-left item becomes paragraphs
-- with a literal marker (MuPDF draws no marker for a list with dir="rtl")
local addHtmlBidiAttributes = Bidi.addHtmlBidiAttributes

-- Show link options dialog
-- Delegates to KOReader's ReaderLink when available (gets all registered plugin
-- buttons like Wallabag, Wikipedia, etc.), falls back to basic dialog otherwise.
local link_dialog  -- Forward declaration for closures
local function showLinkDialog(link_url)
    if not link_url then return end

    -- When a book is open, delegate to ReaderLink's external link dialog.
    -- This gives us all registered plugin buttons (Wallabag, Wikipedia, etc.)
    local ReaderUI = require("apps/reader/readerui")
    local reader_ui = ReaderUI.instance
    if reader_ui and reader_ui.link then
        reader_ui.link:onGoToExternalLink(link_url)
        return
    end

    -- Fallback: basic dialog when no book is open (file browser, general chat)
    local QRMessage = require("ui/widget/qrmessage")

    local buttons = {}

    table.insert(buttons, {
        {
            text = _("Copy"),
            callback = function()
                Device.input.setClipboardText(link_url)
                UIManager:close(link_dialog)
                UIManager:show(Notification:new{
                    text = _("Link copied to clipboard"),
                })
            end,
        },
        {
            text = _("Show QR code"),
            callback = function()
                UIManager:close(link_dialog)
                UIManager:show(QRMessage:new{
                    text = link_url,
                    width = Screen:getWidth(),
                    height = Screen:getHeight(),
                })
            end,
        },
    })

    -- Add Wallabag if the plugin is loaded (works from file browser too)
    local row2 = {}
    local FileManager = require("apps/filemanager/filemanager")
    local fm = FileManager.instance
    if fm and fm.wallabag then
        local Event = require("ui/event")
        table.insert(row2, {
            text = _("Add to Wallabag"),
            callback = function()
                UIManager:close(link_dialog)
                UIManager:broadcastEvent(Event:new("AddWallabagArticle", link_url))
            end,
        })
    end

    if Device:canOpenLink() then
        table.insert(row2, {
            text = _("Open in browser"),
            callback = function()
                UIManager:close(link_dialog)
                Device:openLink(link_url)
            end,
        })
    end

    if #row2 > 0 then
        table.insert(buttons, row2)
    end

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(link_dialog)
            end,
        },
    })

    link_dialog = ButtonDialog:new{
        title = T(_("External link:\n\n%1"), BD.url(link_url)),
        buttons = buttons,
    }
    UIManager:show(link_dialog)
end

-- Handle link taps in HTML content
local function handleLinkTap(link)
    if link and link.uri then
        showLinkDialog(link.uri)
    end
end

-- What Copy, Save to Note or Export takes: the list of a long press on the
-- button, or of a tap where its setting is Ask every time
-- @param title string Dialog title
-- @param kind string|nil whose names the choices have (Constants.contentLabel:
--   "dictionary", "translate"): those of the setting the list belongs to, which
--   the "Always:" row under them shows too
-- @param callback function(content) Called with selected content type
-- `extra` = rows of the caller's own after the content rows: { text, callback },
-- or { separator = true } for the double line that sets setting rows apart
-- (standingRows: the button's own setting, and the way to its settings)
-- `anchor` = KOReader's anchor for the dialog; a function is handed the dialog
-- (its size is known by then), for a caller that places it by its size
-- `current` = the choice a plain tap takes (the reader's setting), where the
-- list is a button's long-press: its row carries a tick, so the list says
-- what happens without it. nil where the list IS the tap (Ask every time).
local function showContentPicker(title, kind, callback, anchor, extra, current)
    local content_dialog
    local buttons = {}
    for _idx, value in ipairs({ "full", "qa", "response", "everything" }) do
        local label = Constants.contentLabel(value, kind)
        table.insert(buttons, {
            {
                text = value == current and ("\u{2713} " .. label) or label,
                callback = function()
                    UIManager:close(content_dialog)
                    callback(value)
                end,
            },
        })
    end
    for _idx, row in ipairs(extra or {}) do
        if row.separator then
            table.insert(buttons, {})
        else
            table.insert(buttons, {
                {
                    text = row.text,
                    callback = function()
                        UIManager:close(content_dialog)
                        row.callback()
                    end,
                },
            })
        end
    end
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(content_dialog)
            end,
        },
    })

    local place = anchor
    if type(anchor) == "function" then
        place = function() return anchor(content_dialog) end
    end
    content_dialog = ButtonDialog:new{
        shrink_unneeded_width = true,
        title = title,
        anchor = place,
        buttons = buttons,
    }
    UIManager:show(content_dialog)
end

-- Pre-process markdown tables to HTML (luamd doesn't support tables)
-- Tables with more columns than this are rendered as stacked "Header: value"
-- blocks instead of a grid: MuPDF's HTML engine can't shrink a wide table below
-- the sum of its column minimum widths (it ignores table-layout:fixed and
-- word-wrap), so many-column grids run off the right edge with no way to scroll
-- back. Stacked blocks always fit the viewer width. Tune this to taste.
local WIDE_TABLE_COLS = 3

-- B066: two cheap robustness pre-passes ahead of luamd, one chokepoint for
-- every MD() call site. (The third, footnote escaping, is unnecessary:
-- preprocessBrackets already entity-escapes "[^1]" — probed 2026-08-25.)
--  1. Fence heal: an odd number of ``` fences (a response cut short inside a
--     code block, or one still streaming) makes luamd throw (md.lua:280,
--     match on nil) and the whole viewer falls back to plain text; append the
--     closing fence instead.
--  2. Math protection: inside $...$ / $$...$$ spans, luamd's emphasis pass
--     pairs underscores/asterisks ACROSS spans ("$a_1$ and $b_2$" -> <em>);
--     entity-escape them so the math text renders literally and intact.
--     Since #105 (2026-09-02) applyMath converts math spans to HTML AHEAD of
--     this pass, so the shield only meets spans it left alone (toggle off,
--     prose like "$5 and 10$").
--  3. List continuation join (#90, 2026-08-26, from an exported Recap): a
--     bullet whose body sits on the NEXT indented line ("* **label**:\n  body")
--     is standard lazy continuation, but luamd closes the <li> at the line
--     end and emits the body as a <p> SIBLING inside the <ul>, which MuPDF
--     renders as an empty bullet (Text mode showed the bodies). Join such
--     lines onto their item; nested items, blank lines and fences are kept.
local function joinListContinuations(text)
    local lines = {}
    for line in text:gmatch("([^\n]*)\n?") do lines[#lines + 1] = line end
    if #lines > 0 and lines[#lines] == "" then lines[#lines] = nil end
    local out, in_fence, i = {}, false, 1
    local function isItem(l)
        return l:match("^%s*[%*%-%+]%s") or l:match("^%s*%d+[%.%)]%s")
    end
    while i <= #lines do
        local line = lines[i]
        if line:match("^%s*```") then in_fence = not in_fence end
        if not in_fence and isItem(line) then
            local j = i + 1
            while lines[j] and lines[j]:match("^%s%s+%S") and not isItem(lines[j])
                and not lines[j]:match("^%s*```") do
                line = line:gsub("%s+$", "") .. " " .. lines[j]:gsub("^%s+", "")
                j = j + 1
            end
            i = j
        else
            i = i + 1
        end
        out[#out + 1] = line
    end
    return table.concat(out, "\n")
end

local function healMarkdown(text)
    if not text then return text end
    -- 1. fence heal, at the open fence's own indentation: luamd closes a
    -- fence only with one at the same depth, so a code block under a list
    -- item ("1. Run:" then an indented fence) closed at the margin still
    -- threw, and the whole answer showed as plain text for as long as that
    -- block was streaming
    local fences, open_indent = 0, ""
    for line in text:gmatch("[^\n]*") do
        local indent = line:match("^(%s*)```")
        if indent then
            fences = fences + 1
            if fences % 2 == 1 then open_indent = indent end
        end
    end
    if fences % 2 == 1 then
        text = text .. "\n" .. open_indent .. "```\n"
    end
    -- 2. math protection ($$...$$ first, then single-$ spans on one line)
    local function shield(body)
        return (body:gsub("_", "&#95;"):gsub("%*", "&#42;"))
    end
    text = text:gsub("%$%$(.-)%$%$", function(body) return "$$" .. shield(body) .. "$$" end)
    text = text:gsub("%$([^%$\n]-%S)%$", function(body) return "$" .. shield(body) .. "$" end)
    -- 3. list continuation join
    text = joinListContinuations(text)
    return text
end

-- The cells of one line of a table, the empty ones included: a comparison's
-- first header cell is empty as a rule, and a cell left out moved every one
-- after it a column to the left (B1187)
local function tableCells(line)
    local inner = line:match("^%s*|?(.-)%s*$"):gsub("|$", "")
    local cells = {}
    for cell in (inner .. "|"):gmatch("([^|]*)|") do
        cells[#cells + 1] = cell:match("^%s*(.-)%s*$")
    end
    return cells
end

local function preprocessMarkdownTables(text)
    if not text then return text end
    text = healMarkdown(text)

    local lines = {}
    for line in text:gmatch("([^\n]*)\n?") do
        table.insert(lines, line)
    end

    local result = {}
    local i = 1

    while i <= #lines do
        local line = lines[i]

        -- Check if this line looks like a table row (contains | and isn't a code block)
        local is_table_row = line:match("^%s*|.*|%s*$") or line:match("^%s*[^|]+|[^|]+")

        -- Also check if next line is a separator row (|----|----| pattern)
        local next_line = lines[i + 1]
        local is_separator = next_line and next_line:match("^%s*|?[%s%-:]+|[%s%-:|]+$")

        if is_table_row and is_separator then
            -- Found a markdown table, parse it

            -- Parse header row
            local header_cells = tableCells(line)

            -- Parse alignment from separator row
            local alignments = {}
            for sep in next_line:gmatch("[^|]+") do
                local trimmed = sep:match("^%s*(.-)%s*$")
                if trimmed and trimmed:match("^:?%-+:?$") then
                    if trimmed:match("^:.*:$") then
                        table.insert(alignments, "center")
                    elseif trimmed:match(":$") then
                        table.insert(alignments, "right")
                    else
                        table.insert(alignments, "left")
                    end
                end
            end

            -- Skip header and separator rows
            i = i + 2

            -- Collect body rows (each is a list of cell strings)
            local body_rows = {}
            while i <= #lines do
                local body_line = lines[i]

                -- Check if still a table row
                if not (body_line:match("^%s*|.*|%s*$") or body_line:match("^%s*[^|]+|[^|]+")) then
                    break
                end

                -- Skip empty lines within table
                if body_line:match("^%s*$") then
                    break
                end

                table.insert(body_rows, tableCells(body_line))

                i = i + 1
            end

            local table_html = {}
            if #header_cells > WIDE_TABLE_COLS then
                -- Too wide for MuPDF to fit -- stack each row as labeled blocks.
                -- (the direction pass finds these blocks by their tags: Bidi.STACK_OPEN / STACK_LINE)
                for _r, cells in ipairs(body_rows) do
                    table.insert(table_html, Bidi.STACK_OPEN)
                    for j = 1, #header_cells do
                        local val = cells[j]
                        if val and val ~= "" then
                            local label = header_cells[j] ~= "" and "<b>" .. header_cells[j] .. ":</b> " or ""
                            table.insert(table_html, Bidi.STACK_LINE .. label .. val .. "</p>")
                        end
                    end
                    table.insert(table_html, '</div>')
                end
            else
                -- Narrow enough for a normal grid.
                table.insert(table_html, "<table>")
                if table.concat(header_cells) ~= "" then
                    table.insert(table_html, "<thead><tr>")
                    for j, cell in ipairs(header_cells) do
                        local align = alignments[j] or "left"
                        table.insert(table_html, string.format('<th style="text-align:%s">%s</th>', align, cell))
                    end
                    table.insert(table_html, "</tr></thead>")
                end

                table.insert(table_html, "<tbody>")
                for _r, cells in ipairs(body_rows) do
                    table.insert(table_html, "<tr>")
                    for j, cell in ipairs(cells) do
                        local align = alignments[j] or "left"
                        table.insert(table_html, string.format('<td style="text-align:%s">%s</td>', align, cell))
                    end
                    table.insert(table_html, "</tr>")
                end
                table.insert(table_html, "</tbody></table>")
            end

            table.insert(result, table.concat(table_html, "\n"))
        else
            table.insert(result, line)
            i = i + 1
        end
    end

    return table.concat(result, "\n")
end

-- A translate window's lines are paragraphs (B697). KOReader hands a page or
-- a selection over with one line break between its paragraphs, a model that
-- translates it answers the same way, and Markdown reads a single line break
-- as a space: the page's paragraphs, the original's and the translation's,
-- showed as one block (the Plain Text view showed them apart). Display only:
-- a blank line goes between two lines of plain text, so each is a paragraph
-- of its own. Lines the Markdown library gives a meaning are left alone (a
-- list item, a heading, a quote, a table row, a rule or a heading's
-- underline, an HTML block, indented code), and so is everything inside a
-- code fence or a display formula. A line's fate rests on the line before it
-- alone, never across a blank line, so a text converted in pieces cut at
-- blank lines (the Markdown stream view) gives the whole conversion's HTML.
local function isTextLine(line)
  if not line:find("%S") or line:find("^    ") or line:find("^\t") then return false end
  local s = line:match("^%s*(.*)$")
  return not (s:find("^[-*+]%s") or s:find("^%d+[.)]%s") or s:find("^#") or s:find("^>") or s:find("^<")
    or s:find("^[=%-_%*]+%s*$") or s:find("|", 1, true) or s:find("^%$%$") or s:find("^\\[%[%]]"))
end

-- Every line of a text with what it is: fn(line, is_text), is_text = a line
-- of plain text outside a code fence and a display formula
local function eachLine(text, fn)
  local in_fence, in_formula, in_bracket = false, false, false
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    local is_text = false
    if line:find("^%s*```") or line:find("^%s*~~~") then
      in_fence = not in_fence
    elseif not in_fence then
      -- a display formula across lines: "$$" on a line of its own or \[ ... \]
      local was_inside = in_formula or in_bracket
      local _d, dollars = line:gsub("%$%$", "")
      if dollars % 2 == 1 then in_formula = not in_formula end
      local _o, opens = line:gsub("\\%[", "")
      local _c, closes = line:gsub("\\%]", "")
      if opens > closes then in_bracket = true elseif closes > opens then in_bracket = false end
      is_text = not was_inside and not in_formula and not in_bracket and isTextLine(line)
    end
    fn(line, is_text)
  end
end

local function lineParagraphs(text)
  if type(text) ~= "string" or not text:find("\n", 1, true) then return text end
  local out, after_text = {}, false
  eachLine(text, function(line, is_text)
    if is_text and after_text then out[#out + 1] = "" end
    out[#out + 1] = line
    after_text = is_text
  end)
  return table.concat(out, "\n")
end

-- The reader's own lines are paragraphs too (B712). A message typed with line
-- breaks in it showed as one block in the Markdown view, for the same reason
-- (the Plain Text view shows the lines as typed). Display only, and in the
-- chat window's conversion of its whole text alone (the stream view shows an
-- answer): inside a message of the reader's, from its "▶ User:" label to the
-- next "◉ KOAssistant:" label, the rule above. A window without the labels (a
-- dictionary or compact view) is as it was. Not a line break tag: MuPDF adds
-- the paragraph's bottom margin after a paragraph's first <br> and after no
-- later one (probed 2026-11-17: line tops 36, 26, 26 px apart), so three
-- typed lines showed as one line and a pair.
local function typedLineParagraphs(text)
  if type(text) ~= "string" or not text:find("▶ User:", 1, true) then return text end
  local out, after_text, typed = {}, false, false
  eachLine(text, function(line, is_text)
    if line == "▶ User:" then
      typed = true
    elseif line == "◉ KOAssistant:" then
      typed = false
    end
    if typed and is_text and after_text then out[#out + 1] = "" end
    out[#out + 1] = line
    after_text = is_text
  end)
  return table.concat(out, "\n")
end

-- Whether a window shows a translation, whose lines are paragraphs (a page's
-- too, a PDF's as well: page_paragraphs.lua): the viewer's own mark, else the
-- request's (the stream view's stand-in has only the features)
local function linesAreParagraphs(viewer)
  local f = viewer.configuration and viewer.configuration.features
  local translate = (f and f.translate_view == true) or false
  if viewer.translate_view ~= nil then translate = viewer.translate_view == true end
  return translate
end

-- Auto-linkify plain URLs that aren't already part of markdown links
-- Converts https://example.com to [https://example.com](https://example.com)
-- Also handles www.example.com (adds https://)
local function autoLinkUrls(text)
    if not text then return text end

    -- Step 1: Protect existing markdown links by storing them. The URL group is a
    -- balanced-paren match (%b()) so links whose URL contains parentheses survive
    -- intact (Wikipedia disambiguation, e.g. Mercury_(planet)) -- a plain [^%)]+
    -- stopped at the first ')' and truncated them.
    local links = {}
    local link_count = 0
    local result = text:gsub("%[([^%]]+)%](%b())", function(link_text, paren)
        link_count = link_count + 1
        local placeholder = "XURLLINKX" .. link_count .. "XURLLINKX"
        links[link_count] = "[" .. link_text .. "](" .. paren:sub(2, -2) .. ")"
        return placeholder
    end)

    -- Step 2: Convert http:// and https:// URLs to markdown links
    result = result:gsub("(https?://[%w%-%./_~:?#@!$&'*+,;=%%]+)", function(url)
        -- Clean trailing punctuation
        local clean_url = url:gsub("[.,;:!?)]+$", "")
        local trailing = url:sub(#clean_url + 1)
        return "[" .. clean_url .. "](" .. clean_url .. ")" .. trailing
    end)

    -- Step 3: Convert www. URLs (need to check they're not already converted)
    -- Only match www. that isn't preceded by :// (to avoid matching https://www.)
    result = result:gsub("([^/])(www%.[%w%-%./_~:?#@!$&'*+,;=%%]+)", function(prefix, url)
        local clean_url = url:gsub("[.,;:!?)]+$", "")
        local trailing = url:sub(#clean_url + 1)
        return prefix .. "[" .. clean_url .. "](https://" .. clean_url .. ")" .. trailing
    end)
    -- Handle www. at very start of text
    if result:match("^www%.") then
        result = result:gsub("^(www%.[%w%-%./_~:?#@!$&'*+,;=%%]+)", function(url)
            local clean_url = url:gsub("[.,;:!?)]+$", "")
            local trailing = url:sub(#clean_url + 1)
            return "[" .. clean_url .. "](https://" .. clean_url .. ")" .. trailing
        end)
    end

    -- Step 4: Restore the protected markdown links
    for i = 1, link_count do
        local placeholder = "XURLLINKX" .. i .. "XURLLINKX"
        result = result:gsub(placeholder, function() return links[i] end)
    end

    return result
end

-- LaTeX math → readable HTML (#105, koassistant/ui/math.lua). Display-only and
-- FIRST in the markdown pre-pass: it must see raw "[" / "]" before
-- preprocessBrackets entity-escapes them, and its output carries no "$", so
-- healMarkdown's shield only ever meets spans this pass left alone (the toggle
-- off, or prose like "$5 and 10$"). Saves, copies, exports and the plain-text
-- view keep the original notation.
local function applyMath(viewer, text)
    if viewer.render_math == false or not MathRender.hasMath(text) then
        return text
    end
    return MathRender.render(text)
end

-- Pre-process brackets to prevent them being rendered as links
-- Square brackets in markdown can be interpreted as link references
local function preprocessBrackets(text)
    if not text then return text end

    -- Convert real markdown links to HTML <a> tags OURSELVES, before luamd runs:
    -- luamd's own link parser truncates the URL at the first ')', so a link like
    -- [Mercury](https://en.wikipedia.org/wiki/Mercury_(planet)) renders with an
    -- empty href and the tail leaks as plain text. We emit the anchor with a
    -- balanced-paren (%b()) URL match, and luamd passes inline HTML through
    -- untouched. The generated anchors are stashed behind placeholders so the
    -- bracket-escaping below can't touch the href/text.
    local links = {}
    local link_count = 0
    local protected_text = text:gsub("%[([^%]]+)%](%b())", function(link_text, paren)
        link_count = link_count + 1
        local placeholder = "XMDLINKX" .. link_count .. "XMDLINKX"
        links[link_count] = string.format('<a href="%s">%s</a>', paren:sub(2, -2), link_text)
        return placeholder
    end)

    -- Now escape all remaining square brackets to HTML entities
    protected_text = protected_text:gsub("%[", "&#91;")
    protected_text = protected_text:gsub("%]", "&#93;")

    -- Restore the generated anchors from placeholders
    for i = 1, link_count do
        local placeholder = "XMDLINKX" .. i .. "XMDLINKX"
        protected_text = protected_text:gsub(placeholder, function() return links[i] end)
    end

    return protected_text
end

-- CSS for markdown rendering (function to support dynamic text-align).
-- rtl_css: the script fonts' rules (koassistant/ui/script_fonts.lua; its run
-- pass wraps the scripts' runs and emoji in spans of those classes), appended last.
local function getViewerCSS(text_align, rtl_css)
    text_align = text_align or "auto"
    -- "auto" (recon 2g default, 2026-08-17): no text-align rule — paragraphs
    -- align to their writing direction via the direction pass's dir attributes
    -- (koassistant/ui/bidi.lua), left for LTR and right for RTL. An explicit
    -- left or right is logical under dir="rtl", so the pass swaps it inline on
    -- right-to-left blocks.
    local align_rule = text_align ~= "auto"
        and ("    text-align: " .. text_align .. ";\n") or ""
    return string.format([[
@page {
    margin: 0;
    font-family: 'Noto Sans';
}

body {
    margin: 0;
    line-height: 1.3;
%s    padding: 0;
}

blockquote {
    margin: 0.5em 0;
    padding-left: 1em;
    border-left: 3px solid #ccc;
}

/* "Latest reply on new page": applyExchangePageBreaks gives the newest
   reply's label paragraph this class (B561), and the stream-position carry
   puts an empty spacer div of the same class before the reader's block.
   MuPDF's plain-HTML layout implements page-break-AFTER but NOT
   page-break-before (probed headlessly against the bundled libwrap-mupdf
   2026-08-12 and 2026-10-28: 30 paras + pb-after = 31 pages, pb-before =
   no-op), so both ride an -after rule. Inline style attributes ARE applied
   (the direction pass writes the alignment swap and a quote's inset inline). */
.koa-exchange-break {
    page-break-after: always;
}

code {
    background-color: #f0f0f0;
    padding: 0.1em 0.3em;
    border-radius: 3px;
    font-family: monospace;
    font-size: 0.9em;
}

pre {
    background-color: #f0f0f0;
    padding: 0.5em;
    border-radius: 3px;
    /* MuPDF cannot scroll a block, so overflow-x: auto CLIPPED long code lines
       at the right edge (probed 2026-09-04); wrap them instead. */
    white-space: pre-wrap;
    word-wrap: break-word;
    margin: 0.5em 0;
}

pre code {
    background-color: transparent;
    padding: 0;
}

ol, ul {
    margin: 0.5em 0;
    padding-left: 1.5em;
}

/* MuPDF's built-in stylesheet assigns bullets by depth (level 2 = a hollow
   circle drawn larger than the text, level 3 = a square) and a plain author
   rule does not override it, so !important is required. ul-only on purpose:
   an li rule would turn ordered lists into bullets (probed 2026-09-04). */
ul, ul ul, ul ul ul {
    list-style-type: disc !important;
}

h1, h2, h3, h4, h5, h6 {
    margin: 0.5em 0 0.3em 0;
    font-weight: bold;
}

h1 { font-size: 1.5em; }
h2 { font-size: 1.3em; }
h3 { font-size: 1.1em; }

p {
    margin: 0.5em 0;
}

/* What a model does while no words of its answer come, in the streaming
   window (koassistant/request/stream_activity.lua): a heading, and under it,
   set in, its searches or its thinking; and the window of Show Reasoning.
   Thinking is italic and almost black, never a grey that is hard to read on
   e-ink, and keeps its single line breaks, which Markdown would join. */
p.koa-doing {
    font-weight: bold;
    margin: 0.5em 0 0.2em 0;
}

p.koa-lines {
    margin: 0.2em 0 0.5em 1em;
    white-space: pre-line;
}

div.koa-thinking {
    font-style: italic;
    color: #222;
}

div.koa-thinking p, div.koa-thinking li {
    white-space: pre-line;
}

/* display math ($$ / \[ \]) rendered by koassistant_math.lua */
p.koa-math {
    text-align: center;
    margin: 0.6em 0;
}

table {
    border-collapse: collapse;
    margin: 0.5em 0;
    width: 100%%;
    table-layout: fixed;
}

/* No "overflow-wrap: break-word" on cells (B702). MuPDF never makes a column
   narrower than its widest word (its min width is that word's, whatever this
   property says: a long word runs off the page with it and without it, probed
   2026-11-17), so the property only ever acted where a column holds single
   words: such a column is given exactly its word's width, the room MuPDF
   then finds in the cell differs from it by a rounding, and half of the time
   the word was split over two lines ("capital" and its full stop, an Arabic
   word after its second letter). Without it a word that is a hair too wide
   has no place to break and stays whole. */
td, th {
    border: 1px solid #ccc;
    padding: 0.3em 0.5em;
}

th {
    background-color: #f0f0f0;
    font-weight: bold;
}

hr {
    border: none;
    border-top: 1px solid #999;
    margin: 0.8em 0;
}
]], align_rule) .. (rtl_css or "")
end

local ChatGPTViewer = InputContainer:extend {
  title = nil,
  text = nil,
  width = nil,
  height = nil,
  buttons_table = nil,
  -- See TextBoxWidget for details about these options
  -- Default alignment is "auto" (recon 2g, 2026-08-17): start-aligned per
  -- writing direction — left for LTR, right for RTL — in both render paths.
  -- `justified` is DERIVED from text_align at init ("justify" only); the
  -- non-strict "left" alignment below is BiDi-logical start, so RTL
  -- paragraphs right-align on the TextBoxWidget path by construction.
  alignment = "left",
  justified = false,
  render_markdown = true, -- Convert markdown to HTML for display
  render_math = true, -- Render LaTeX math as readable formulas (markdown mode only)
  strip_markdown_in_text_mode = true, -- Strip markdown syntax in plain text mode
  markdown_font_size = 20, -- Font size for markdown rendering
  text_align = "auto", -- "auto" (per direction) | "left" | "justify" | "right"
  lang = nil,
  para_direction_rtl = nil,
  auto_para_direction = true,
  alignment_strict = false,

  title_face = Font:getFace("smallinfofont"), -- Regular weight (default x_smalltfont is Bold)
  title_multilines = nil,         -- see TitleBar for details
  title_shrink_font_to_fit = nil, -- see TitleBar for details
  text_face = Font:getFace("x_smallinfofont"),
  fgcolor = Blitbuffer.COLOR_BLACK,
  text_padding = Size.padding.large,
  text_margin = Size.margin.small,
  button_padding = Size.padding.default,
  -- Bottom row with Close, Find buttons. Also added when no caller's buttons defined.
  add_default_buttons = nil,
  default_hold_callback = nil,   -- on each default button
  find_centered_lines_count = 5, -- line with find results to be not far from the center

  onAskQuestion = nil,
  save_callback = nil, -- New callback for saving chat
  export_callback = nil, -- New callback for exporting chat
  tag_callback = nil, -- Callback for tagging chat (receives showTagDialog function)
  pin_callback = nil, -- Callback for pinning/unpinning response as artifact
  star_callback = nil, -- Callback for starring/unstarring conversation
  get_pin_state = nil, -- Function returning (is_pinned, pin_id)
  get_star_state = nil, -- Function returning is_starred
  scroll_to_bottom = false, -- Whether to scroll to bottom on show
  scroll_to_last_question = false, -- Whether to scroll to last user question on show

  -- Recreate function for rotation handling
  -- Set by dialogs.lua to enable window recreation on screen rotation
  _recreate_func = nil,

  -- Opened from the Minimal Popup by a tap in it: what shows the popup again
  -- (MinimalPopup:wayBack), for backToPopup
  back_to_popup = nil,

  -- Session-only toggle for hiding highlighted text (does not persist)
  hide_highlighted_text = false,

  -- Session-only web search override (nil = follow global, true = force on, false = force off)
  session_web_search_override = nil,
  session_tools_override = nil,  -- Reply-dialog Tools toggle (parity slice (b))

  -- Compact view mode (used for dictionary lookups)
  compact_view = false,

  -- Dictionary view mode (full-size with dictionary buttons)
  dictionary_view = false,

  -- Minimal buttons mode (used for dictionary lookups)
  -- Shows only: MD/Text, Copy, → Chat, Close
  minimal_buttons = false,

  -- Translate view mode (special view for translations)
  -- Shows: MD/Text, Copy, → Chat, Toggle Quote, Close
  translate_view = false,

  -- Session toggle for hiding original text in translate view
  translate_hide_quote = false,

  -- Original highlighted text for translate view toggle
  original_highlighted_text = nil,

  -- Simple view mode (read-only viewer for cached analyses)
  -- Shows only: MD/Text, Copy, Scroll, Close (plus Regenerate/Delete if callbacks provided)
  simple_view = false,

  -- A page of the plugin's own in this window's drawing, over the whole screen
  -- (an X-Ray's entry: koassistant/xray/xray_page.lua): no frame, never moved,
  -- its buttons the caller's (`buttons_table`), `text` the page as plain text.
  -- { html = the page for the Markdown view, whose words are never read as
  --     Markdown, css = rules added to the window's stylesheet,
  --   gear_rows = function(close): rows the gear's menu starts with,
  --   prev, next = functions: where a page key or a tap goes at the text's ends,
  --   dress = function(box): adds what is the page's own to the HTML widget
  --     that shows it (the names in it as links: name_links.lua) }
  full_page = nil,

  -- Callbacks for simple_view regenerate/delete functionality
  -- on_regenerate: function() called when user clicks Regenerate (should close viewer and regenerate)
  -- on_delete: function() called when user clicks Delete (should close viewer and clear cache)
  -- cache_type_name: display name for confirmation dialogs (e.g., "X-Ray", "Summary", "Analysis")
  on_regenerate = nil,
  regenerate_label = nil,  -- Custom label for regenerate button (e.g., "Update" instead of "Regenerate")
  on_delete = nil,
  cache_type_name = nil,
  -- delete_options (round 28): optional {{ text, arg }, ...} — when set, Delete
  -- opens a choice dialog instead of a yes/no confirm and passes the chosen
  -- `arg` to on_delete. Used by X-Ray to ask about its archived versions.
  delete_options = nil,
  delete_title = nil,

  -- The text is a model's thinking (Show Reasoning): drawn as the streaming
  -- window draws it, so that it is not taken for an answer (thinkingHtml)
  thinking = false,

  -- Artifact viewer context (simple_view only)
  -- _info_text: pre-built multi-line string for Info popup (model, date, source, etc.)
  -- _artifact_file: book file path for cross-navigation and Open button
  -- _artifact_key: current artifact key for excluding from "Other Artifacts" list
  -- _artifact_book_title/author: for passing to cross-navigation viewers
  -- _book_open: whether the book is currently open in the reader
  _info_text = nil,
  _artifact_file = nil,
  _artifact_key = nil,
  _artifact_book_title = nil,
  _artifact_book_author = nil,
  _book_open = false,
  -- group_open (item 46): callback for the "→ Group" button on grouped
  -- books' artifacts — opens the members popup (caller-built, main.lua
  -- _showGroupMembersPopup); this viewer stays open underneath (peek & return)
  group_open = nil,

  -- Callbacks for notebook viewer (simple_view for notebooks)
  -- on_edit: function() called when user clicks Edit (should close viewer and open editor)
  -- on_open_reader: function() called when user clicks Open in Reader (should close viewer and open ReaderUI)
  -- on_export: function() called when user clicks Export (for non-cache content like notebooks)
  on_edit = nil,
  on_open_reader = nil,
  on_export = nil,

  -- Metadata for cache export (simple_view only)
  -- Contains: cache_type, book_title, book_author, progress_decimal, model, timestamp, used_annotations
  cache_metadata = nil,

  -- Original cache content without metadata header (simple_view only)
  -- Used by copy/export to avoid duplicating metadata already added by Export.formatCacheContent()
  _cache_content = nil,

  -- Selection position data for "Save to Note" feature
  -- Contains pos0, pos1, sboxes, pboxes for recreating highlight
  selection_data = nil,

  -- Configuration passed from dialogs.lua (must be in defaults to ensure proper option merging)
  configuration = nil,
}

-- The script fonts' CSS rules for this window (the setting Right-to-left
-- text font for the Arabic face; the fixed faces for
-- Hebrew, Devanagari, Bengali and emoji; B558, B621), read from the window's
-- own configuration so a chat opened before a change keeps its look. Second
-- value: the folder the renderer finds those fonts from, for the widget's
-- html_resource_directory (nil without a rule)
function ChatGPTViewer:_scriptFontCSS(html_body)
  local features = self.configuration and self.configuration.features
  return ScriptFonts.css(features, html_body)
end

-- A dictionary window of a right-to-left language: the IPA reorder before
-- the Markdown pass and the "starts with RTL" block rule of the direction pass
function ChatGPTViewer:_needsRtlFix()
  local dict_lang = self.configuration and self.configuration.features
      and self.configuration.features.dictionary_language
  return (self.compact_view or self.dictionary_view) and Languages.isRTL(dict_lang) or false
end

-- The direction of the answer in a dictionary window that shows the book's
-- own sentence above it (the excerpt). The two have no marker between them,
-- so the direction pass would count the excerpt's words into the answer's
-- main direction: an English definition under a long Arabic sentence was
-- judged an Arabic text, and its line, which opens with the Arabic headword,
-- was laid out right-to-left. The answer's direction is the answer's own
-- words'. nil = no excerpt shown (the pass counts as everywhere else).
function ChatGPTViewer:_answerDirection(text)
  if not (self.compact_view or self.dictionary_view) or type(text) ~= "string" then return nil end
  local history = self._message_history or self.original_history
  local excerpt = history and history.source_excerpt
  if type(excerpt) ~= "string" or excerpt == "" or text:sub(1, #excerpt) ~= excerpt then return nil end
  return Bidi.mainDirection(text:sub(#excerpt + 1))
end

-- THE Markdown pipeline, one copy for every build of the HTML view (init,
-- update, rebuildScrollWidget, the translate toggle; the refresh goes through
-- rebuild; the streaming window renders through the export below): the IPA
-- reorder, the math pass, links, brackets, tables, luamd, the direction pass
-- (post-bidi page breaks copy the classified opening tag so a split Arabic
-- paragraph keeps its direction, 2026-08-15), then the marks that hold a pair
-- of brackets together (B981) and the script runs' spans last, since the page
-- breaks match the HTML by its text. `viewer` is any
-- table with render_math, text_align and configuration.
--
-- Two halves, so the streaming window can keep the first half's result for
-- the part of an answer that is finished and convert only what is new
-- (koassistant/request/stream_markdown.lua, which also says where a text may
-- be cut): markdownBlocks = the text to the Markdown library's HTML, block by
-- block, and what it costs most of; finishHtml = the passes that read the
-- whole document (a message's main direction, the reply's page break, the
-- script runs). opts.quiet: no log line and no plain-text stand-in when the
-- library fails, nil and the error instead.
local function markdownBlocks(viewer, text, opts)
  local source_text = text or ""
  if opts.ipa_fix then source_text = fixIPABidi(source_text) end
  if linesAreParagraphs(viewer) then source_text = lineParagraphs(source_text) end
  local auto_linked = autoLinkUrls(applyMath(viewer, source_text))
  local bracket_escaped = preprocessBrackets(taskListBoxes(auto_linked))
  local preprocessed_text = preprocessMarkdownTables(bracket_escaped)
  -- Each numbered item carries its own number through the library, which
  -- drops it (koassistant/ui/list_numbers.lua; resolved in finishHtml)
  local html_body, err = MD(require("koassistant.ui.list_numbers").mark(preprocessed_text), {})
  if err then
    if opts.quiet then return nil, err end
    logger.warn("ChatGPTViewer: could not generate HTML", err)
    -- Fallback to plain text if HTML generation fails
    html_body = "<pre>" .. (text or "Missing text.") .. "</pre>"
  end
  return taskListItems(html_body)
end

local function finishHtml(viewer, html_body, opts)
  -- Numbered lists as the answer numbered them: before the direction pass,
  -- which writes a right-to-left list's markers by counting its items
  html_body = require("koassistant.ui.list_numbers").resolve(html_body)
  html_body = addHtmlBidiAttributes(html_body,
    { use_starts_with_rtl = opts.ipa_fix, main = opts.main, text_align = viewer.text_align })
  -- (a window built again opens where the reader was, not on the reply, and
  -- the reply keeps the page it had: captureState)
  local lands = viewer.scroll_to_last_question
  if viewer._reply_page then lands = true end
  local reply_break
  -- (a streamed answer is no transcript, and it is drawn again at every step of
  -- the waiting dots: each drawing wrote a debug line that it has no label)
  if not viewer.no_transcript then
    html_body, reply_break = applyExchangePageBreaks(html_body, viewer.configuration,
      opts.carry_anchor, opts.carry_occurrence, lands)
  end
  return ScriptFonts.markRuns(Bidi.holdBrackets(html_body)), reply_break
end

local function markdownHtml(viewer, text, opts)
  opts = opts or {}
  return finishHtml(viewer, markdownBlocks(viewer, text, opts), opts)
end

-- This window's HTML for its text: the pipeline above on its own settings
-- and carry anchor; the reply break it finds is kept for the landing
function ChatGPTViewer:_markdownHtml(text)
  if self.full_page then
    return ChatGPTViewer._flushTop((finishHtml(self, self.full_page.html, {})))
  end
  local html_body, reply_break = markdownHtml(self, typedLineParagraphs(self:_linkOwn(text)), {
    ipa_fix = self:_needsRtlFix(),
    main = self:_answerDirection(text),
    carry_anchor = self._stream_carry_anchor,
    carry_occurrence = self._stream_carry_occurrence,
  })
  self._reply_break = reply_break
  if self.thinking then return ChatGPTViewer.thinkingHtml(html_body, text) end
  return html_body
end

-- The text as the Plain Text view shows it: its Markdown marks taken out
-- unless the reader keeps them, the IPA of a right-to-left dictionary in its
-- place; a page of the plugin's own as it is written
function ChatGPTViewer:_plainText(text)
  if self.full_page then return text end
  text = require("koassistant.ui.answer_links").asWords(text or "", self.minimal_buttons)
  local shown = self.strip_markdown_in_text_mode and stripMarkdown(text, self.para_direction_rtl) or text
  if self:_needsRtlFix() then shown = fixIPABidi(shown) end
  return shown
end

-- A page of the plugin's own goes on at its text's ends: a page key, or a tap
-- on that half of the text, that has nothing left to scroll leads to the page
-- before or after it (KOReader's two widgets answer nothing there)
local function goOnAtTheEnds(widget, page)
  local ways = { onScrollUp = page.prev, onScrollDown = page.next }
  for name, go in pairs(ways) do
    local scroll = widget[name]
    widget[name] = function(w)
      if not scroll(w) then go() end
      return true
    end
  end
end

-- The content widget of the HTML view, one copy: the CSS with the script
-- fonts' rules and the folder MuPDF finds those fonts from (since 1.28 it
-- loads a font a page's style sheet names from the page's resource folder
-- only), the font size, the link handler. `dialog` = the window that shows
-- the widget when that is not this viewer (the minimal popup)
-- `own` = content with a look of its own (an entry of KOReader's dictionary,
-- B895): { css = its stylesheet in place of the window's, folder = its own
-- resource folder (a dictionary's pictures), which MuPDF then reads in place
-- of the fonts' one }
function ChatGPTViewer:_htmlWidget(html_body, width, height, dialog, font_size, own)
  local font_css, font_dir = self:_scriptFontCSS(html_body)
  local spec = {
    html_body = html_body,
    css = getViewerCSS(self.text_align, font_css),
    html_resource_directory = font_dir,
    -- `font_size`: another window's own size for this text (the minimal popup's)
    default_font_size = Screen:scaleBySize(font_size or self.markdown_font_size),
    width = width,
    height = height,
    dialog = dialog or self,
    highlight_text_selection = true,
    html_link_tapped_callback = handleLinkTap,
  }
  local widget
  local page = not dialog and self.full_page or nil
  if page then spec.css = spec.css .. page.css end
  if own then
    spec.css = (own.css or "") .. (font_css or "")
    spec.html_resource_directory = own.folder or font_dir
  end
  -- a caller's own links (a dictionary entry's links to other entries):
  -- handed the link and the HTML widget it is in; what the caller does not
  -- take is a link as in any answer
  if own and own.on_link then
    spec.html_link_tapped_callback = function(link)
      if own.on_link(link, widget and widget.htmlbox_widget) ~= true then handleLinkTap(link) end
    end
  end
  widget = ScrollHtmlWidget:new(spec)
  -- a finger on a word of a line that mixes Arabic and English finds that
  -- word (B821: KOReader's own hit test gives another one there)
  require("koassistant.ui.html_selection").install(widget.htmlbox_widget)
  if page then goOnAtTheEnds(widget, page) end
  if page and page.dress then page.dress(widget.htmlbox_widget) end
  -- (this window's text alone: a popup's holds one answer, and none of them)
  if not dialog and not page and self._own_links and self._own_links:any() then
    self._own_links:dress(widget.htmlbox_widget, function(to) self:_openOwnLink(to) end)
  end
  return widget
end

-- The content widget of the Plain Text view, one copy as well. `dialog` as
-- above; the window's own widget also tells the button row where it scrolled
function ChatGPTViewer:_plainWidget(display_text, width, height, dialog, font_size)
  local scroll_callback
  if not dialog then scroll_callback = self._buttons_scroll_callback end
  -- (a page of the plugin's own follows Font Size in this view too)
  local page = not dialog and self.full_page or nil
  if page then font_size = self.markdown_font_size end
  local face = font_size and Font:getFace("x_smallinfofont", font_size) or self.text_face
  if self.thinking then face = Font:getFace("NotoSans-Italic.ttf", face.orig_size) or face end
  local widget = ScrollTextWidget:new {
    text = display_text,
    -- `font_size`: another window's own size for this text (the minimal
    -- popup's); the view's face at that size
    face = face,
    fgcolor = self.fgcolor,
    line_height = 0.2,  -- Denser than default 0.3 to match markdown view
    width = width,
    height = height,
    dialog = dialog or self,
    alignment = self.alignment,
    justified = self.justified,
    lang = self.lang,
    para_direction_rtl = self.para_direction_rtl,
    auto_para_direction = self.auto_para_direction,
    alignment_strict = self.alignment_strict,
    scroll_callback = scroll_callback,
    highlight_text_selection = true,
  }
  if page then goOnAtTheEnds(widget, page) end
  return widget
end

-- The first block of a document without its top margin. MuPDF gives a block
-- its top margin at the top of the first page and none at the top of any
-- later one, so a frame that pads its content (the minimal popup) had that
-- margin above the text on top of its own padding, on the first page only.
-- Written inline on the block's own tag: MuPDF applies an inline style (the
-- direction pass relies on it already), while a first-child selector was not
-- checked on the older MuPDF versions readers run.
local function flushTop(html)
  return (html:gsub("^(%s*<%a%w*)([^>]-)(/?>)", function(open, attrs, close)
    local styled, n = attrs:gsub('style="', 'style="margin-top:0;', 1)
    if n == 0 then styled = attrs .. ' style="margin-top:0"' end
    return open .. styled .. close
  end, 1))
end
ChatGPTViewer._flushTop = flushTop

--- One answer of this chat the way this window would show it, for a window
--- that is not this viewer (the minimal popup): the HTML view when the window
--- renders Markdown, the plain-text widget otherwise, in this window's font,
--- size, alignment and direction. Nothing of the window's own state is
--- touched (its own pipeline call records where its reply breaks; this one
--- does not). The text starts at the top of its area on every page (no
--- margin above the first block): the frame around it is the other window's.
-- @param opts table|nil font_size = that other window's own size for the text (nil = this window's);
--   html = the text as paragraphs of its caller's own making, shown in the
--   Markdown view in place of `text` read as Markdown (an X-Ray entry's card:
--   its words are data, and an underscore inside a term set half a line in
--   italics). Plain <p> blocks, which get the pipeline's whole-document
--   passes: each block's direction, each script's face. The Plain Text view
--   shows `text`.
function ChatGPTViewer:answerWidget(text, width, height, dialog, opts)
  local font_size = opts and opts.font_size or nil
  if self.render_markdown then
    local html_body
    if opts and opts.html then
      html_body = flushTop((finishHtml(self, opts.html, {})))
    else
      html_body = flushTop(markdownHtml(self, text, { ipa_fix = self:_needsRtlFix() }))
    end
    return self:_htmlWidget(html_body, width, height, dialog, font_size)
  end
  -- a trailing line break would be a blank last line, and count against the fit
  return self:_plainWidget((self:_plainText(text):gsub("%s+$", "")), width, height, dialog, font_size)
end

--- An entry of KOReader's dictionary as KOReader's window draws it, for the
--- minimal popup (B895): the entry's HTML on the stylesheet given (KOReader's
--- for dictionaries, the dictionary's own after it), not through Markdown,
--- with the script fonts this window gives an answer (an Arabic word in a
--- definition gets the Arabic face) and its selection handling (a word held
--- in the entry is this window's). No margin above the first block: the
--- frame around it is the popup's.
-- @param html string the entry's HTML (DictPopup.entryHtml)
-- @param opts { css = the stylesheet, folder = the dictionary's own resource folder or nil,
--               font_size = the popup's size for the text,
--               on_link = function(link, html_widget) -> true when the caller took a tapped link
--               (one that leads to another entry; any other is a link as in any answer) }
function ChatGPTViewer:entryWidget(html, width, height, dialog, opts)
  opts = opts or {}
  local html_body = flushTop(ScriptFonts.markRuns(html, opts.folder ~= nil))
  return self:_htmlWidget(html_body, width, height, dialog, opts.font_size,
    { css = opts.css or "", folder = opts.folder, on_link = opts.on_link })
end

--- An artifact window is about its own book. Its creators build it on the
--- plugin's shared configuration, whose `document_path` can name another
--- book (a chat continued from Chat History wrote its book there, and nothing
--- took it off): Add to Notebook then wrote into that book's notebook, and a
--- held word was looked up in that book's X-Ray. The window takes a copy of
--- the configuration's top level that names its own book; `features` stays
--- the shared table, so settings read live as before.
--- @return table|nil the configuration the window uses
function ChatGPTViewer.ownBookConfiguration(configuration, simple_view, artifact_file)
  if not (simple_view and artifact_file and type(configuration) == "table")
      or configuration.document_path == artifact_file then
    return configuration
  end
  local own = {}
  for k, v in pairs(configuration) do own[k] = v end
  own.document_path = artifact_file
  return own
end

--- The configuration of a window whose caller handed it none: a copy of the
--- reader's settings as they are now (a copy: a window writes its own view
--- into its configuration).
-- @param plugin table|nil the plugin instance
-- @return table|nil { features = ... }, nil when there are no settings to read
function ChatGPTViewer.settingsConfiguration(plugin)
  local stored = plugin and plugin.settings and plugin.settings.readSetting
    and plugin.settings:readSetting("features")
  if type(stored) ~= "table" then return nil end
  local features = {}
  for k, v in pairs(stored) do features[k] = v end
  return { features = features }
end

--- The book a saved result's Open Doc opens: the result's own book, when it
--- is a file on this device and no book is being read (KOReader's reader
--- holds one book at a time). ONE rule for every kind of result: a result of
--- the open book, one looked at while another book is read, and a pin of a
--- general or library chat (its place is a key, no file) have no such button.
-- @param file string|nil the window's _artifact_file
-- @param book_open boolean|nil the caller's own word that a book is open
-- @return string|nil the file to open
function ChatGPTViewer.bookToOpen(file, book_open)
  if book_open or type(file) ~= "string" or file == "" then return nil end
  local ok, ReaderUI = pcall(require, "apps/reader/readerui")
  if ok and type(ReaderUI) == "table" and ReaderUI.instance then return nil end
  if require("libs/libkoreader-lfs").attributes(file, "mode") ~= "file" then return nil end
  return file
end

--- What an export of an AI Wiki entry says of it (the window's
--- `cache_metadata`). Every door to such an entry builds its window with this
--- and with wikiInfo, so an entry has Export and About wherever it is opened.
-- @param name string the entry's term
-- @param book_title string|nil
-- @param book_author string|nil
-- @param entry table|nil the saved entry (its model and time)
-- @return table
function ChatGPTViewer.wikiExport(name, book_title, book_author, entry)
  entry = type(entry) == "table" and entry or {}
  return {
    cache_type = "wiki",
    scope_label = name,
    book_title = book_title,
    book_author = book_author,
    model = entry.model,
    timestamp = entry.timestamp,
  }
end

--- An AI Wiki entry's Info text (About this result…), in the words every
--- saved result's has: model, date, whether reasoning or a search was used.
-- @param plugin table|nil the plugin instance
-- @param entry table|nil the saved entry
-- @return string|nil
function ChatGPTViewer.wikiInfo(plugin, entry)
  if type(entry) ~= "table" or not (plugin and plugin.cacheInfoText) then return nil end
  local text = plugin.cacheInfoText(entry, nil, true)
  return text ~= "" and text or nil
end

-- KOReader's own fields of a new window (InputContainer:_init), which a
-- window built again does not take from the one before
local BASE_FIELDS = { key_events = true, ges_events = true, touch_zone_dg = true,
  _zones = true, _ordered_touch_zones = true }

--- How a saved result's window is built again (a turned screen, Window Size,
--- a changed list of buttons): from the fields its caller made it with, read
--- at the start of init, before the window adds its own. Every kind of saved
--- result gets it, so no caller writes a rebuild of its own; a chat window's
--- is its caller's (`_recreate_func`, dialogs.lua), which also rebinds the chat.
-- @param viewer table the window, at the start of its init
-- @return function(state) shows the new window at the old one's place and view
function ChatGPTViewer.rebuilderOf(viewer)
  local made_with = {}
  for k, v in pairs(viewer) do
    if not BASE_FIELDS[k] then made_with[k] = v end
  end
  return function(state)
    local again = {}
    for k, v in pairs(made_with) do again[k] = v end
    again._initial_place = state and state.place or nil
    if state and state.render_markdown ~= nil then
      again.render_markdown_override = state.render_markdown
    end
    UIManager:show(ChatGPTViewer:new(again))
  end
end

function ChatGPTViewer:init()
  -- A saved result's window can be built again from what it was made with
  -- (rebuilderOf): read first, before this window adds anything of its own
  if self.simple_view and not self._recreate_func then
    self._recreate_func = ChatGPTViewer.rebuilderOf(self)
  end
  if self.default_hold_callback == nil then
    self.default_hold_callback = function() self:holdClose() end
  end
  -- Built again from a window whose newest reply had a page of its own
  -- (captureState; read before the text is laid out, kept for the next time)
  self._reply_page = self._initial_place ~= nil and self._initial_place.reply_page == true
  -- A window handed no configuration (a pinned answer, an AI Wiki entry from
  -- View Artifacts) takes the reader's settings as they are: their text size,
  -- alignment and view, where it used to fall back to the shipped ones
  if self.configuration == nil then
    self.configuration = ChatGPTViewer.settingsConfiguration(self._plugin)
  end
  self.configuration = ChatGPTViewer.ownBookConfiguration(self.configuration, self.simple_view, self._artifact_file)
  -- Window dimensions come from the shared constants, which honor the
  -- "Window Size" setting (standard 95% / expanded near-full). The region is
  -- what we are centred in: expanded mode shrinks it to keep the status bar
  -- clear, so even the dynamically-sized views below never sit over the footer.
  self.align = "center"
  -- The view flags arrive in the constructor, or (a rotation's recreate) only in
  -- configuration.features, which the block further down reads after the
  -- geometry: read them here too, or a recreated compact popup opens full size.
  local view_features = not self.full_page and self.configuration and self.configuration.features
  if view_features and view_features.compact_view then self.compact_view = true end
  if view_features and view_features.dictionary_view then self.dictionary_view = true end
  -- compact_view is deliberately excluded from the expanded setting, region
  -- included: its dismiss gesture is the tap outside, which needs a real outside.
  self.region = Geom:new(UIConstants.CHAT_REGION({ compact = self.compact_view }))
  if self.full_page then
    self.region = Geom:new { x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.width, self.height = self.region.w, self.region.h
    self.covers_fullscreen = true  -- (KOReader then draws nothing under it)
  end
  self.width = self.width or UIConstants.CHAT_WIDTH({ compact = self.compact_view })

  -- Height calculation depends on view mode:
  -- - compact_view: the fixed compact height, grown to fit a longer text (80% cap)
  -- - translate_view / simple_view: fitted to the text, up to the full height
  -- - standard: full Wikipedia-style height
  -- The fitted heights are settled by the content build (_fitContent), which
  -- measures the text laid out; this sets the size it starts from.
  if self.compact_view then
    -- Never smaller than the fixed height, so short lookups keep one familiar
    -- size, and never to the screen edges: the tap outside is how a compact
    -- popup closes
    if not self.height then
      self.height = UIConstants.COMPACT_DIALOG_HEIGHT()
      self._fit_height = { floor = self.height, ceil = math.floor(Screen:getHeight() * 0.8), from_floor = true }
    end
  elseif self.dictionary_view then
    self.height = self.height or UIConstants.CHAT_HEIGHT()
  elseif self.simple_view or self.translate_view or (self.configuration and self.configuration.features and self.configuration.features.translate_view) then
    -- Fitted to the text like Wikipedia's window, up to the full height
    if not self.height then
      self.height = UIConstants.CHAT_HEIGHT()
      self._fit_height = { floor = Screen:scaleBySize(250), ceil = self.height }
    end
  else
    self.height = self.height or UIConstants.CHAT_HEIGHT()
  end

  self._find_next = false
  self._find_next_button = false
  self._old_virtual_line_num = 1

  if Device:hasKeys() then
    self.key_events.Close = { { Device.input.group.Back } }
    if self.full_page then self:_fullPageKeys() end
  end

  if Device:isTouchDevice() then
    local range = Geom:new {
      x = 0, y = 0,
      w = Screen:getWidth(),
      h = Screen:getHeight(),
    }
    self.ges_events = {
      TapClose = {
        GestureRange:new {
          ges = "tap",
          range = range,
        },
      },
      Swipe = {
        GestureRange:new {
          ges = "swipe",
          range = range,
        },
      },
      MultiSwipe = {
        GestureRange:new {
          ges = "multiswipe",
          range = range,
        },
      },
      -- Allow selection of one or more words (see textboxwidget.lua):
      HoldStartText = {
        GestureRange:new {
          ges = "hold",
          range = range,
        },
      },
      HoldPanText = {
        GestureRange:new {
          ges = "hold_pan",
          range = range,
          rate = Screen.low_pan_rate and 5.0 or 30.0,
        },
      },
      HoldReleaseText = {
        GestureRange:new {
          ges = "hold_release",
          range = range,
        },
        -- callback function when HoldReleaseText is handled as args
        args = function(text, hold_duration, start_idx, end_idx, to_source_index_func)
          self:handleTextSelection(text, hold_duration, start_idx, end_idx, to_source_index_func)
        end
      },
      -- These will be forwarded to MovableContainer after some checks
      ForwardingTouch = { GestureRange:new { ges = "touch", range = range, }, },
      ForwardingPan = { GestureRange:new { ges = "pan", range = range, }, },
      ForwardingPanRelease = { GestureRange:new { ges = "pan_release", range = range, }, },
    }
  end

  local titlebar = TitleBar:new {
    width = self.width,
    align = "left",
    with_bottom_line = true,
    title = self.title,
    title_face = self.title_face,
    title_multilines = self.title_multilines,
    title_shrink_font_to_fit = self.title_shrink_font_to_fit,
    close_callback = function() self:onClose() end,
    -- A long press on X is the one-gesture way back to the page (holdClose)
    close_hold_callback = function() self:holdClose() end,
    show_parent = self,
    left_icon = "appbar.settings",
    left_icon_tap_callback = function()
      self:showViewerSettings()
    end,
  }
  self._titlebar = titlebar

  -- Scroll buttons stay always enabled - simpler and more reliable than
  -- tracking state across widget recreation (MD/Text mode toggle).
  -- No-op callback kept for compatibility with ScrollTextWidget.
  self._buttons_scroll_callback = function() end

  -- buttons - organize into multiple rows for better layout
  local enable_emoji = self.configuration and self.configuration.features
                       and self.configuration.features.enable_emoji_icons ~= false
  -- First row: Main actions
  -- Row 1 = actions on the response (2026-07 layout pass). Save moved to row 2,
  -- Tag to the end of row 1, the web toggle removed (it lives in the reply chip row).
  local first_row = {
    {
      text = _("Reply"),
      id = "ask_another_question",
      callback = function()
        self:askAnotherQuestion()
      end,
    },
    {
      text = _("Copy"),
      id = "copy_chat",
      callback = function()
        self:copyChat()
      end,
      hold_callback = function()
        self:copyChat(true)
      end,
    },
    {
      text = _("Save to Note"),
      id = "save_to_note",
      enabled = self.selection_data ~= nil,
      callback = function()
        self:saveToNote()
      end,
      hold_callback = function()
        -- Long-press: pick the note's content for this save, or edit it first
        self:saveToNote(true)
      end,
    },
    {
      text = _("Notebook"),
      id = "save_to_notebook",
      -- `and true or false`: Button treats enabled = nil as its DEFAULT TRUE,
      -- so a nil document_path (general chats) left this tappable and the tap
      -- answered with the "single-book chats only" error popup — the gate must
      -- gray it out instead. The sentinel paths (library/general stores)
      -- already evaluated false and grayed correctly.
      enabled = (self.configuration and self.configuration.document_path
                and self.configuration.document_path ~= "__GENERAL_CHATS__"
                and self.configuration.document_path ~= "__LIBRARY_CHATS__")
                and true or false,
      callback = function()
        self:showNotebookPopup()
      end,
      -- Long-press opens the same popup as tap (some users hold buttons by habit).
      hold_callback = function()
        self:showNotebookPopup()
      end,
    },
  }

  -- Save/Autosaved chat button -- moved to row 2 in the 2026-07 layout pass
  -- (row 1 = response actions; row 2 = chat state + display + nav).
  local save_chat_button = {
    -- "Autosaved" while auto-save keeps this chat, "Saved" after a save by
    -- hand; greyed in both cases, on the row and as a row of More…
    text_func = function()
      return (self:_saveButtonState())
    end,
    enabled_func = function()
      return select(2, self:_saveButtonState())
    end,
    id = "save_chat",
    callback = function()
      if self.save_callback then
        self.save_callback()
      else
        local Notification = require("koassistant.ui.notice")
        UIManager:show(Notification:new{
          text = _("Save function not available"),
          timeout = 2,
        })
      end
    end,
    hold_callback = self.default_hold_callback,
  }

  -- Pin / Star button (end of first row)
  table.insert(first_row, {
    text = enable_emoji
      and Constants.getEmojiText("\u{1F4CC}", "", true) .. "/ " .. Constants.getEmojiText("\u{2B50}", "", true)
      or (_("Pin") .. " / \u{2605}"),
    id = "pin_star",
    callback = function()
      self:showPinStarDialog()
    end,
    hold_callback = function()
      holdNotice(_("Pin as artifact or star this conversation"))
    end,
  })
  -- Tag button -- moved to the end of row 1 in the 2026-07 layout pass.
  table.insert(first_row, {
    text = Constants.getEmojiText("🏷️", "#", enable_emoji),
    id = "tag_chat",
    callback = function()
      if self.tag_callback then
        self.tag_callback()
      else
        UIManager:show(Notification:new{
          text = _("Tag function not available"),
          timeout = 2,
        })
      end
    end,
    hold_callback = function()
      holdNotice(_("Add or manage tags for this chat"))
    end,
  })

  local default_buttons = {
    first_row,
    -- Second row: chat state + display + navigation (2026-07 layout pass)
    {
      save_chat_button,
      {
        text_func = function()
          return self.render_markdown and "MD ON" or "TXT ON"
        end,
        id = "toggle_markdown",
        callback = function()
          self:toggleMarkdown()
        end,
        -- Long-press the MD/TXT toggle for quick display settings (slice (e) note E)
        hold_callback = function()
          self:showRenderingQuickSettings()
        end,
      },
      {
        text_func = function()
          return self.hide_highlighted_text and _("Show Highlighted Text") or _("Hide Highlighted Text")
        end,
        id = "toggle_highlight",
        enabled_func = function()
          -- Only enable when there's highlighted text to show/hide
          return self.original_highlighted_text and self.original_highlighted_text ~= ""
        end,
        callback = function()
          self:toggleHighlightVisibility()
        end,
        -- Long-press: global quote-display defaults (recon 2g; the MD/TXT
        -- hold precedent — tap stays per-chat)
        hold_callback = function()
          self:showQuoteQuickSettings()
        end,
      },
      {
        text = "⇱",
        id = "top",
        koa_sign = true,
        callback = function() self:scrollToEdge(false) end,
        hold_callback = self.default_hold_callback,
        allow_hold_when_disabled = true,
      },
      {
        text = "⇲",
        id = "bottom",
        koa_sign = true,
        callback = function() self:scrollToEdge(true) end,
        hold_callback = self.default_hold_callback,
        allow_hold_when_disabled = true,
      },
      {
        text = _("Close"),
        id = "close",
        callback = function()
          self:onClose()
        end,
        hold_callback = self.default_hold_callback,
      },
    },
  }
  -- Use passed configuration, or load from disk as fallback
  -- This must happen BEFORE button table creation so text_func can use the values
  if not self.configuration then
    self.configuration = {}
    local ok, loaded_config = pcall(dofile, require("datastorage"):getSettingsDir() .. "/koassistant.koplugin/configuration.lua")
    if ok and loaded_config then
      self.configuration = loaded_config
    end
  end

  -- Per-chat mode override (reply/rotation/expand chains) BEATS the config
  -- value: config.features aliases settings state that updateConfigFromSettings
  -- re-merges from disk mid-chat, so per-chat mode must never depend on it —
  -- that alias was the "toggle reverts on reply" device bug (2026-08-12).
  if self.render_markdown_override ~= nil then
    self.render_markdown = self.render_markdown_override
    logger.dbg("KOAssistant: viewer init — per-chat mode override:",
      self.render_markdown and "markdown" or "plain text")
  elseif self.configuration.features and self.configuration.features.render_markdown ~= nil then
    self.render_markdown = self.configuration.features.render_markdown
  end
  if self.configuration.features and self.configuration.features.render_math == false then
    self.render_math = false
  end
  if self.configuration.features and self.configuration.features.strip_markdown_in_text_mode ~= nil then
    self.strip_markdown_in_text_mode = self.configuration.features.strip_markdown_in_text_mode
  end
  if self.configuration.features and self.configuration.features.markdown_font_size then
    self.markdown_font_size = self.configuration.features.markdown_font_size
  end
  if self.configuration.features and self.configuration.features.text_align then
    self.text_align = self.configuration.features.text_align
  end
  -- Alignment drives the plain-text path too (recon 2g): "justify" keeps the
  -- justified TextBoxWidget, everything else start-aligns (non-strict "left"
  -- is BiDi-logical, so RTL paragraphs right-align)
  self.justified = self.text_align == "justify"
  if self.configuration.features and self.configuration.features.show_debug_in_chat ~= nil then
    self.show_debug_in_chat = self.configuration.features.show_debug_in_chat
  end

  -- Reading-position carry consumption (INIT-time, round 15b): the markdown
  -- build below needs the anchor for its page-break injection, so onShow is
  -- too late to consume. A FRESH slot from a just-finished paused stream
  -- becomes this viewer's carry anchor; stale slots (a stream that completed
  -- into a non-chat surface, e.g. the X-Ray browser) are dropped unused.
  do
    local ok_sh, SH = pcall(require, "koassistant.request.stream_handler")
    local pending = ok_sh and SH.pending_read_position or nil
    if pending then
      SH.pending_read_position = nil
      if type(pending.snippet) == "string" and os.time() - (pending.ts or 0) <= 15 and not self.full_page then
        self._stream_carry_anchor = extractCarryAnchor(pending.snippet)
        self._stream_carry_occurrence = pending.occurrence
        logger.dbg("KOAssistant: stream carry anchor:",
          self._stream_carry_anchor or "none (no usable text in snippet)",
          "occurrence:", pending.occurrence or 1)
      else
        logger.dbg("KOAssistant: stream carry — stale slot dropped")
      end
    end
  end

  -- Initialize hide_highlighted_text based on settings and text length
  -- This determines initial button state (Show or Hide Highlighted Text)
  -- Must happen BEFORE button table creation so text_func sees correct value
  -- Simple view has its own info header that should always be visible (no quote toggle)
  -- (a page of the plugin's own is none of these kinds of window)
  if self.configuration.features and not self.full_page then
    if not self.simple_view then
      local highlight_text = self.original_highlighted_text or ""
      local threshold = self.configuration.features.long_highlight_threshold or 280
      self.hide_highlighted_text = self.configuration.features.hide_highlighted_text or
        (self.configuration.features.hide_long_highlights ~= false
          and require("koassistant.request.scope_resolver").utf8Len(highlight_text) > threshold)
    end
    -- Compact view settings (used by dictionary bypass and popup actions)
    if self.configuration.features.compact_view then
      self.compact_view = true
    end
    if self.configuration.features.dictionary_view then
      self.dictionary_view = true
    end
    if self.configuration.features.minimal_buttons then
      self.minimal_buttons = true
    end
    if self.configuration.features.translate_view then
      self.translate_view = true
    end
    if self.configuration.features.translate_hide_quote then
      self.translate_hide_quote = true
    end
    -- Dictionary windows (compact and full-size): Plain Text when the reader
    -- asked for it, and the plain-text widget's direction from the dictionary
    -- language. The Markdown view needs no switch: every block is laid out
    -- in its own direction and every script drawn in its own face (B621).
    if self.compact_view or self.dictionary_view then
      if ChatGPTViewer.dictionaryPlainText(self.configuration.features, self) then
        self.render_markdown = false
      end
      if Languages.isRTL(self.configuration.features.dictionary_language) then
        self.para_direction_rtl = true
        self.auto_para_direction = false  -- Override auto-detection with explicit RTL
      end
    end
    -- Translate window: the plain-text widget's direction from the translation language
    if self.translate_view and Languages.isRTL(self.configuration.features.translation_language) then
      self.para_direction_rtl = true
      self.auto_para_direction = false  -- Override auto-detection with explicit RTL
    end
  end

  -- Minimal buttons for the dictionary windows (compact and full-size)
  -- Row 1: MD/Text, Copy, Wiki, +Vocab
  -- Row 2: → Chat, Lang, Ctx, Close
  local minimal_button_row1 = {}
  local minimal_button_row2 = {}

  -- Row 1: MD/Text toggle
  table.insert(minimal_button_row1, {
    text_func = function()
      return self.render_markdown and "MD ON" or "TXT ON"
    end,
    id = "toggle_markdown",
    callback = function()
      self:toggleMarkdown()
    end,
    -- Same hold as every other MD/TXT button: quick display settings
    -- (incl. the global view-mode default)
    hold_callback = function()
      self:showRenderingQuickSettings()
    end,
  })

  -- Row 1: Copy button (uses dictionary_copy_content setting)
  table.insert(minimal_button_row1, {
    text = _("Copy"),
    id = "copy_chat",
    callback = function()
      self:copyChat()
    end,
    hold_callback = function()
      self:copyChat(true)
    end,
  })

  -- Row 1: +Note button (save to KOReader highlight note)
  table.insert(minimal_button_row1, {
    text = _("+Note"),
    id = "save_to_note",
    enabled = self.selection_data ~= nil,
    callback = function()
      self:saveToNote()
    end,
    -- Long-press: pick the note's content, or edit it first (as Save to Note's)
    hold_callback = function()
      self:saveToNote(true)
    end,
  })

  -- Row 1: Wiki button
  table.insert(minimal_button_row1, {
    text = _("Wiki"),
    id = "lookup_wikipedia",
    callback = function()
      local word = self:aboutWord()
      if word and word ~= "" then
        local ReaderUI = require("apps/reader/readerui")
        local reader_ui = ReaderUI.instance
        if reader_ui and reader_ui.wikipedia then
          reader_ui.wikipedia:onLookupWikipedia(word, true, nil, false, nil)
        else
          UIManager:show(Notification:new{
            text = _("Wikipedia not available"),
            timeout = 2,
          })
        end
      else
        UIManager:show(Notification:new{
          text = _("No word to look up"),
          timeout = 2,
        })
      end
    end,
    hold_callback = function()
      holdNotice(_("Look up word in Wikipedia"))
    end,
  })

  -- Row 1: Vocab builder button
  local vocab_auto_added = self.configuration and self.configuration.features and
    self.configuration.features.vocab_word_auto_added
  if vocab_auto_added or self._vocab_word_added then
    table.insert(minimal_button_row1, {
      text = _("Added"),
      id = "vocab_added",
      enabled = false,
      hold_callback = function()
        holdNotice(_("Word added to vocabulary builder"))
      end,
    })
  else
    table.insert(minimal_button_row1, {
      text = _("+Vocab"),
      id = "vocab_add",
      enabled = self:aboutWord() ~= nil,
      callback = function()
        local added, word = self:addToVocabulary()
        if added then
          UIManager:show(Notification:new{
            text = T(_("Added '%1' to vocabulary"), word),
            timeout = 2,
          })
          local button = self.button_table and self.button_table.button_by_id and self.button_table.button_by_id["vocab_add"]
          if button then
            require("koassistant.ui.window_buttons").relabel(self.button_table, "vocab_add", _("Added"))
            button:disable()
            UIManager:setDirty(self, function()
              return "ui", button.dimen
            end)
          end
        elseif word == "unavailable" then
          UIManager:show(Notification:new{
            text = _("Vocabulary builder not available"),
            timeout = 2,
          })
        end
      end,
      hold_callback = function()
        holdNotice(_("Add word to vocabulary builder"))
      end,
    })
  end

  -- Row 2: → Chat opens the full chat viewer, from both dictionary windows (the
  -- compact popup grows to fit its answer, so a full-size dictionary window
  -- between the two added little; it stays a per-action view mode)
  table.insert(minimal_button_row2, {
    text = _("→ Chat"),
    id = "expand_view",
    callback = function()
      self:expandToFullView()
    end,
    hold_callback = function()
      holdNotice(_("Open full chat with all options"))
    end,
  })

  -- Row 2: Language button (re-run with different dictionary language)
  local rerun_features = self.configuration and self.configuration.features
  local has_rerun = self.configuration and self.configuration._rerun_action
  table.insert(minimal_button_row2, {
    text = _("Language"),
    id = "change_language",
    enabled = has_rerun and true or false,
    callback = function()
      self:chooseRunLanguage(function(features, lang) features.dictionary_language = lang end)
    end,
    hold_callback = function()
      holdNotice(_("Re-run with a different dictionary language"))
    end,
  })

  -- Row 2: Context toggle button (re-run with context ON/OFF)
  -- Disable entirely for non-reader lookups (ChatGPT viewer, nested dictionary)
  -- where book page context would be irrelevant
  -- (nor is there anything to switch for an action that gets none)
  local no_context_available = rerun_features and rerun_features._no_context_available
    or has_rerun and not require("koassistant.prompts.actions").takesWordContext(has_rerun)
  local has_context = not no_context_available and rerun_features and
    rerun_features.dictionary_context_mode ~= "none" and
    rerun_features.dictionary_context and
    rerun_features.dictionary_context ~= ""
  table.insert(minimal_button_row2, {
    text = has_context and _("Ctx: ON") or _("Ctx: OFF"),
    id = "toggle_context",
    enabled = has_rerun and not no_context_available or false,
    callback = function()
      if not has_rerun then return end
      -- Build new config copy with toggled context
      -- Exclude _rerun_* keys (complex objects that can't be deep-copied)
      local new_config = {}
      for k, v in pairs(self.configuration) do
        if type(k) ~= "string" or not k:match("^_rerun_") then
          new_config[k] = v
        end
      end
      new_config.features = {}
      for k, v in pairs(self.configuration.features) do
        new_config.features[k] = v
      end
      if has_context then
        -- Turn OFF: clear context
        new_config.features.dictionary_context_mode = "none"
        new_config.features.dictionary_context = ""
      else
        -- Turn ON: restore context mode (use user's setting or default to sentence)
        local user_mode = rerun_features._original_context_mode or "sentence"
        new_config.features.dictionary_context_mode = user_mode
        -- Use stored original context if available (selection is gone by now)
        if rerun_features._original_context and rerun_features._original_context ~= "" then
          new_config.features.dictionary_context = rerun_features._original_context
        else
          -- No stored context available, let extraction try again
          new_config.features.dictionary_context = nil
        end
      end
      -- The user's explicit toggle must survive the re-run: without this marker,
      -- handlePredefinedPrompt re-resolves per-book > global and a per-book
      -- dictionary-context override would silently undo a "Ctx: OFF" pick.
      new_config.features._dictionary_context_explicit = true
      -- Close viewer and re-execute
      UIManager:close(self)
      local Dialogs = require("koassistant.ui.dialogs")
      Dialogs.executeDirectAction(
        self.configuration._rerun_ui, self.configuration._rerun_action,
        self.original_highlighted_text, new_config, self.configuration._rerun_plugin,
        -- Same action again: its run option (B345) stays with the window
        self.configuration._rerun_run_variant
          and { run_variant = self.configuration._rerun_run_variant } or nil
      )
    end,
    hold_callback = function()
      holdNotice(has_context and _("Re-run without surrounding context") or _("Re-run with surrounding context"))
    end,
  })

  -- Row 2: Action switcher button (re-run with different dictionary action)
  -- Get current action and other dictionary popup actions
  local current_action = self.configuration and self.configuration._rerun_action
  local current_action_text = current_action and current_action.text or "?"
  local other_actions = {}
  if has_rerun and self.configuration._rerun_plugin then
    local action_service = self.configuration._rerun_plugin.action_service
    if action_service then
      local all_dict_actions = action_service:getDictionaryPopupActionObjects(true)
      for _i, action in ipairs(all_dict_actions) do
        if (not current_action or action.id ~= current_action.id)
            and not action.exclude_from_compact then
          table.insert(other_actions, action)
        end
      end
    end
  end

  -- KOReader's own dictionary for the same word, one row under the actions
  -- (the reader's installed dictionaries, whatever the bypass is set to)
  local native_row = ChatGPTViewer.nativeDictionaryRow(self:aboutWord(),
    self.configuration and self.configuration.features,
    self._ui or (self.configuration and self.configuration._rerun_ui), self:notePassage())

  table.insert(minimal_button_row2, {
    text = current_action_text,
    id = "switch_action",
    -- an explicit boolean: a nil would leak enabled = nil = Button's default
    -- TRUE (dead-looking-but-tappable; the callback just returned)
    enabled = (has_rerun and #other_actions > 0 or native_row ~= nil) and true or false,
    callback = function()
      local can_switch = has_rerun and #other_actions > 0
      if not can_switch and not native_row then return end

      -- Helper to switch to a different action
      local function switchToAction(action)
        -- Build new config copy
        local new_config = {}
        for k, v in pairs(self.configuration) do
          if type(k) ~= "string" or not k:match("^_rerun_") then
            new_config[k] = v
          end
        end
        new_config.features = {}
        for k, v in pairs(self.configuration.features) do
          new_config.features[k] = v
        end
        -- Close viewer and execute new action
        UIManager:close(self)
        local Dialogs = require("koassistant.ui.dialogs")
        Dialogs.executeDirectAction(
          self.configuration._rerun_ui, action,
          self.original_highlighted_text, new_config, self.configuration._rerun_plugin
        )
      end

      -- If only one other action and no other row, switch directly
      if can_switch and #other_actions == 1 and not native_row then
        switchToAction(other_actions[1])
        return
      end

      -- The other actions, then KOReader's dictionary under a double line;
      -- the list hangs from this button
      local action_dialog
      local action_buttons = {}
      if can_switch then
        for _i, action in ipairs(other_actions) do
          table.insert(action_buttons, {{
            text = action.text,
            align = "left",
            callback = function()
              UIManager:close(action_dialog)
              switchToAction(action)
            end,
          }})
        end
      end
      if native_row then
        if #action_buttons > 0 then table.insert(action_buttons, {}) end
        table.insert(action_buttons, {{
          text = native_row.text,
          align = "left",
          callback = function()
            -- this window stays: KOReader's opens over it
            UIManager:close(action_dialog)
            native_row.callback()
          end,
        }})
      end
      action_dialog = ButtonDialog:new{
        buttons = action_buttons,
        shrink_unneeded_width = true,
        anchor = self:_anchorToButton("switch_action"),
      }
      UIManager:show(action_dialog)
    end,
    hold_callback = function()
      holdNotice((has_rerun and #other_actions > 0)
        and _("Switch to a different dictionary action")
        or (native_row and _("Open KOReader's dictionary for this word")
          or _("No other dictionary actions available")))
    end,
  })

  -- Row 2: Close button
  table.insert(minimal_button_row2, {
    text = _("Close"),
    callback = function()
      self:onClose()
    end,
    hold_callback = self.default_hold_callback,
  })

  -- The translate window's own buttons: Copy (a translation has a copy setting
  -- of its own), the way on, Show Original, Language. Every other button it
  -- has is the chat window's (below, where the window picks its rows), and
  -- which stand on the row is the reader's (window_buttons.lua, the list
  -- "translate"; B744).
  local translate_buttons = {}

  -- Translate: Copy button
  table.insert(translate_buttons, {
    text = _("Copy"),
    id = "copy_chat",
    callback = function()
      self:copyChat()
    end,
    hold_callback = function()
      self:copyChat(true)
    end,
  })

  -- Translate: Open full chat button. After a machine translation
  -- (B785) no model has seen this text and there is no chat to go on with: a
  -- reply typed there would hand the text to the AI provider unasked. The
  -- button is the door to the model instead, through Translate's own run
  -- (the same id: one place on the reader's list).
  if self:isMachineTranslation() then
    table.insert(translate_buttons, {
      text = _("With AI"),
      id = "expand_view",
      enabled = self.configuration._rerun_action ~= nil,
      callback = function()
        self:translateAgainWithAI()
      end,
      hold_callback = function()
        holdNotice(_("Translate this again with your AI model"))
      end,
    })
  else
    table.insert(translate_buttons, {
      text = _("→ Chat"),
      id = "expand_view",
      callback = function()
        self:expandToFullView()
      end,
      hold_callback = function()
        holdNotice(_("Open full chat with all options"))
      end,
    })
  end

  -- Translate: Toggle Quote button
  -- ~= nil first: `X and X ~= ""` yields NIL (not false) when X is nil, and
  -- Button treats enabled = nil as its default TRUE
  local has_original = self.original_highlighted_text ~= nil and self.original_highlighted_text ~= ""
  table.insert(translate_buttons, {
    text_func = function()
      return self.translate_hide_quote and _("Show Original") or _("Hide Original")
    end,
    id = "toggle_quote",
    enabled = has_original,
    callback = function()
      self:toggleTranslateQuoteVisibility()
    end,
    hold_callback = function()
      holdNotice(self.translate_hide_quote and _("Show the original text") or _("Hide the original text"))
    end,
  })

  -- Translate: Language button (re-run with different translation language)
  local translate_has_rerun = self.configuration and self.configuration._rerun_action
  table.insert(translate_buttons, {
    text = _("Language"),
    id = "change_language",
    enabled = translate_has_rerun and true or false,
    callback = function()
      self:chooseRunLanguage(function(features, lang)
        features.translation_language = lang
        -- (the "use primary" switch off, or the pick would not be read)
        features.translation_use_primary = false
      end)
    end,
    hold_callback = function()
      holdNotice(_("Re-run translation in another language"))
    end,
  })

  -- A saved result's window (simple_view): every button this kind of result
  -- has, each with its id. Which of them stand on the row and in which order
  -- is the reader's (window_buttons.lua, the list "result"; B744); the rest
  -- are rows of More…. The two tables are only how the buttons are gathered.
  local simple_view_row1 = {
    {
      text = _("Copy"),
      id = "copy_cache",
      callback = function()
        local copy_text
        if self.cache_metadata then
          -- Include metadata header like file export
          -- Use _cache_content (original text without info header) to avoid duplicating metadata
          local Export = require("koassistant.chat.export")
          copy_text = Export.formatCacheContent(self._cache_content or self.text, self.cache_metadata, "markdown")
        else
          copy_text = self.text
        end
        Device.input.setClipboardText(copy_text)
        UIManager:show(Notification:new{
          text = _("Copied to clipboard"),
          timeout = 2,
        })
      end,
      hold_callback = self.default_hold_callback,
    },
  }

  -- Artifacts button (cross-navigate to other cached artifacts for the same book)
  if self._artifact_file then
    local ActionCache = require("koassistant.artifacts.action_cache")
    local open_doc = self._plugin and self._plugin.ui and self._plugin.ui.document or nil
    local other_artifacts = ActionCache.getAvailableArtifactsWithPinned(self._artifact_file, self._artifact_key, open_doc)
    if #other_artifacts > 0 then
      table.insert(simple_view_row1, {
        text = _("Artifacts"),
        id = "artifacts",
        callback = function()
          local ButtonDialog = require("ui/widget/buttondialog")
          local art_buttons = {}
          for _idx, art in ipairs(other_artifacts) do
            local captured = art
            local label = require("koassistant.artifacts.artifact_browser").rowLabel(captured)
            table.insert(art_buttons, {{
              text = label,
              callback = function()
                -- The shared opener (B490): this popup closes when an
                -- artifact opens (a group's popup stacks until a pick); the
                -- viewer closes for another artifact window or X-Ray browser,
                -- while the gallery and the versions list open on top of it
                -- (an install from the list replaces what it renders, so that
                -- retires it, round 26)
                local viewer_self = self
                require("koassistant.artifacts.artifact_browser").openRow(captured, {
                  plugin = self._plugin, file = self._artifact_file,
                  title = self._artifact_book_title, author = self._artifact_book_author,
                  before_open = function(dest)
                    UIManager:close(viewer_self._artifacts_dialog)
                    if dest == "viewer" or dest == "xray" then viewer_self:onClose() end
                  end,
                  close_browser = function() viewer_self:onClose() end,
                })
              end,
            }})
          end
          table.insert(art_buttons, {{
            text = require("koassistant.books.book_page").entryLabel(),
            callback = function()
              UIManager:close(self._artifacts_dialog)
              self:onClose()
              if self._plugin then
                require("koassistant.books.book_page").show({
                  file = self._artifact_file,
                  plugin = self._plugin,
                  ui = self._plugin.ui,
                  title = self._artifact_book_title,
                  author = self._artifact_book_author,
                  enable_emoji = self.configuration and self.configuration.features
                      and self.configuration.features.enable_emoji_icons ~= false,
                })
              end
            end,
          }})
          table.insert(art_buttons, {{
            text = _("Cancel"),
            callback = function() UIManager:close(self._artifacts_dialog) end,
          }})
          self._artifacts_dialog = ButtonDialog:new{
            title = _("Other Artifacts"),
            buttons = art_buttons,
          }
          UIManager:show(self._artifacts_dialog)
        end,
        hold_callback = self.default_hold_callback,
      })
    end
  end

  -- Book group button (item 46): one popup listing the group's members —
  -- tap a member to open their View-artifacts selector. This viewer stays
  -- open underneath, so closing the member's artifact returns here.
  if self.group_open then
    table.insert(simple_view_row1, {
      text = "\u{2192} " .. _("Group"),
      id = "group_hub",
      callback = self.group_open,
      hold_callback = self.default_hold_callback,
    })
  end

  -- Export button (if cache_metadata or on_export callback is provided)
  if self.cache_metadata or self.on_export then
    table.insert(simple_view_row1, {
      text = _("Export"),
      id = "export_cache",
      callback = function()
        self:exportResult()
      end,
      hold_callback = function()
        self:exportResult(true)
      end,
    })
  end

  -- Open Doc: the result's own book, where there is one to open (bookToOpen)
  local book_to_open = ChatGPTViewer.bookToOpen(self._artifact_file, self._book_open)
  if book_to_open then
    table.insert(simple_view_row1, {
      text = _("Open Doc"),
      id = "open_book",
      callback = function()
        self:onClose()
        local ReaderUI = require("apps/reader/readerui")
        ReaderUI:showReader(book_to_open)
      end,
      hold_callback = self.default_hold_callback,
    })
  end

  -- Navigation buttons
  table.insert(simple_view_row1, {
    text = "⇱",
    id = "top",
    koa_sign = true,
    callback = function() self:scrollToEdge(false) end,
    hold_callback = self.default_hold_callback,
  })
  table.insert(simple_view_row1, {
    text = "⇲",
    id = "bottom",
    koa_sign = true,
    callback = function() self:scrollToEdge(true) end,
    hold_callback = self.default_hold_callback,
  })

  -- Build second row based on whether callbacks are provided
  local simple_view_row2 = {}

  -- → Chat button: launch a new chat about this artifact
  if self.on_launch_chat then
    table.insert(simple_view_row2, {
      text = _("→ Chat"),
      id = "launch_chat",
      callback = function()
        local artifact_viewer = self
        local artifact_emoji = self.configuration and self.configuration.features
          and self.configuration.features.enable_emoji_icons ~= false
        local chat_input
        -- The first message starts the chat; a pick from Send's long-press
        -- (B345 step 3) rides it and the chat's replies
        local function launch(run_variant)
          local input_text = chat_input:getInputText()
          if not (input_text and input_text ~= "") then
            UIManager:close(chat_input)
            return
          end
          -- Nothing closes before the chat's question about what this result
          -- was built from is answered (B839): it is asked over this box, a
          -- Cancel or a refusal leaves the typed words and the window as they
          -- are, and a yes closes both and sends
          chat_input:onCloseKeyboard()
          artifact_viewer.on_launch_chat(input_text, run_variant, {
            proceed = function()
              UIManager:close(chat_input)
              artifact_viewer:onClose()
            end,
            cancelled = function()
              chat_input:onShowKeyboard()
            end,
          })
        end
        chat_input = InputDialog:new{
          title = self.launch_chat_title or _("Chat about this artifact"),
          -- The gear (B806): your model, switched as in the main input
          -- dialog (the chat does not exist yet), and Quick Settings
          title_bar_left_icon = (artifact_viewer._plugin and artifact_viewer._plugin.settings)
            and "appbar.settings" or nil,
          title_bar_left_icon_tap_callback = function()
            chat_input:onCloseKeyboard()
            local gear_menu
            gear_menu = ButtonDialog:new{
              buttons = require("koassistant.ui.model_switch").gearRows(artifact_viewer._plugin, {
                close = function() UIManager:close(gear_menu) end,
              }),
              shrink_unneeded_width = true,
              anchor = function()
                return chat_input.title_bar.left_button.image.dimen, true
              end,
            }
            UIManager:show(gear_menu)
          end,
          input = "",
          input_type = "text",
          input_hint = _("What would you like to discuss?"),
          allow_newline = true,
          input_multiline = true,
          -- ~6 lines, scaled by screen size for cross-device consistency.
          -- (Was a raw 380px; text_widget_width/height were no-ops InputDialog ignores.)
          text_height = Screen:scaleBySize(160),
          -- No explicit width: InputDialog default (80% of the short side), like
          -- the main chat input — full-screen width touched the screen edges.
          buttons = require("koassistant.ui.window_buttons").overKeyboard({{
            {
              text = _("Cancel"),
              id = "close",
              font_bold = false,
              callback = function()
                UIManager:close(chat_input)
              end,
            },
            {
              text = artifact_emoji and (_("Send") .. " ➤") or _("Send"),
              is_enter_default = true,
              font_bold = false,
              callback = function() launch(nil) end,
              hold_callback = function()
                local typed = chat_input:getInputText()
                require("koassistant.ui.action_hold").showSend(artifact_viewer._plugin, {
                  run = typed and typed ~= "" and function(variant) launch(variant) end or nil,
                })
              end,
            },
          }}, function() return chat_input end),
        }
        -- Non-bold title
        chat_input.title_bar.title_face = Font:getFace("smallinfofont")
        chat_input.title_bar:init()
        -- Lighter input field border
        chat_input._input_widget._frame_textwidget.color = Blitbuffer.COLOR_GRAY
        UIManager:show(chat_input)
        chat_input:onShowKeyboard()
      end,
      hold_callback = function()
        holdNotice(self.launch_chat_hold_hint or _("Start a new chat about this artifact"))
      end,
    })
  end

  -- MD/TXT toggle
  table.insert(simple_view_row2, {
    text_func = function()
      return self.render_markdown and "MD ON" or "TXT ON"
    end,
    id = "toggle_markdown",
    callback = function()
      self:toggleMarkdown()
    end,
    -- Long-press for quick display settings (slice (e) note E)
    hold_callback = function()
      self:showRenderingQuickSettings()
    end,
  })
  -- Info button (shows metadata popup) - in Row 2 for balanced button distribution
  if self._info_text then
    table.insert(simple_view_row2, {
      text = _("Info"),
      id = "info_cache",
      callback = function()
        local InfoMessage = require("ui/widget/infomessage")
        UIManager:show(InfoMessage:new{
          text = self._info_text,
        })
      end,
      hold_callback = self.default_hold_callback,
    })
  end
  if self.on_open_reader and self.on_edit then
    -- Notebook mode: Open in Reader + Edit buttons
    table.insert(simple_view_row2, {
      text = _("Open in Reader"),
      id = "open_reader",
      callback = function()
        self:onClose()
        self.on_open_reader()
      end,
      hold_callback = self.default_hold_callback,
    })
    table.insert(simple_view_row2, {
      text = _("Edit"),
      id = "edit_notebook",
      callback = function()
        self:onClose()
        self.on_edit()
      end,
      hold_callback = self.default_hold_callback,
    })
  else
    -- Cache mode: Regenerate and/or Open Doc button
    if self.on_regenerate then
      local regen_label = self.regenerate_label or _("Regenerate")
      table.insert(simple_view_row2, {
        text = regen_label,
        id = "regenerate_cache",
        callback = function()
          local ConfirmBox = require("ui/widget/confirmbox")
          UIManager:show(ConfirmBox:new{
            -- (the question says what the button said: "Update to 45%",
            -- "Redo"; a plain Regenerate keeps its own sentence)
            text = self.regenerate_label and self.regenerate_label ~= _("Regenerate")
              and T(_("%1?\n\nThe current %2 will be replaced."), regen_label, self.cache_type_name or _("summary"))
              or T(_("Regenerate this %1?\n\nThe current %1 will be replaced."), self.cache_type_name or _("summary")),
            ok_text = regen_label,
            ok_callback = function()
              self:onClose()
              self.on_regenerate()
            end,
          })
        end,
        hold_callback = self.default_hold_callback,
      })
    end
    if self.on_delete then
      table.insert(simple_view_row2, {
        text = _("Delete"),
        id = "delete_cache",
        callback = function()
          -- Round 28: an artifact that owns a LINEAGE (X-Ray + its archived
          -- versions) lets the caller offer that choice here via
          -- delete_options; each option's `arg` rides into on_delete. Without
          -- it this stays the plain two-button confirm every other cache uses.
          if type(self.delete_options) == "table" and #self.delete_options > 0 then
            local ButtonDialog = require("ui/widget/buttondialog")
            local del_dialog
            local rows = {}
            for _idx, opt in ipairs(self.delete_options) do
              local captured = opt
              table.insert(rows, {{
                text = captured.text,
                callback = function()
                  UIManager:close(del_dialog)
                  self:onClose()
                  self.on_delete(captured.arg)
                end,
              }})
            end
            table.insert(rows, {{
              text = _("Cancel"),
              callback = function() UIManager:close(del_dialog) end,
            }})
            del_dialog = ButtonDialog:new{
              title = self.delete_title or T(_("Delete this %1?"), self.cache_type_name or _("summary")),
              buttons = rows,
            }
            UIManager:show(del_dialog)
            return
          end
          local ConfirmBox = require("ui/widget/confirmbox")
          UIManager:show(ConfirmBox:new{
            -- delete_title also covers the options-less case (A2): an X-Ray
            -- with prepared checkpoints but no archives warns they go with it
            text = self.delete_title or T(_("Delete this %1?"), self.cache_type_name or _("summary")),
            ok_text = _("Delete"),
            ok_callback = function()
              self:onClose()
              self.on_delete()
            end,
          })
        end,
        hold_callback = self.default_hold_callback,
      })
    end
  end
  table.insert(simple_view_row2, {
    text = _("Close"),
    id = "close",
    callback = function()
      self:onClose()
    end,
    hold_callback = self.default_hold_callback,
  })

  local buttons = self.buttons_table or {}
  if self.add_default_buttons or not self.buttons_table then
    -- Use minimal buttons in minimal mode, translate buttons in translate mode, simple view in simple mode, otherwise full default buttons
    -- Mode flags here mirror ReplyQuote.eligible (koassistant/ui/reply_quote.lua):
    -- a new view mode added to this chain needs excluding there too
    if self.minimal_buttons then
      table.insert(buttons, minimal_button_row1)
      table.insert(buttons, minimal_button_row2)
    elseif self.simple_view then
      -- A saved result's window: the reader's picks on the row, the rest
      -- under More… (window_buttons.lua, the list "result")
      local defs = {}
      for _j, def in ipairs(simple_view_row1) do table.insert(defs, def) end
      for _j, def in ipairs(simple_view_row2) do table.insert(defs, def) end
      for _idx, row in ipairs(require("koassistant.ui.window_buttons").rows(self, "result", defs)) do
        table.insert(buttons, row)
      end
    elseif self.translate_view then
      -- The translate window, the same way (the list "translate"): its own
      -- buttons and the chat window's that serve a translation
      local defs = self:_chatExtraButtons()
      local shared = { save_to_note = true, toggle_markdown = true, top = true, bottom = true, close = true }
      for _idx, row in ipairs(default_buttons) do
        for _j, def in ipairs(row) do
          if shared[def.id] then table.insert(defs, def) end
        end
      end
      for _j, def in ipairs(translate_buttons) do table.insert(defs, def) end
      for _idx, row in ipairs(require("koassistant.ui.window_buttons").rows(self, "translate", defs)) do
        table.insert(buttons, row)
      end
    else
      -- The chat window: the reader's picks on the row, the rest under More…
      -- (window_buttons.lua; B744). Every button the window has is handed
      -- over, the two old rows and what the gear held
      local defs = self:_chatExtraButtons()
      for _idx, row in ipairs(default_buttons) do
        for _j, def in ipairs(row) do table.insert(defs, def) end
      end
      for _idx, row in ipairs(require("koassistant.ui.window_buttons").rows(self, "chat", defs)) do
        table.insert(buttons, row)
      end
    end
  end
  -- Every row of buttons in our windows has one look (window_buttons.lua): the
  -- rows of a list have it already, the dictionary windows' two and a page's
  -- own (an X-Ray entry's) get it here
  local WindowButtons = require("koassistant.ui.window_buttons")
  if not self._row_buttons then
    WindowButtons.dress(buttons, self.width - 2 * self.button_padding)
  end
  self.button_table = ButtonTable:new {
    width = self.width - 2 * self.button_padding,
    buttons = buttons,
    zero_sep = true,
    show_parent = self,
  }

  -- Disable save button if auto-save is active for this chat:
  -- auto_save_all_chats, OR auto_save_chats + already saved once
  -- Skipped chats (storage_key = "__SKIP__") should always allow manual save
  -- Expanded-from-skip chats should also allow manual save initially
  local features = self.configuration and self.configuration.features
  local auto_save_active = features and (
    features.auto_save_all_chats ~= false or
    (features.auto_save_chats ~= false and features.chat_saved)
  )
  local skip_save = features and features.storage_key == "__SKIP__"
  local expanded_from_skip = features and features.expanded_from_skip
  if auto_save_active and not skip_save and not expanded_from_skip then
    local save_button = self.button_table:getButtonById("save_chat")
    if save_button then
      save_button:disable()
    end
  end

  -- Everything in the window but the text area
  local text_chrome = titlebar:getHeight() + self.button_table:getSize().h
    + 2 * self.text_padding + 2 * self.text_margin

  -- The text as the content widget shows it: HTML when rendering Markdown,
  -- plain text otherwise
  local html_body, display_text
  if self.render_markdown then
    html_body = self:_markdownHtml(self.text)
  else
    display_text = self:_plainText(self.text)
  end
  -- The content widget for a text area h pixels tall: built once for a fixed
  -- window, again at the height the text needs for a fitted one
  local function buildContent(h)
    if html_body then
      return self:_htmlWidget(html_body, self.width - 2 * self.text_padding - 2 * self.text_margin, h)
    end
    return self:_plainWidget(display_text, self.width - 2 * self.text_padding - 2 * self.text_margin, h)
  end
  local fit = self._fit_height
  self._fit_height = nil
  if fit then
    local floor_h = math.max(fit.floor - text_chrome, Screen:scaleBySize(50))
    local ceil_h = math.max(fit.ceil - text_chrome, floor_h)
    local text_h
    self.scroll_text_w, text_h = self:_fitContent(buildContent, floor_h, ceil_h,
      fit.from_floor and floor_h or ceil_h)
    self.height = text_h + text_chrome
  else
    self.scroll_text_w = buildContent(self.height - text_chrome)
  end
  self.textw = FrameContainer:new {
    padding = self.text_padding,
    margin = self.text_margin,
    bordersize = 0,
    self.scroll_text_w
  }
  -- (KOReader's plain text widget comes out a few dots taller than asked: a
  -- full page still ends where the screen does)
  local text_area_h = self.full_page and self.height - titlebar:getHeight() - self.button_table:getSize().h
    or self.textw:getSize().h

  self.frame = FrameContainer:new {
    -- (a full page has no edge of its own)
    bordersize = self.full_page and 0 or nil,
    radius = self.full_page and 0 or Size.radius.window,
    padding = 0,
    margin = 0,
    background = Blitbuffer.COLOR_WHITE,
    VerticalGroup:new {
      titlebar,
      CenterContainer:new {
        dimen = Geom:new {
          w = self.width,
          h = text_area_h,
        },
        self.textw,
      },
      CenterContainer:new {
        dimen = Geom:new {
          w = self.width,
          h = self.button_table:getSize().h,
        },
        self.button_table,
      }
    }
  }
  self.movable = MovableContainer:new {
    -- We'll handle these events ourselves, and call appropriate
    -- MovableContainer's methods when we didn't process the event
    ignore_events = {
      -- These have effects over the text widget, and may
      -- or may not be processed by it
      "swipe", "hold", "hold_release", "hold_pan",
      -- These do not have direct effect over the text widget,
      -- but may happen while selecting text: we need to check
      -- a few things before forwarding them
      "touch", "pan", "pan_release",
    },
    is_movable_with_keys = not self.full_page,
    self.frame,
  }
  -- A full page stays where it is: every move, and the long press that makes
  -- a window see-through, go through this one function
  if self.full_page then self.movable._moveBy = function() end end
  self[1] = WidgetContainer:new {
    align = self.align,
    dimen = self.region,
    self.movable,
  }
end

-- The keys of a full page, as KOReader's own text window has them: Menu opens
-- the gear's menu, and a page key with Shift (ScreenKB on a Kindle) leads to
-- the page before or after this one wherever the text stands (without it, at
-- the text's ends: goOnAtTheEnds)
function ChatGPTViewer:_fullPageKeys()
  self.key_events.FullPageMenu = { { "Menu" } }
  local screen_kb = Device.hasScreenKB and Device:hasScreenKB()
  if screen_kb or Device:hasKeyboard() then
    local modifier, group = screen_kb and "ScreenKB" or "Shift", Device.input.group
    self.key_events.FullPagePrev = { { modifier, group.PgBack }, event = "FullPageTurn", args = "prev" }
    self.key_events.FullPageNext = { { modifier, group.PgFwd }, event = "FullPageTurn", args = "next" }
  end
end

function ChatGPTViewer:onFullPageMenu()
  self:showViewerSettings()
  return true
end

function ChatGPTViewer:onFullPageTurn(way)
  local go = self.full_page[way]
  if go then go() end
  return true
end

--- The first or the last page of the window's text (⇱ and ⇲), in either view
function ChatGPTViewer:scrollToEdge(bottom)
  local w = self.scroll_text_w
  if w.htmlbox_widget then
    -- (at the top already: nothing, or the screen would refresh for nothing)
    if bottom or w.htmlbox_widget.page_number ~= 1 then w:scrollToRatio(bottom and 1 or 0) end
  elseif bottom then
    w:scrollToBottom()
  else
    w:scrollToTop()
  end
end

--- The Save button's words and whether a tap can save: "Autosaved" while
--- auto-save keeps this chat (auto_save_all_chats, or auto_save_chats once the
--- chat was saved), "Saved" after a save by hand (`_saved_label`, set where
--- the save is made), "Save" otherwise. A chat that was told not to save
--- (storage_key "__SKIP__") or was opened out of one can always be saved.
-- @return string the words
-- @return boolean whether a tap saves
function ChatGPTViewer:_saveButtonState()
  if self._saved_label then return self._saved_label, false end
  local features = self.configuration and self.configuration.features
  local auto_save = features and (
    features.auto_save_all_chats ~= false or
    (features.auto_save_chats ~= false and features.chat_saved)
  )
  local skip_save = features and features.storage_key == "__SKIP__"
  local expanded_from_skip = features and features.expanded_from_skip
  if auto_save and not skip_save and not expanded_from_skip then
    return _("Autosaved"), false
  end
  return _("Save"), true
end

--- The chat window's buttons that were rows of its gear before the row became
--- the reader's (B744): Export, and the ones that show what the chat was given
--- and what an answer was made with. `menu_when`: as a row of More… only when
--- the chat has something to show; on the row the button is grey then. Built
--- outside init, whose closures are near LuaJIT's limit.
-- @return table ButtonTable entries
function ChatGPTViewer:_chatExtraButtons()
  return {
    {
      text = _("Export"),
      id = "export_chat",
      callback = function()
        self:showExportDialog()
      end,
      hold_callback = function()
        self:showExportDialog(true)
      end,
    },
    {
      text = _("Image"),
      id = "show_picture",
      enabled_func = function()
        return #self:_chatPictures() > 0
      end,
      menu_when = function()
        return #self:_chatPictures() > 0
      end,
      callback = function()
        self:showPictures()
      end,
    },
    {
      text = _("Reasoning"),
      id = "show_reasoning",
      enabled_func = function()
        return self:hasReasoningContent()
      end,
      menu_when = function()
        return self:hasReasoningContent()
      end,
      callback = function()
        self:showReasoningViewer()
      end,
    },
    {
      text = _("Sources"),
      id = "show_sources",
      enabled_func = function()
        return self:hasProvenanceContent()
      end,
      menu_when = function()
        return self:hasProvenanceContent()
      end,
      callback = function()
        self:showProvenanceViewer()
      end,
    },
    {
      text = _("→ Popup"),
      id = "to_popup",
      enabled_func = function()
        return self.back_to_popup ~= nil
      end,
      menu_when = function()
        return self.back_to_popup ~= nil
      end,
      callback = function()
        self:backToPopup()
      end,
      hold_callback = function()
        holdNotice(_("Show this answer in the small popup again"))
      end,
    },
  }
end

--- The way back to the Minimal Popup this window was opened from (B707): the
--- window closes and the popup shows the answer again, in this window's view
--- and size, kept where it was kept here. A tap in the popup opens this window
--- again as it was left. The next reply is a new window, which has no popup to
--- go back to.
function ChatGPTViewer:backToPopup()
  local back, rebuild = self.back_to_popup, self._recreate_func
  if not (back and rebuild) then return end
  local state = self:captureState()
  self:onClose()
  back({
    viewer = self,
    kept = self._kept_note,
    on_expand = function(again)
      state.back_to_popup = again
      rebuild(state)
    end,
  })
end

--- The Reply box's two rows. Its chips stand in the toolbar's order (Toolbar
--- Buttons: the row under the box a chat is started in); one the reader hides
--- there stays in this box, at the place it would come back to. Under them
--- Close and Send, Send on the side it has in the toolbar. Pure.
--- @param chips table { [chip id] = button }: the ones this chat has
--- @param close table The Close button
--- @param send table The Send button
--- @param saved any features.session_chips
--- @param dismissed table|nil features._dismissed_session_chips
--- @return table rows
function ChatGPTViewer.replyRows(chips, close, send, saved, dismissed)
  local chip_row = {}
  for _idx, id in ipairs(Constants.resolveSessionChips(saved)) do
    if chips[id] then table.insert(chip_row, chips[id]) end
  end
  -- Font steps down as the row fills, mirroring the toolbar's own (≤3 → 18,
  -- 4 → 16, else 14)
  local control_font = (#chip_row <= 3 and 18) or (#chip_row == 4 and 16) or 14
  for _idx, btn in ipairs(chip_row) do
    btn.font_size = control_font
  end
  if Constants.toolbarSendFirst(saved, dismissed) then return { chip_row, { send, close } } end
  return { chip_row, { close, send } }
end

function ChatGPTViewer:askAnotherQuestion()
  -- Store reference to current instance to use in callbacks
  local current_instance = self

  -- Restored drafts open bottom-aligned with the cursor at the end. Without this,
  -- InputText opens on the "hard page" containing the cursor, which for a draft
  -- ending in blank lines (Add to reply) can be a nearly empty last page — the
  -- quotes sit scrolled out above. math.huge is clamped by TextBoxWidget to the
  -- last full page of content. The callback doubles as InputDialog's store hook
  -- (called WITH values on close/re-init), so live positions survive re-inits.
  local view_top, view_charpos
  if self.reply_draft and self.reply_draft ~= "" then
    view_top = math.huge
    view_charpos = #util.splitToChars(self.reply_draft) + 1
  end

  local input_dialog

  -- Reply-surface session controls (controls parity slice (b) — plan §1/§8.1,
  -- the LIVE-READ class): Web and Tools are read fresh at reply dispatch
  -- (onAskQuestion applies the overrides to the chat's config), so a per-chat
  -- toggle here needs no system-prompt rebuild. Button labels are static while
  -- the dialog is up — toggling saves the draft and reopens for fresh labels.
  -- Labels, glyphs, and N/A reasons mirror the input dialog's chips.
  local cfg = self.configuration or {}
  local cfg_features = cfg.features or {}
  local enable_emoji = cfg_features.enable_emoji_icons ~= false
  local function reopenWithDraft()
    local draft = input_dialog:getInputText()
    if draft and draft ~= "" then
      current_instance.reply_draft = draft
    else
      current_instance.reply_draft = nil
    end
    UIManager:close(input_dialog)
    current_instance:askAnotherQuestion()
  end

  -- The chat's own book, for the pickers and the Attach menu below: never the
  -- open one when the chat is about another; a general or a library chat has
  -- none (Global only, as in the input window)
  local owner = self:ownerPath()
  local of_a_book = owner ~= "__GENERAL_CHATS__" and owner ~= "__LIBRARY_CHATS__"
  local own_book
  if of_a_book then own_book = owner or (self._ui and self._ui.document and self._ui.document.file) end

  -- Quick posture affects the EFFECTIVE Web/Tools state at dispatch
  -- (applyQuickReplyOverrides turns them off under the preset): the two buttons
  -- say so, with the asterisk of a button Quick has changed, as in the input
  -- window (B1052). An explicit tap here still wins (applied after the preset at
  -- dispatch). What the chat has behind the preset: QuickPreset.own.
  local QuickPreset = require("koassistant.request.quick_preset")
  local quick_on = cfg_features._session_quick_answer == true
  local own_web, own_tools = QuickPreset.own(cfg)
  if own_web == nil then own_web = cfg_features.enable_web_search == true end

  -- What the reply will be sent with (B806): the chat's model can be another
  -- than the one it was started with, and what a chip says is not available
  -- must be about the provider the reply goes to
  local send_cfg = require("koassistant.ui.dialogs").replyView(cfg, self._plugin) or cfg

  -- A long press on Web, Text or Quick opens the window of what it stands for,
  -- as in the input window. A default picked there counts for this chat from its
  -- next reply on (B964): `put(config, on)` writes the button's own part of it
  -- (`note` = a line under its sentence: what the asterisk of a button that
  -- Quick has changed means, or why Text is off here)
  local function defaultPicker(kind, put, note)
    local plugin = self._plugin
    if not plugin then return nil end
    return function()
      require("koassistant.books.book_settings").showChatDefault(kind, {
        plugin = plugin, ui = of_a_book and self._ui or nil, document_path = own_book,
        provider = send_cfg.provider or send_cfg.default_provider,
        note = note,
        -- (a button hidden on the toolbar stays in this box: replyRows)
        fixed = true,
        on_close = function(change)
          local own = change and require("koassistant.ui.dialogs").privateChatConfig(current_instance)
          if own then
            own.features = own.features or {}
            change.onto(own.features)
            if change.on ~= nil then put(own, change.on) end
          end
          reopenWithDraft()
        end,
      })
    end
  end
  local function webHold(by_quick)
    return defaultPicker("web", function(own, on)
      QuickPreset.setOwn(own, "web", on)
      current_instance.session_web_search_override = nil
    end, QuickPreset.note(by_quick))
  end
  local function toolsHold(note)
    return defaultPicker("text", function(own)
      -- (from here on the chat follows the settings, the pick just made among them)
      QuickPreset.setOwn(own, "tools", nil)
      current_instance.session_tools_override = nil
    end, note)
  end

  -- What the next reply does about the text, as the input window asks it
  -- (BookToolRunner.inNextMessage); web_now: the reply searches the web
  local BookToolRunner = require("koassistant.tools.book_tool_runner")
  local function searchOfText(web_now)
    return BookToolRunner.inNextMessage({ provider = send_cfg.provider or send_cfg.default_provider,
        model = require("koassistant.request.model_constraints").dispatchModel(send_cfg),
        features = send_cfg.features },
      self._ui, { own = own_tools, web = own_web, quick = quick_on, web_now = web_now,
        chat = self._message_history or self.original_history })
  end

  -- Web toggle (state logic mirrors the viewer's row-2 web button)
  local ConfigHelper = require("koassistant.core.config_helper")
  local web_btn
  local web_now = false  -- (whether the next reply searches the web)
  local tools_btn_shown = false  -- (the Text button can be on or off: below)
  if ConfigHelper:supportsWebSearch(send_cfg) then
    -- This box's own tap, else the chat's own value, which the preset can hold
    -- off (unless it was PINNED in the input dialog, A9 (b) touch mark)
    local web_state, web_by_quick = self.session_web_search_override, false
    if web_state == nil then
      web_state, web_by_quick = QuickPreset.shown("web", own_web, quick_on, cfg_features)
    end
    web_now = web_state == true
    web_btn = {
      text = QuickPreset.signed(enable_emoji and ("\u{1F310} " .. (web_state and _("ON") or _("OFF")))
        or (web_state and _("Web ON") or _("Web OFF")), web_by_quick),
      font_bold = false,
      callback = function()
        current_instance.session_web_search_override = not web_state
        -- (with a provider that cannot do both in one answer, Web can take Text away)
        local text_gone = self.session_tools_override == nil and tools_btn_shown
          and BookToolRunner.offForWeb(searchOfText(web_now), searchOfText(not web_now))
        reopenWithDraft()
        if text_gone then
          UIManager:show(Notification:new{ text = text_gone, timeout = 4 })
        end
      end,
      hold_callback = webHold(web_by_quick),
    }
  else
    web_btn = {
      text = enable_emoji and ("\u{1F310} " .. _("N/A")) or _("Web N/A"),
      font_bold = false,
      callback = function()
        UIManager:show(InfoMessage:new{
          text = T(_("Web search isn't currently available for %1.\n\nSupported providers: %2."),
            send_cfg.provider or _("this provider"),
            ConfigHelper:getWebSearchProvidersLabel()),
        })
      end,
      hold_callback = webHold(),
    }
  end

  -- Tools toggle: same visibility rules and per-cause explanations as the input
  -- dialog's Tools chip. Structural absences (general/library chat, no open
  -- book) drop the button entirely; policy/capability blocks keep it as N/A
  -- with the specific reason. The override is viewer-session-sticky, like web.
  local tools_btn
  if not (cfg_features.is_general_context or cfg_features.is_library_context) then
    if cfg_features._xray_chat_active then
      local function explainXray()
        UIManager:show(InfoMessage:new{ text = BookToolRunner.unavailableText("xray") })
      end
      tools_btn = {
        text = BookToolRunner.buttonLabel(nil, enable_emoji),
        font_bold = false,
        callback = explainXray,
        hold_callback = explainXray,
      }
    else
      -- Offered while book text is on Ask, as in the input window: the answer
      -- asks when it first wants to look something up, or the reply before it is
      -- sent (DataAccess.beforeReply, spec.search)
      local search = searchOfText(web_now)
      local eligible, reason = search.eligible, search.reason
      -- (a part of the text that goes with this reply leaves nothing to look up)
      if eligible and require("koassistant.request.attachments").hasType("book_text") then
        eligible, reason = false, "attached"
      end
      if not eligible then
        -- "no_book" is structural (nothing to search) — omit the button, like
        -- the input dialog does. Provider/consent blocks explain themselves.
        if reason ~= "no_book" then
          tools_btn = {
            text = BookToolRunner.buttonLabel(nil, enable_emoji),
            font_bold = false,
            callback = function()
              UIManager:show(InfoMessage:new{
                text = BookToolRunner.unavailableText(reason, send_cfg.provider),
              })
            end,
            hold_callback = toolsHold(),
          }
        end
      else
        -- What it shows is what the reply will do: this box's own tap, else the
        -- runner's own answer (the Quick preset's say is in it)
        local tapped = self.session_tools_override
        local tools_effective = search.on
        if tapped ~= nil then tools_effective = tapped end
        tools_btn_shown = true
        tools_btn = {
          text = QuickPreset.signed(BookToolRunner.buttonLabel(tools_effective == true, enable_emoji),
            tapped == nil and search.by_quick),
          font_bold = false,
          callback = function()
            current_instance.session_tools_override = not tools_effective
            reopenWithDraft()
          end,
          hold_callback = toolsHold(tapped == nil
            and (QuickPreset.note(search.by_quick) or BookToolRunner.heldNote(search.held)) or nil),
        }
      end
    end
  end

  -- Quick (⚡) chip — reply-side "live parts" (parity §8c decision 2026-07-20):
  -- tap toggles the Quick posture for this chat's NEXT replies (reasoning off +
  -- preset model + web/tools off per preset — the brevity nudge is NOT
  -- retro-applied, the system prompt stays as created). State is config-resident
  -- on the chat's config (_session_* keys), applied at reply dispatch by
  -- applyQuickReplyOverrides — sticky until changed, honest revert on clear.
  local quick_btn
  do
    local qa_on = cfg_features._session_quick_answer == true
    -- OFF->ON = fresh preset application (A9 (b) invariant), as in the input
    -- window: no pin of before exempts a facet, and what was tapped in this box
    -- is the chat's own value from here on, which Quick turns off and gives back
    local function turnedOn(own)
      local web, tools = current_instance.session_web_search_override, current_instance.session_tools_override
      if web ~= nil then QuickPreset.setOwn(own, "web", web) end
      if tools ~= nil then QuickPreset.setOwn(own, "tools", tools) end
      current_instance.session_web_search_override, current_instance.session_tools_override = nil, nil
      QuickPreset.restorePins(own.features)
    end
    -- ON/OFF, the input dialog's wording. A chat's own model or reasoning pick
    -- (a resumed chat, a run option) is not a Quick state: no third label.
    local label
    if enable_emoji then
      label = "\u{26A1} " .. (qa_on and _("ON") or _("OFF"))
    else
      label = qa_on and _("Quick ON") or _("Quick")
    end
    quick_btn = {
      text = label,
      font_bold = false,
      callback = function()
        local own = require("koassistant.ui.dialogs").privateChatConfig(current_instance, cfg)
        own.features = own.features or {}
        -- Explicit true/false (never nil): OFF must COUNTERACT a chat that was
        -- created quick — its baked config IS the quick state, so an explicit
        -- false makes applyQuickReplyOverrides re-resolve reasoning from prefs
        -- instead of leaving the baked quick-off in place.
        own.features._session_quick_answer = not qa_on
        if not qa_on then turnedOn(own) end
        reopenWithDraft()
      end,
      -- (a chat of before 2026-08-11 with a reasoning or model pick of its own
      -- still resolves via applyQuickReplyOverrides)
      hold_callback = defaultPicker("quick", function(own, on)
        -- (Off for a chat that is not quick is no change: an explicit false
        -- would take it off its own model)
        if on == (own.features._session_quick_answer == true) then return end
        if on then turnedOn(own) end
        own.features._session_quick_answer = on
      end),
    }
  end

  -- Attach chip (parity slice (b)): stage notebook/artifacts/chats/files/notes as
  -- context for this reply. Reuses the input dialog's menu + module-resident staged
  -- list via a runtime require of dialogs (no load-time cycle — the
  -- runtime self-require pattern). Injected at reply dispatch (onAskQuestion) as its
  -- own is_context message. Present in every reply context (notebook row inside is
  -- book-gated). enable_emoji already resolved above.
  local attach_btn
  do
    local D = require("koassistant.ui.dialogs")
    local attach_menu = D.showAttachMenu({
      configuration = cfg,
      ui = self._ui,
      -- the plugin, for the data question's More… and its provider's name
      -- (the plugin sits on ui under its folder name)
      plugin = self._ui and self._ui.koassistant or nil,
      document_path = own_book,
      enable_emoji = enable_emoji,
      chips_book_or_highlight = not (cfg_features.is_general_context or cfg_features.is_library_context),
      spoiler = cfg_features._spoiler_free_active,
      on_change = reopenWithDraft,
      about = function()
        return current_instance.original_highlighted_text, input_dialog:getInputText()
      end,
    })
    attach_btn = {
      text = D.attachChipLabel(enable_emoji),
      font_bold = false,
      opens_menu = true,
      callback = attach_menu.open,
      hold_callback = self._plugin and function()
        require("koassistant.ui.action_hold").showAttach(self._plugin, attach_menu,
          { fixed = true, on_change = reopenWithDraft })
      end or attach_menu.open,
    }
  end

  -- The chips this box has (Tools may be structurally absent)
  local chips = { web_search = web_btn, book_tools = tools_btn, quick = quick_btn, attach = attach_btn }

  local function sendReply()
    local input_text = input_dialog:getInputText()
    UIManager:close(input_dialog)

    -- Clear draft on send
    current_instance.reply_draft = nil

    if input_text and input_text ~= "" then
      -- Store reference to onAskQuestion before we potentially close this instance
      local onAskQuestionFn = current_instance.onAskQuestion

      -- Check if we have a valid callback
      if onAskQuestionFn then
        -- Properly pass self as first argument
        onAskQuestionFn(current_instance, input_text)
      end
    end
  end

  input_dialog = InputDialog:new {
    title = _("Reply"),
    -- The gear (B806): the model this reply goes to and Quick Settings, the
    -- chat window's own two rows. A pick reopens the box with what was typed
    -- (its buttons read the model)
    title_bar_left_icon = current_instance:hasReplyModel() and "appbar.settings" or nil,
    title_bar_left_icon_tap_callback = function()
      input_dialog:onCloseKeyboard()
      local gear_menu
      local function closeGear() UIManager:close(gear_menu) end
      local rows = current_instance:chatGearRows(closeGear, reopenWithDraft)
      -- The list this box has its order from: what it has no place for says
      -- so there
      if #rows > 0 then
        table.insert(rows, { {
          text = _("Toolbar Buttons…"),
          callback = function()
            closeGear()
            local not_here = {}
            for _idx, id in ipairs(Constants.SESSION_CHIP_IDS) do not_here[id] = chips[id] == nil end
            require("koassistant.ui.prompts_manager"):new(current_instance._plugin)
              :showToolbarButtonsManager(function() UIManager:nextTick(reopenWithDraft) end, not_here)
          end,
        } })
      end
      gear_menu = ButtonDialog:new{
        buttons = rows,
        shrink_unneeded_width = true,
        anchor = function()
          return input_dialog.title_bar.left_button.image.dimen, true
        end,
      }
      UIManager:show(gear_menu)
    end,
    input = self.reply_draft or "",  -- Restore saved draft
    view_pos_callback = view_top and function(top_line_num, charpos)
      if top_line_num then
        view_top, view_charpos = top_line_num, charpos
        return
      end
      return view_top, view_charpos
    end or nil,
    input_type = "text",
    -- Input safety net S2: the draft-kept tip rides the placeholder now. (A separate
    -- description line misfired as a false "restored" alert on chip-toggle reopen.)
    input_hint = _("Type your reply. Draft is kept while this chat window stays open."),
    allow_newline = true,
    input_multiline = true,
    -- ~6 lines, scaled by screen size for cross-device consistency.
    -- (Was a raw 380px; text_widget_width/height were no-ops InputDialog ignores.)
    text_height = Screen:scaleBySize(160),
    -- No explicit width: InputDialog's default (80% of the screen's short side),
    -- same as the main chat input dialog. Full-screen width made the dialog
    -- edges touch the screen edges.
    -- (the box opens with its keyboard up: what a button opens stands over it)
    buttons = require("koassistant.ui.window_buttons").overKeyboard(ChatGPTViewer.replyRows(chips,
        {
          text = _("Close"),
          id = "close",  -- Enable tap-outside-to-close
          font_bold = false,
          callback = function()
            -- Save draft before closing
            local draft = input_dialog:getInputText()
            if draft and draft ~= "" then
              current_instance.reply_draft = draft
            else
              current_instance.reply_draft = nil
            end
            UIManager:close(input_dialog)
          end,
        },
        {
          text = enable_emoji and (_("Send") .. " ➤") or _("Send"),
          is_enter_default = true,
          font_bold = false,
          callback = sendReply,
          -- Send another way (B345 step 3): the pick becomes this chat's model
          -- (or reasoning) pick, so this reply and the later ones use it and a
          -- resumed chat keeps it (applyQuickReplyOverrides, captureControlState)
          hold_callback = function()
            local typed = input_dialog:getInputText()
            local sm = cfg_features._session_model
            local base
            if type(sm) == "table" and sm.provider and not sm.follow then
              base = sm
            elseif type(sm) == "table" and sm.follow and current_instance._plugin
                and current_instance._plugin.getCurrentProvider then
              -- a chat told to follow the reader's model (its gear's Follow
              -- global, a pick on the Global tab): that model is the base
              base = { provider = current_instance._plugin:getCurrentProvider(),
                model = current_instance._plugin:getCurrentModel() }
            elseif type(cfg_features._run_model) == "table" and cfg_features._run_model.provider then
              base = cfg_features._run_model
            else
              base = { provider = cfg.provider or cfg.default_provider,
                model = require("koassistant.request.model_constraints").dispatchModel(cfg) }
            end
            require("koassistant.ui.action_hold").showSend(current_instance._plugin, {
              base = base,
              picture = require("koassistant.request.attachments").hasType("picture") or nil,
              session = { quick = cfg_features._session_quick_answer == true },
              run = typed and typed ~= "" and function(variant)
                cfg.features = cfg.features or {}
                if variant.provider then
                  cfg.features._session_model = { provider = variant.provider, model = variant.model }
                end
                if variant.reasoning == "off" then
                  cfg.features._session_reasoning = { force = "off" }
                end
                sendReply()
              end or nil,
              on_change = reopenWithDraft,
            })
          end,
        },
        current_instance:_setting("session_chips"),
        current_instance:_setting("_dismissed_session_chips")),
        function() return input_dialog end),
  }
  local function styleReplyBox()
    -- Non-bold title (Regular weight, same size as default Bold)
    input_dialog.title_bar.title_face = Font:getFace("smallinfofont")
    input_dialog.title_bar:init()
    -- Lighter input field border
    input_dialog._input_widget._frame_textwidget.color = Blitbuffer.COLOR_GRAY
  end
  styleReplyBox()
  -- A turned screen (an Android device, a resized window): the box lays
  -- itself out again in place, KOReader's own way, with what was typed. It
  -- stays where it is in the window list, over the chat window, which is
  -- rebuilt beneath it
  input_dialog.onScreenResize = function(dialog)
    dialog:reinit()
    styleReplyBox()
    return true
  end
  UIManager:show(input_dialog)
  input_dialog:onShowKeyboard()
end

--- Open the Reply input with the selection appended to the draft as a quote block.
function ChatGPTViewer:addSelectionToReply(selected_text)
  local ReplyQuote = require("koassistant.ui.reply_quote")
  self.reply_draft = ReplyQuote.append(self.reply_draft, selected_text)
  self:askAnotherQuestion()
end

function ChatGPTViewer:onCloseWidget()
  UIManager:setDirty(nil, function()
    return "partial", self.frame.dimen
  end)
end

-- Windows fitted to their text (the compact dictionary popup, translate and
-- simple views). `build(h)` makes the content widget for a text area h pixels
-- tall; the text is measured laid out, never estimated from its length: HTML
-- that fits one page reports where its ink ends (MuPDF, the way KOReader's
-- footnote popup sizes itself), plain text counts its lines. The height is
-- clamped to [floor_h, ceil_h]; start_h is the first layout tried (the floor
-- when most texts fit there, so they cost one layout). Returns the widget and
-- its text-area height. `hug` (a frame with nothing under its text: the
-- minimal popup): a text longer than the ceiling gets an area as tall as what
-- its first page holds, so the frame ends under that page's last line and
-- not up to a line lower (one layout more).
function ChatGPTViewer:_fitContent(build, floor_h, ceil_h, start_h, hug)
  -- MuPDF moves a line to the next page by its line box, and the measure is
  -- ink: leave the last line its descent and leading (line-height 1.3)
  local em = Screen:scaleBySize(self.markdown_font_size)
  local slack = math.ceil(0.6 * em)
  -- The height the text needs (nil: unknown, HTML past one page) and whether
  -- it fits a text area h tall
  local function need(w, h)
    if w.htmlbox_widget then
      local used = w:getSinglePageHeight()
      if not used then return nil, false end
      return used + slack, true
    end
    local total = w.text_widget:getAllLineCount() * w:getLineHeight()
    return total, total <= h
  end
  local function free(w)
    if w.htmlbox_widget then w.htmlbox_widget:free() else w.text_widget:free(true) end
  end
  -- What the first page of a text longer than its area h needs: where its ink
  -- ends and the last line's slack (HTML), its whole lines (plain text)
  local function firstPage(w, h)
    local box = w.htmlbox_widget
    if not box then
      local line_h = w:getLineHeight()
      return math.floor(h / line_h) * line_h
    end
    local ok, bottom = pcall(function()
      local page = box.document:openPage(1)
      local _x0, _y0, _x1, y1 = page:getUsedBBox()
      page:close()
      return y1
    end)
    if ok and type(bottom) == "number" then return math.ceil(bottom) + slack end
  end
  -- A text longer than its area, hugged. Not when the first page ends more
  -- than a line and a paragraph's gap above the foot: something that cannot
  -- break (a table's row) went to the next page, and needs the room there
  local function hugged(w, cur)
    if not hug then return w, cur end
    local h = firstPage(w, cur)
    if not h or h >= cur or h < floor_h or cur - h > 2.5 * em then return w, cur end
    local tight = build(h)
    if tight.htmlbox_widget and firstPage(tight, h) ~= h then
      -- a line moved to the next page: the first layout stays
      free(tight)
      return w, cur
    end
    free(w)
    return tight, h
  end
  local widget, cur = build(start_h), start_h
  local want, fits = need(widget, cur)
  if fits and cur <= floor_h then return widget, cur end
  if not want then
    if cur >= ceil_h then return hugged(widget, cur) end
    -- Longer than the floor: lay it out at the ceiling to learn its height
    local tall = build(ceil_h)
    free(widget)
    widget, cur = tall, ceil_h
    want = need(tall, ceil_h)
    if not want then return hugged(widget, cur) end  -- longer than the ceiling too
  end
  local h = math.max(floor_h, math.min(ceil_h, want))
  if h ~= cur then
    local exact = build(h)
    if h == ceil_h or select(2, need(exact, h)) then
      free(widget)
      widget, cur = exact, h
    else
      -- A line spilled onto a second page: keep the taller layout
      free(exact)
    end
  end
  if want > cur then return hugged(widget, cur) end  -- plain text longer than the ceiling
  return widget, cur
end

-- The same fit for a window that is not this viewer (the minimal popup)
function ChatGPTViewer.fitContent(build, floor_h, ceil_h, start_h, font_size, hug)
  return ChatGPTViewer._fitContent({ markdown_font_size = font_size or ChatGPTViewer.markdown_font_size },
    build, floor_h, ceil_h, start_h, hug)
end

-- Calculate scroll ratio to show the last user question at top of viewport
-- For plain text: uses character position for accuracy
-- For markdown: uses line-based calculation (character positions don't match rendered content)
function ChatGPTViewer:calculateLastQuestionRatio()
  if not self.text then return 0 end

  -- Find all "▶ User:" markers in the display text
  local user_marker = "▶ User:"
  local last_pos = nil
  local search_start = 1

  while true do
    local pos = self.text:find(user_marker, search_start, true)  -- plain text search
    if pos then
      last_pos = pos
      search_start = pos + 1
    else
      break
    end
  end

  -- If no user marker found or at the start, no scrolling needed
  if not last_pos or last_pos <= 1 then return 0 end

  -- For markdown mode, use line-based calculation
  -- Character positions don't match rendered positions (tables, formatting expand)
  if self.render_markdown then
    -- Count total lines and lines before last user marker
    local lines_before = 0
    local total_lines = 0
    local pos = 1
    while pos <= #self.text do
      local nl = self.text:find("\n", pos, true)
      if nl then
        total_lines = total_lines + 1
        if nl < last_pos then
          lines_before = lines_before + 1
        end
        pos = nl + 1
      else
        total_lines = total_lines + 1
        break
      end
    end

    if total_lines <= 1 then return 0 end
    local ratio = lines_before / total_lines
    return math.max(0, math.min(ratio, 1))
  else
    -- For plain text, character position is accurate
    local total_len = #self.text
    local ratio = (last_pos - 1) / total_len
    return math.max(0, math.min(ratio, 1))
  end
end

--- Precise post-render jump to the newest exchange (A8) — anchored on the
--- START of the latest reply. Markdown rides the HtmlBoxWidget text search
--- (page granularity); plain text centers the cursor on the marker. Falls
--- back to the legacy pre-render ratio estimate when the APIs are absent.
-- Reading-position carry (A8 round 15): when the reader paused the stream's
-- auto-follow (setting, button, or by scrolling) and was reading mid-response,
-- StreamHandler.pending_read_position holds the response text at the TOP of
-- their streaming view. Land THIS viewer on that text instead of the reply
-- anchor: the streaming window and the finished chat are different widgets with
-- different layout, so the spot travels as TEXT, not as a scroll offset.
-- Consume-once: the slot is cleared on the first attempt; a slot older than 15s
-- is stale (that stream completed into a non-chat surface, e.g. the X-Ray
-- browser) and is dropped unused. Returns true only when the landing happened.
function ChatGPTViewer:landOnStreamPosition()
  local anchor = self._stream_carry_anchor
  if not anchor then
    -- Late consumption for renders that skipped init (the B5 update() path):
    -- no injection happened for this render, so the landing below is
    -- page-granular — logged as such by the missing carry-break line.
    local ok_sh, StreamHandler = pcall(require, "koassistant.request.stream_handler")
    local pending = ok_sh and StreamHandler.pending_read_position or nil
    if not pending then return false end
    StreamHandler.pending_read_position = nil
    if type(pending.snippet) ~= "string" or os.time() - (pending.ts or 0) > 15 then
      return false
    end
    anchor = extractCarryAnchor(pending.snippet)
    if not anchor then
      logger.dbg("KOAssistant: stream-position carry — no usable anchor in snippet")
      return false
    end
    self._stream_carry_occurrence = pending.occurrence
  end
  if not self.scroll_text_w then return false end
  if self.render_markdown then
    local box = self.scroll_text_w.htmlbox_widget
    if not (box and box.findText and self.scroll_text_w.scrollToRatio) then return false end
    -- Same search + cleanup + repaint discipline as the marker landing below.
    -- MuPDF's page search tolerates a line wrap only where the needle itself
    -- carries whitespace at the wrapped spot — a spaceless (CJK) anchor
    -- longer than one rendered line matches nothing (2026-08-15 device
    -- round: 32-char Japanese anchor, "target: none"). The carry break
    -- topped the landed page with the anchor, so a one-line prefix still
    -- identifies that page — retry down a prefix ladder on a miss. Latin and
    -- Arabic anchors wrap at spaces the needle shares, so they never needed
    -- this.
    local painted_page = box.page_number
    local pages = {}
    local needle_used
    local tried = {}
    for _idx, needle in ipairs({ anchor, uprefix(anchor, 16), uprefix(anchor, 10) }) do
      if not tried[needle] then
        tried[needle] = true
        local found = box:findText(needle)
        local list = box._match_page_list
        if found and list and #list > 0 then
          -- Copy the page list — the marker findText below overwrites it
          for i = 1, #list do pages[i] = list[i] end
          needle_used = needle
          break
        end
      end
    end
    local target
    if #pages > 1 then
      -- The anchor phrase REPEATS. Bare "last match" mis-lands when the
      -- repeat sits inside the newest reply itself (device 2026-08-13: a
      -- duplicated sentence landed the reader on the second copy). Scope to
      -- the newest reply: its marker's last page bounds the anchor from
      -- below — take the FIRST match from there (the reply is generated
      -- linearly, the reader's spot is the earliest occurrence). No marker:
      -- the text is one answer whole (a streamed artifact, a first answer
      -- with nothing above it), counted from its first page.
      -- (the anchor's per-page matches, read before the marker search
      -- replaces the index)
      local index = box._search_index
      local mfound = box:findText("◉ KOAssistant:")
      local mlist = box._match_page_list
      local marker_page = mfound and mlist and #mlist > 0 and mlist[#mlist] or 1
      -- The occurrence the stream window counted (the reader's copy of a
      -- phrase that repeats inside the reply, the one the carry break was
      -- placed at): walk the pages from the marker's, summing each page's
      -- matches, until it is reached; past the count, the last page that
      -- holds the anchor (the sweep of 2026-11-06)
      local want = tonumber(self._stream_carry_occurrence) or 1
      local seen = 0
      for i = 1, #pages do
        if pages[i] >= marker_page then
          target = pages[i]
          local on_page = index and index[pages[i]]
          seen = seen + ((type(on_page) == "table" and #on_page > 0) and #on_page or 1)
          if seen >= want then break end
        end
      end
    end
    if not target and #pages > 0 then target = pages[#pages] end
    if box.clearSearch then
      box:clearSearch(true)
    else
      box.search_term, box._search_index, box._match_page_list = nil, nil, nil
      box.highlight_rects, box.highlight_text = nil, nil
    end
    box.page_number = painted_page
    logger.dbg("KOAssistant: stream-position carry md — target:", target or "none",
      "of", box.page_count, "needle chars:", needle_used and ulen(needle_used) or "none",
      "anchor:", anchor)
    if not target then return false end
    if target ~= painted_page then
      self.scroll_text_w:scrollToRatio((target - 0.5) / math.max(1, box.page_count or 1))
      logger.dbg("KOAssistant: stream-position carry md — landed page", box.page_number)
    end
    return true
  elseif self.scroll_text_w.moveCursorToCharPos and self.text then
    -- Searched in the text the widget shows (shownPlainText): the anchor is a
    -- run of plain words, the same in both. The anchor came from the
    -- newest reply, so search FROM its marker: first occurrence after it is
    -- the reader's spot — bare "last occurrence" mis-landed when the phrase
    -- repeated inside the reply itself (device 2026-08-13). A text with no
    -- marker is one answer whole: from its start. Then top-align the line —
    -- the same line-precise recipe as the marker landing.
    local shown = shownPlainText(self)
    local marker_byte = 1
    do
      local msearch = 1
      while true do
        local s = shown:find("◉ KOAssistant:", msearch, true)
        if not s then break end
        marker_byte = s
        msearch = s + 1
      end
    end
    -- the occurrence the stream window counted, from the label; past the
    -- count, the last copy found (the sweep of 2026-11-06)
    local last_byte
    local want = tonumber(self._stream_carry_occurrence) or 1
    local from = marker_byte
    for _n = 1, want do
      local s = shown:find(anchor, from, true)
      if not s then break end
      last_byte = s
      from = s + 1
    end
    if not last_byte then
      local search_start = 1
      while true do
        local s = shown:find(anchor, search_start, true)
        if not s then break end
        last_byte = s
        search_start = s + 1
      end
    end
    if not last_byte then
      logger.dbg("KOAssistant: stream-position carry txt — anchor not found")
      return false
    end
    local target_pos = Place.charOfByte(shown, last_byte)
    local tw = self.scroll_text_w.text_widget
    if tw and tw.lines_per_page and tw.vertical_string_list
        and #tw.vertical_string_list > 0 and self.scroll_text_w.scrollToRatio then
      local lines = tw.vertical_string_list
      local L = Place.lineOfChar(lines, target_pos)
      logger.dbg("KOAssistant: stream-position carry txt — line", L, "of", #lines, "to top")
      if L > tw.lines_per_page then
        topAlignLine(self.scroll_text_w, L)
      else
        self.scroll_text_w:scrollToRatio(0, false)
      end
    else
      logger.dbg("KOAssistant: stream-position carry txt — cursor to char", target_pos)
      self.scroll_text_w:moveCursorToCharPos(target_pos, 5)
    end
    return true
  end
  return false
end

function ChatGPTViewer:scrollToLastQuestion()
  if not (self.scroll_text_w and self.text) then return end
  -- Reading-position carry first: a paused stream's reader spot beats the
  -- reply anchor (consume-once slot; falls through when absent or unmatched)
  if self:landOnStreamPosition() then return end
  -- Anchor on the START of the newest reply (maintainer 2026-08-12): the
  -- question can sit at the bottom of its landing page, but the reply is what
  -- the reader came back for. Transcripts without a reply marker (edge/legacy)
  -- fall back to the user marker, then to the ratio estimate.
  local markers = { "◉ KOAssistant:", "▶ User:" }
  if self.render_markdown then
    local box = self.scroll_text_w.htmlbox_widget
    if box and box.findText and self.scroll_text_w.scrollToRatio then
      local painted_page = box.page_number
      local target, matched
      for _idx, marker in ipairs(markers) do
        local found = box:findText(marker)
        -- findText lands on the FIRST match from the current page and builds
        -- a sorted page index of every match — the newest turn is the tail
        local list = box._match_page_list
        target = found and list and #list > 0 and list[#list] or nil
        -- Drop the search state AND its visual highlight before repainting:
        -- findText's internal setPageNumber pre-highlights matches on the
        -- landing page (highlight_rects → gray darkenRect at the next paint),
        -- and clearSearch without the redraw arg clears state ONLY — on the
        -- short-chat path (no page change afterwards) the rects survived and
        -- painted the marker lines gray (device round 2026-08-12)
        if box.clearSearch then
          box:clearSearch(true)
        else
          box.search_term, box._search_index, box._match_page_list = nil, nil, nil
          box.highlight_rects, box.highlight_text = nil, nil
        end
        -- findText/setPageNumber change STATE only — the rendered page bitmap
        -- is cached, and dirtying just the scroll bar leaves it on screen
        -- (device round 2026-08-12). Restore the painted page and drive the
        -- jump through scrollToRatio, the one path with the full repaint
        -- recipe (freeBb + render + dirty the widget region).
        box.page_number = painted_page
        if target then
          matched = marker
          break
        end
      end
      -- With the spacer after the label (applyExchangePageBreaks), the reply
      -- itself opens the NEXT page: the label's page holds the question (B561)
      if target and matched == markers[1] and self._reply_break
          and box.page_count and target < box.page_count then
        target = target + 1
      end
      logger.dbg("KOAssistant: scrollToLastQuestion md — painted page", painted_page,
        "of", box.page_count, "target:", target or "none")
      if target then
        if target ~= painted_page then
          -- Mid-page ratio keeps the integer→ratio→integer round-trip off
          -- the float edge: 1 + floor(count * (target-0.5)/count) == target
          self.scroll_text_w:scrollToRatio((target - 0.5) / math.max(1, box.page_count or 1))
          logger.dbg("KOAssistant: scrollToLastQuestion md — landed page", box.page_number)
        end
        return
      end
    else
      logger.dbg("KOAssistant: scrollToLastQuestion md — findText/scrollToRatio unavailable, using ratio fallback")
    end
  elseif self.scroll_text_w.moveCursorToCharPos then
    -- The label is looked for in the text the widget shows (shownPlainText):
    -- its position in the transcript is another one, further off with every
    -- rule and bold word before it (the maintainer's report of 2026-11-13: a
    -- fifth reply opened five lines above its label)
    local shown = shownPlainText(self)
    local last_byte
    for _idx, marker in ipairs(markers) do
      local search_start = 1
      while true do
        local s = shown:find(marker, search_start, true)
        if not s then break end
        last_byte = s
        search_start = s + 1
      end
      if last_byte then break end
    end
    if last_byte then
      -- the line table counts UTF-8 CHARS, not bytes
      local target_pos = Place.charOfByte(shown, last_byte)
      local f = self.configuration and self.configuration.features
      local tw = self.scroll_text_w.text_widget
      if not (f and f.chat_exchange_page_breaks == false)
          and tw and tw.lines_per_page and tw.vertical_string_list
          and #tw.vertical_string_list > 0 and self.scroll_text_w.scrollToRatio then
        -- TXT mode: put a LINE at the top of the view (a line scroller can
        -- top any line — hard-page snapping only reached the screenful
        -- CONTAINING the marker, round-11 device round), through
        -- topAlignLine.
        local lines = tw.vertical_string_list
        local L = Place.lineOfChar(lines, target_pos)
        -- The reply's first line of TEXT, past the label and the blank line
        -- under it (an empty line has end_offset = offset - 1): the landed
        -- screen opens with the reply, the label and the question sit on the
        -- screen before (B561, 2026-11-06). Top-aligned whenever the widget
        -- can: it never scrolls past a full last screen (the right floor for
        -- a short tail), and a chat that fits one screen stays at the top.
        local R = L + 1
        while R < #lines and lines[R].end_offset
            and lines[R].end_offset < (lines[R].offset or 1) do
          R = R + 1
        end
        if R > #lines then R = L end
        logger.dbg("KOAssistant: scrollToLastQuestion txt — line", R, "of", #lines, "to top")
        topAlignLine(self.scroll_text_w, R)
      else
        -- Centered variant (count 5, TextViewer's find pattern) — the bare
        -- call scrolls MINIMALLY and parks the target on the BOTTOM line
        -- (device round 2026-08-12)
        logger.dbg("KOAssistant: scrollToLastQuestion txt — cursor to char", target_pos)
        self.scroll_text_w:moveCursorToCharPos(target_pos, 5)
      end
      return
    end
  end
  local ratio = self:calculateLastQuestionRatio()
  logger.dbg("KOAssistant: scrollToLastQuestion — ratio fallback", ratio)
  if self.scroll_text_w.scrollToRatio then
    self.scroll_text_w:scrollToRatio(ratio)
  elseif self.scroll_text_w.scrollToBottom and ratio >= 0.9 then
    self.scroll_text_w:scrollToBottom()
  end
end

--- Where a chat window that opens now starts: true = on its newest reply (the
--- only one of a chat with one answer included), false = at the top. A reply
--- that just came in is always landed on; a chat that is opened, new or from
--- the history, while Open Chats at Latest Reply is on. For the window's
--- `scroll_to_last_question`.
-- @param history the chat's messages (MessageHistory)
-- @param features table|nil the settings the window is shown with
-- @param is_reply boolean|nil whether the window shows a reply that just came in
-- @return boolean
function ChatGPTViewer.startsOnReply(history, features, is_reply)
  local answers = history and history.getAssistantTurnCount and history:getAssistantTurnCount() or 0
  if answers < 1 then return false end
  return is_reply == true or not (type(features) == "table" and features.scroll_to_last_message == false)
end

function ChatGPTViewer:onShow()
  UIManager:setDirty(self, function()
    return "partial", self.frame.dimen
  end)

  -- Land BEFORE the first paint: onShow fires synchronously inside
  -- UIManager:show (stack insert → setDirty → Show event, verified in
  -- frontend/ui/uimanager.lua) and the actual paint runs on the next UI
  -- cycle — so scroll state set HERE is what the first painted frame shows.
  -- The old scheduleIn(0.1) ran after that paint, so every landing was a
  -- visible second repaint — the e-ink "scrolls there after opening at the
  -- top" flash (device 2026-08-13). The scrollToRatio repaint recipe is
  -- harmless pre-paint: freeBb no-ops (nothing rendered yet), _render builds
  -- the target page, setDirty merges with show()'s own dirty. The carry
  -- anchor (consumed at init) routes even viewers that would not otherwise
  -- scroll — a FIRST streamed reply opens at the top, a streamed artifact
  -- view has no transcript markers.
  if self._initial_place then
    -- A window rebuilt for a rotation or a size toggle: where the reader was
    local place = self._initial_place
    self._initial_place = nil
    -- (no ratio: it was at its top)
    if place.ratio then self:restorePlace(place) end
  elseif self._stream_carry_anchor then
    -- The carry exists only when the reader deliberately scrolled away
    -- during the stream, so it outranks the exchange landing (2026-09-07:
    -- from the second reply on, scroll_to_last_question was tested first and
    -- the reading position was discarded while its page break stayed in
    -- the layout). On a miss the exchange landing is the fallback when set;
    -- a first reply keeps its natural landing (top) — this branch also
    -- serves viewers without transcript markers, e.g. streamed artifact text.
    if self.scroll_text_w and not self:landOnStreamPosition()
        and self.scroll_to_last_question then
      self:scrollToLastQuestion()
    end
  elseif self.scroll_to_last_question then
    if self.scroll_text_w then
      self:scrollToLastQuestion()
    end
  elseif self.scroll_to_bottom then
    if self.scroll_text_w then
      if self.render_markdown then
        self.scroll_text_w:scrollToRatio(1)
      else
        self.scroll_text_w:scrollToBottom()
      end
    end
  end

  return true
end

function ChatGPTViewer:onTapClose(arg, ges_ev)
  if ges_ev.pos:notIntersectWith(self.frame.dimen) then
    self:onClose()
  end
  return true
end

function ChatGPTViewer:onMultiSwipe(arg, ges_ev)
  -- For consistency with other fullscreen widgets where swipe south can't be
  -- used to close and where we then allow any multiswipe to close, allow any
  -- multiswipe to close this widget too.
  self:onClose()
  return true
end

function ChatGPTViewer:expandToFullView()
  -- Regenerate text from message history with prefixes (compact_view=false)
  -- This is needed because the original text was generated without prefixes
  local expanded_text = self.text
  local expanded_config = nil  -- Will hold config with compact_view=false
  if self._message_history and self.configuration then
    -- Create a config copy with compact_view=false to regenerate with prefixes
    expanded_config = {}
    for k, v in pairs(self.configuration) do
      if type(k) == "string" and k:match("^_rerun_") then
        -- Live ui/plugin/action handles: keep by reference — a shallow clone loses
        -- metatables (class methods like getCombinedLanguages vanish)
        expanded_config[k] = v
      elseif type(v) == "table" then
        expanded_config[k] = {}
        for k2, v2 in pairs(v) do
          expanded_config[k][k2] = v2
        end
      else
        expanded_config[k] = v
      end
    end
    -- Reset ALL compact-mode settings so expanded view works correctly
    if expanded_config.features then
      expanded_config.features.compact_view = false
      expanded_config.features.dictionary_view = false
      expanded_config.features.minimal_buttons = false
      -- (from here on it is a chat, whatever answer it began with)
      expanded_config.features._dictionary_action = nil
      expanded_config.features.translate_view = false
      expanded_config.features.simple_view = false
      expanded_config.features.translate_hide_quote = false
      expanded_config.features.hide_highlighted_text = false
      -- Reset streaming to use large dialog (user's default setting)
      -- This is critical for replies after expand to use the full streaming dialog
      expanded_config.features.large_stream_dialog = true
      -- Reset the streaming toggle itself: minimal-popup dispatch (and the
      -- translate/dictionary per-view streaming settings) force
      -- enable_streaming=false on this config, but this is the FULL chat view
      -- now — replies follow the global streaming setting again. Without this,
      -- every reply after expand silently blocks non-streaming forever.
      -- Read the global rather than nil'ing: nil reads as "on" everywhere
      -- (`enable_streaming ~= false`), which would switch streaming back on for
      -- someone who deliberately keeps it off.
      local plug = self._plugin or self.configuration._rerun_plugin
      local gf = plug and plug.settings and plug.settings:readSetting("features")
      if gf and gf.enable_streaming == false then
        expanded_config.features.enable_streaming = false
      else
        expanded_config.features.enable_streaming = nil
      end
      -- The other two minimal-popup transients are dispatch-scoped too: without
      -- clearing them, replies from this viewer keep the popup's one-line notice
      -- as their loading label, and the flag stays live on the chat's config.
      expanded_config.features.loading_message = nil
      expanded_config.features._minimal_popup_eligible = nil
      -- Remove __SKIP__ storage_key so expanded chats become saveable
      -- Dictionary/translate chats with "Don't Save" can be saved after expanding
      if expanded_config.features.storage_key == "__SKIP__" then
        expanded_config.features.storage_key = nil
        -- Mark as expanded from skip so save button shows "Save" (not "Autosaved")
        -- until the user explicitly saves or a reply triggers auto-save
        expanded_config.features.expanded_from_skip = true
      end
      -- Enable debug display after expand (follows global setting)
      -- Compact view hides debug, but expanded view can show it
    end
    -- Regenerate text with prefixes
    expanded_text = self._message_history:createResultText(self.original_highlighted_text, expanded_config)
  end

  -- Collect current state
  -- Use expanded_config (with compact_view=false) so debug toggle and other features work correctly
  local config_for_full_view = expanded_config or self.configuration

  -- Get the message history - could be stored as _message_history or original_history
  local message_history = self._message_history or self.original_history

  local current_state = {
    text = expanded_text,  -- Use regenerated text with prefixes
    title = self.title,
    title_multilines = self.title_multilines,
    title_shrink_font_to_fit = self.title_shrink_font_to_fit,
    -- CRITICAL: Set BOTH property names for compatibility
    -- _message_history is used by expandToFullView for text regeneration
    -- original_history is used by toggleDebugDisplay, toggleHighlightVisibility, and other features
    _message_history = message_history,
    original_history = message_history,
    original_highlighted_text = self.original_highlighted_text,
    configuration = config_for_full_view,
    onAskQuestion = self.onAskQuestion,
    save_callback = self.save_callback,
    export_callback = self.export_callback,
    tag_callback = self.tag_callback,
    pin_callback = self.pin_callback,
    star_callback = self.star_callback,
    get_pin_state = self.get_pin_state,
    get_star_state = self.get_star_state,
    close_callback = self.close_callback,
    add_default_buttons = true,
    render_markdown_override = self.render_markdown,
    markdown_font_size = self.markdown_font_size,
    text_align = self.text_align,
    show_debug_in_chat = self.show_debug_in_chat,
    hide_highlighted_text = false,  -- Show highlighted text in full view
    -- Thread plugin/ui like the rotation recreate_func does — a second expand
    -- hop otherwise loses every self._plugin/_ui-dependent feature (and the
    -- streaming reset silently misresolves)
    _plugin = self._plugin,
    _ui = self._ui,
    _recreate_func = self._recreate_func,
    settings_callback = self.settings_callback,
    update_debug_callback = self.update_debug_callback,
    selection_data = self.selection_data,  -- Preserve for "Save to Note" feature
    -- Explicitly disable compact/dictionary modes
    compact_view = false,
    dictionary_view = false,
    minimal_buttons = false,
  }

  -- Close current viewer
  UIManager:close(self)

  -- Schedule creation of full viewer to ensure proper cleanup
  UIManager:scheduleIn(0.1, function()
    -- Create close callback that properly clears global reference for THIS viewer
    local original_close_callback = current_state.close_callback
    current_state.close_callback = function()
      if _G.ActiveChatViewer then
        _G.ActiveChatViewer = nil
      end
      if original_close_callback then
        original_close_callback()
      end
    end

    local full_viewer = ChatGPTViewer:new(current_state)

    -- CRITICAL: Set global reference so reply callbacks can find this viewer
    -- Without this, updateViewer() checks fail and replies don't show
    _G.ActiveChatViewer = full_viewer
    UIManager:show(full_viewer)
  end)
end

function ChatGPTViewer:onClose()
  UIManager:close(self)
  if self.close_callback then
    self.close_callback()
  end
  return true
end

--- Long press on a default button (Close and its row): close this viewer AND
--- every popup it sits on (dictionary windows, the highlight menu) back to the
--- page in one gesture. The reference plugin's HoldClose (parity audit 2.2,
--- 2026-09-07); `default_hold_callback` was wired on the buttons and never set.
function ChatGPTViewer:holdClose()
  self:onClose()
  local ok, DictQuickLookup = pcall(require, "ui/widget/dictquicklookup")
  if ok and type(DictQuickLookup) == "table" and type(DictQuickLookup.window_list) == "table" then
    for i = #DictQuickLookup.window_list, 1, -1 do
      local w = DictQuickLookup.window_list[i]
      if w and w.onClose then w:onClose() end
    end
  end
  local ui = self._plugin and self._plugin.ui
  if ui and ui.highlight and ui.highlight.onClose then
    ui.highlight:onClose()
  end
end

function ChatGPTViewer:onSwipe(arg, ges)
  if ges.pos:intersectWith(self.textw.dimen) then
    local direction = BD.flipDirectionIfMirroredUILayout(ges.direction)
    if direction == "west" then
      self.scroll_text_w:scrollText(1)
      return true
    elseif direction == "east" then
      self.scroll_text_w:scrollText(-1)
      return true
    else
      -- trigger a full-screen HQ flashing refresh
      UIManager:setDirty(nil, "full")
      -- a long diagonal swipe may also be used for taking a screenshot,
      -- so let it propagate
      return false
    end
  end
  -- Let our MovableContainer handle swipe outside of text
  return self.movable:onMovableSwipe(arg, ges)
end

-- The following handlers are similar to the ones in DictQuickLookup:
-- we just forward to our MoveableContainer the events that our
-- TextBoxWidget has not handled with text selection.
function ChatGPTViewer:onHoldStartText(_, ges)
  -- Forward Hold events not processed by TextBoxWidget event handler
  -- to our MovableContainer
  return self.movable:onMovableHold(_, ges)
end

function ChatGPTViewer:onHoldPanText(_, ges)
  -- Forward Hold events not processed by TextBoxWidget event handler
  -- to our MovableContainer
  -- We only forward it if we did forward the Touch
  if self.movable._touch_pre_pan_was_inside then
    return self.movable:onMovableHoldPan(arg, ges)
  end
end

function ChatGPTViewer:onHoldReleaseText(_, ges)
  -- Forward Hold events not processed by TextBoxWidget event handler
  -- to our MovableContainer
  return self.movable:onMovableHoldRelease(_, ges)
end

-- These 3 event processors are just used to forward these events
-- to our MovableContainer, under certain conditions, to avoid
-- unwanted moves of the window while we are selecting text in
-- the definition widget.
function ChatGPTViewer:onForwardingTouch(arg, ges)
  -- This Touch may be used as the Hold we don't get (for example,
  -- when we start our Hold on the bottom buttons)
  if not ges.pos:intersectWith(self.textw.dimen) then
    return self.movable:onMovableTouch(arg, ges)
  else
    -- Ensure this is unset, so we can use it to not forward HoldPan
    self.movable._touch_pre_pan_was_inside = false
  end
end

function ChatGPTViewer:onForwardingPan(arg, ges)
  -- We only forward it if we did forward the Touch or are currently moving
  if self.movable._touch_pre_pan_was_inside or self.movable._moving then
    return self.movable:onMovablePan(arg, ges)
  end
end

function ChatGPTViewer:onForwardingPanRelease(arg, ges)
  -- The mouse wheel scrolls (a computer), as in KOReader's own text window
  if ges.from_mousewheel and ges.relative and ges.relative.y then
    if ges.relative.y ~= 0 then
      self.scroll_text_w:scrollText(ges.relative.y < 0 and 1 or -1)
    end
    return true
  end
  -- We can forward onMovablePanRelease() does enough checks
  return self.movable:onMovablePanRelease(arg, ges)
end

--- One word opens the dictionary, a selection the popup. The text decides:
--- the HTML widget passes no indices, and the plain-text widget's are the
--- word's first and last character (never equal for a word of two letters).
--- A CJK clause carries no spaces, so one whitespace token was one "word" and
--- a quick drag over the clause looked the whole clause up: a run of more
--- than four CJK characters is a selection, not a word.
function ChatGPTViewer.isSingleWord(text)
  return ChatGPTViewer.wordUnits(text) == 1
end

--- How many words a selection is, for the word-or-passage rule: one for
--- every run of non-space characters, and a run that holds CJK characters
--- counts one for every four of them (such text has no spaces between its
--- words). 0 for no text.
function ChatGPTViewer.wordUnits(text)
  if type(text) ~= "string" then return 0 end
  local units = 0
  for token in text:gmatch("%S+") do
    local cjk = 0
    for _c in token:gmatch("[\227-\237][\128-\191][\128-\191]") do cjk = cjk + 1 end
    units = units + math.max(1, math.ceil(cjk / 4))
  end
  return units
end

-- Characters that are no letters, as inclusive code point ranges: digits,
-- punctuation, marks that only sit on a letter, symbols, and the private
-- ranges fonts put their own glyphs in. Not a Unicode table: the blocks a
-- held "word" without a letter is made of in the scripts readers use.
local NO_LETTER = {
  { 0x0080, 0x00BF }, { 0x00D7, 0x00D7 }, { 0x00F7, 0x00F7 },
  { 0x02B9, 0x036F },                     -- modifier marks, combining marks
  { 0x0591, 0x05C7 },                     -- Hebrew points and marks
  { 0x0600, 0x061F },                     -- Arabic signs and punctuation
  { 0x064B, 0x066D }, { 0x0670, 0x0670 }, -- Arabic marks, digits, number signs
  { 0x06D4, 0x06D4 }, { 0x06D6, 0x06ED }, -- Arabic full stop, Quranic marks, the end of an ayah
  { 0x06F0, 0x06F9 },                     -- Eastern Arabic digits
  { 0x0964, 0x096F }, { 0x09E6, 0x09EF }, { 0x0A66, 0x0A6F }, { 0x0AE6, 0x0AEF },
  { 0x0BE6, 0x0BEF }, { 0x0C66, 0x0C6F }, { 0x0CE6, 0x0CEF }, { 0x0D66, 0x0D6F },
  { 0x0E50, 0x0E5B }, { 0x0F20, 0x0F33 }, -- the Indic scripts', Thai and Tibetan digits
  { 0x2000, 0x2BFF }, { 0x2E00, 0x2E7F }, -- punctuation, symbols, arrows, shapes
  { 0x3000, 0x303F },                     -- CJK punctuation
  { 0xE000, 0xF8FF },                     -- private use (a font's own glyphs)
  { 0xFD3E, 0xFD3F },                     -- ornate parentheses
  { 0xFE00, 0xFE6F }, { 0xFF00, 0xFF20 }, { 0xFF3B, 0xFF40 }, { 0xFF5B, 0xFF65 },
  { 0xFFF0, 0xFFFF },
  { 0x1D7CE, 0x1D7FF }, { 0x1F000, 0x1FAFF }, { 0xF0000, 0x10FFFF },
}

--- Whether a text holds at least one letter: something a dictionary action
--- can be asked about. A number, a mark, a symbol or a glyph from a font's
--- private range alone is none ("12", "٢", "﴿٧﴾", "—"). Pure. The dictionary
--- bypass leaves such a "word" to KOReader's own lookup (main.lua).
--- @param text string|nil
--- @return boolean
function ChatGPTViewer.hasLetter(text)
  if type(text) ~= "string" then return false end
  if text:find("%a") then return true end
  for ch in text:gmatch("[\194-\244][\128-\191]*") do
    local b1 = ch:byte(1)
    local code
    if b1 < 0xE0 then
      code = (b1 % 0x20) * 0x40 + ((ch:byte(2) or 0x80) % 0x40)
    elseif b1 < 0xF0 then
      code = (b1 % 0x10) * 0x1000 + ((ch:byte(2) or 0x80) % 0x40) * 0x40 + ((ch:byte(3) or 0x80) % 0x40)
    else
      code = (b1 % 0x08) * 0x40000 + ((ch:byte(2) or 0x80) % 0x40) * 0x1000
        + ((ch:byte(3) or 0x80) % 0x40) * 0x40 + ((ch:byte(4) or 0x80) % 0x40)
    end
    local letter = true
    for _i, range in ipairs(NO_LETTER) do
      if code >= range[1] and code <= range[2] then
        letter = false
        break
      end
    end
    if letter then return true end
  end
  return false
end

--- Whether a selection is looked up as a word (the dictionary flow) and not
--- handled as a passage: one word, or up to the number of words the reader
--- set (features.short_selection_words: Look Up Short Selections;
--- off = one). THE rule for a selection in the book (the highlight
--- menu's wrapper in main.lua), a selection inside a KOAssistant window or
--- one of KOReader's viewers, and the rows that open KOReader's dictionary.
function ChatGPTViewer.countsAsWord(text, features)
  local limit = tonumber(features and features.short_selection_words) or 1
  if limit < 1 then limit = 1 end
  local units = ChatGPTViewer.wordUnits(text)
  return units >= 1 and units <= limit
end

--- KOReader's own dictionary window for a word, whatever the dictionary
--- bypass and the X-Ray intercept are set to: the door from KOAssistant's
--- answers back to the dictionaries the reader installed. The mark is the one
--- the bypass's wrapper reads for a pick of KOReader's dictionary by name (it
--- hands that one lookup to KOReader's own function); cleared here as well,
--- for a reader with no wrapper installed.
--- @param word string
--- @param ui table|nil the caller's UI (the live reader or file browser is used where there is one)
--- @param selection table|nil the passage in the book the answer belongs to
---   ({ pos0, pos1, text, ... }): KOReader's window can then keep its own
---   definition on it ("+Note"; DictButtons.takeKeepSelection takes it over
---   when the window is built, which is after this call returns)
--- @param window table|nil what window the word stands in, for an answer about
---   a word of a window (its run's `_window_chat`): KOReader's window then
---   knows the word's sentence as after a lookup from there (B1161)
--- @return boolean whether a lookup was started
function ChatGPTViewer.lookupNative(word, ui, selection, window)
  local live = ChatGPTViewer.liveUI(ui)
  local dict = live and live.dictionary
  if not dict or type(word) ~= "string" or not word:find("%S") then return false end
  window = ChatGPTViewer.windowAt(window, nil, word)
  if window and type(dict.cleanSelection) == "function" then window.looked_up = dict:cleanSelection(word) end
  dict._koassistant_explicit_dictionary = true
  local ok, err = require("koassistant.ui.dict_buttons").withMarks(dict, {
    _koassistant_keep_selection = type(selection) == "table" and selection or nil,
    _koassistant_non_reader_lookup = window ~= nil or nil,
    _koassistant_lookup_window = window,
  }, function() dict:onLookupWord(word, false) end)
  dict._koassistant_explicit_dictionary = nil
  if not ok then error(err, 0) end
  return true
end

--- The word this answer is about, as text: what was selected. A word picked as a
--- picture (Select from Page Image, B085) goes by a label that is no word: there it is the
--- headword the answer begins with, or nil.
function ChatGPTViewer:aboutWord()
  local text = self.original_highlighted_text
  local Pictures = require("koassistant.request.pictures")
  local picked = Pictures.passage(self.configuration and self.configuration.features, text)
  if not picked then return text end
  local history = self.original_history or self._message_history
  local messages = history and history:getMessages() or {}
  for _i, msg in ipairs(messages) do
    if msg.role == "assistant" then return Pictures.headword(picked.record, msg.content) end
  end
  return nil
end

--- The word this answer is about, added to KOReader's Vocabulary builder by
--- hand: the +Vocab button of the dictionary windows and the row of the minimal
--- popup's mark (B827). The builder is handed the word alone and reads the
--- sentence around it itself, from the selection KOReader holds at that moment
--- (B823), which is long gone when a reader taps here: where this window knows
--- the word's place in the book (`selection_data`) and KOReader holds no
--- selection, the place is lent to it for that one call, so the word is stored
--- with its sentence (B582).
--- @return boolean added, string the word as stored, or "unavailable" (no builder)
function ChatGPTViewer:addToVocabulary()
  local word = self:aboutWord()
  if type(word) ~= "string" or word == "" then return false end
  local reader_ui = require("apps/reader/readerui").instance
  -- The builder is a plugin: with it disabled nothing takes the event.
  -- KOReader registers a plugin on the reader under its FOLDER name
  -- (PluginLoader overwrites the module's own `name`), so the
  -- Vocabulary builder is ui.vocabbuilder, never ui.vocabulary_builder
  if not (reader_ui and reader_ui.vocabbuilder) then return false, "unavailable" end
  -- KOReader's own lookups clean the word first (edge punctuation, a
  -- possessive 's, an elision); a run from the highlight menu hands
  -- the raw selection over, so clean it before it is stored
  if reader_ui.dictionary then
    word = reader_ui.dictionary:cleanSelection(word)
  end
  local book_title = (reader_ui.doc_props and reader_ui.doc_props.display_title) or _("AI Dictionary lookup")
  local place = self.selection_data
  local hl = reader_ui.highlight
  local lent = false
  -- (KOReader has no words at a picked part of a page: nothing to read a sentence from)
  if hl and hl.selected_text == nil and type(place) == "table" and place.pos0 and place.pos1
      and not (type(place.pos0) == "table" and place.pos0.picked) then
    hl.selected_text = { text = place.text or self.original_highlighted_text, pos0 = place.pos0, pos1 = place.pos1 }
    lent = true
  end
  local Event = require("ui/event")
  local ok, problem = pcall(reader_ui.handleEvent, reader_ui, Event:new("WordLookedUp", word, book_title, true))
  -- KOReader reads a tap while it holds a selection as that selection's end:
  -- the place goes back before anything else can happen
  if lent then hl.selected_text = nil end
  if not ok then error(problem, 0) end
  self._vocab_word_added = true
  return true, word
end

--- The row that adds the word to the Vocabulary builder, for a menu that
--- belongs to this answer (the minimal popup's mark): a dictionary answer
--- about a word, with the builder there, the word not added yet. nil otherwise.
--- @return table|nil { text, callback }
function ChatGPTViewer:vocabularyRow()
  local features = self.configuration and self.configuration.features or {}
  if self:noteKind() ~= "dictionary" then return nil end
  if features.vocab_word_auto_added or self._vocab_word_added then return nil end
  if not ChatGPTViewer.countsAsWord(self:aboutWord(), features) then return nil end
  local reader_ui = require("apps/reader/readerui").instance
  if not (reader_ui and reader_ui.vocabbuilder) then return nil end
  return {
    text = _("Add to vocabulary builder"),
    callback = function()
      local added, word = self:addToVocabulary()
      if added then
        UIManager:show(Notification:new{
          text = T(_("Added '%1' to vocabulary"), word),
          timeout = 2,
        })
      end
    end,
  }
end

--- The row that opens KOReader's dictionary for what an answer is about, where
--- that text counts as a word (one name on every surface that offers it: the
--- dictionary windows' action list, the minimal popup's mark, a saved note's
--- menu). nil for a passage, or with no dictionary to open.
--- @param features table|nil the answer's own
--- @param selection table|nil the passage the answer belongs to (lookupNative)
--- @return table|nil { text, callback }
function ChatGPTViewer.nativeDictionaryRow(word, features, ui, selection)
  if not ChatGPTViewer.countsAsWord(word, features) then return nil end
  local live = ChatGPTViewer.liveUI(ui)
  if not (live and live.dictionary) then return nil end
  return {
    text = _("Open KOReader's dictionary"),
    callback = function() ChatGPTViewer.lookupNative(word, ui, selection, features and features._window_chat) end,
  }
end

--- @param elsewhere table|nil the selection was made in another window that
---   shows this chat's text (the minimal popup, which hands every selection
---   here so both windows do the same with one): { clear_highlight = that
---   window's }. This window's reply box is not on screen then, so the
---   selection popup has no Add to reply.
function ChatGPTViewer:handleTextSelection(text, hold_duration, start_idx, end_idx, to_source_index_func, elsewhere)
  if self.text_selection_callback then
    self.text_selection_callback(text, hold_duration, start_idx, end_idx, to_source_index_func)
    return
  end

  if ChatGPTViewer.countsAsWord(text, self.configuration and self.configuration.features)
      and not ChatGPTViewer.isLongHold(hold_duration) then
    -- A word (one, or up to the reader's number) + short hold: dictionary lookup
    local ui = ChatGPTViewer.liveUI(self._ui or (self.configuration and self.configuration._rerun_ui))
    if ui and ui.dictionary then
      -- Carry this chat's book so a bypass / dict-popup X-Ray lookup targets
      -- it, not whatever the reader has open (device 2026-08-13)
      local book = self.configuration and self.configuration.document_path
      if book == "__GENERAL_CHATS__" or book == "__LIBRARY_CHATS__" then book = nil end
      -- The bypass's answer is shown beside the word where it stands in this
      -- window, the word kept marked meanwhile (B819); a lookup nobody takes
      -- over (KOReader's own dictionary) clears the mark at once, as before
      local clear = elsewhere and elsewhere.clear_highlight or function() self:clearTextHighlight() end
      local boxes = elsewhere and elsewhere.boxes
      if not elsewhere then boxes = ChatGPTViewer.selectionBoxes(self:_selectionWidget()) end
      -- (what this window is and what stands around the word: a run that
      -- takes the lookup over gets the word's sentence from here, B857)
      local widget = (elsewhere and elsewhere.widget) or (not elsewhere and self:_selectionWidget() or nil)
      if not ChatGPTViewer.lookupFromWindow(ui.dictionary, ChatGPTViewer.windowSelection(boxes, clear), function()
        ui.dictionary:onLookupWord(text)
      end, ChatGPTViewer.windowAt(ChatGPTViewer.windowDescription(self), widget, text), nil, book) then
        clear()
      end
      return
    end
  end

  -- 2+ words, or single word + long hold: show selection popup
  self:showTextSelectionPopup(text, elsewhere)
end

function ChatGPTViewer:showTextSelectionPopup(text, elsewhere)
  local ui = self._ui or (self.configuration and self.configuration._rerun_ui)
  local document_path = ChatGPTViewer.ownerPath(self)
  local plugin = self._plugin
  local self_ref = self

  local ReplyQuote = require("koassistant.ui.reply_quote")
  local add_to_reply
  if not elsewhere and ReplyQuote.eligible(self) then
    add_to_reply = function(selected_text)
      self_ref:addSelectionToReply(selected_text)
    end
  end
  ChatGPTViewer.buildTextSelectionPopup(text, {
    ui = ui,
    plugin = plugin,
    document_path = document_path,
    configuration = self.configuration,
    append_to_notebook = function(selected_text)
      self_ref:appendSelectionToNotebook(selected_text)
    end,
    add_to_reply = add_to_reply,
    save_selection = (self.canKeepNote and self:canKeepNote()) and function(selected_text)
      self_ref:keepPartAsNote(selected_text)
    end or nil,
    clear_highlight = elsewhere and elsewhere.clear_highlight or function()
      self_ref:clearTextHighlight()
    end,
    -- where the selection stands on the screen (B819): this window's own, or
    -- the other window's that showed this chat's text
    selection_boxes = (elsewhere and elsewhere.boxes)
      or (not elsewhere and ChatGPTViewer.selectionBoxes(self:_selectionWidget()) or nil),
    -- the widget that draws the text and its selection (Select, Select all: B841)
    text_widget = (elsewhere and elsewhere.widget) or (not elsewhere and self:_selectionWidget() or nil),
    -- what this window is, for a chat about the selection (B824)
    window = ChatGPTViewer.windowDescription(self),
  })
end

-- (the marks the plain-text widget takes out itself: bold on and off)
local function withoutMarks(plain)
  return (plain:gsub("\239\191[\177-\179]", ""))
end

-- An answer's text as plain words: the Markdown taken out
local function plainWords(text)
  local ok, plain = pcall(stripMarkdown, text or "")
  return withoutMarks(ok and type(plain) == "string" and plain or (text or ""))
end

--- This window's text as plain words (the Plain Text view's own, else the
--- Markdown taken out), for a chat about a selection made in it
function ChatGPTViewer:windowText()
  local AnswerLinks = require("koassistant.ui.answer_links")
  -- (without the lines under its answers, which are no words of the chat)
  local named = AnswerLinks.has(self.text)
  local text = named and AnswerLinks.without(self.text) or self.text
  local tw = self.scroll_text_w and self.scroll_text_w.text_widget
  if tw and type(tw.text) == "string" then return named and withoutMarks(self:_plainText(text)) or tw.text end
  return plainWords(text)
end

--- What this window is, as a chat about text selected in it needs it
--- (koassistant/ui/window_chat.lua): a chat or a saved result, its text, and
--- the kinds of the reader's data that text was made from (what the chat was
--- given; a saved result's stamps).
function ChatGPTViewer:windowDescription()
  -- (a window built to draw something else says what it is: an entry of the
  -- reader's dictionary in the Minimal Popup, B832)
  if type(self.describe_window) == "function" then return self.describe_window() end
  local self_ref = self
  local window = { text = function() return ChatGPTViewer.windowText(self_ref) end }
  if self.simple_view then
    window.kind = "saved_result"
    window.title = self.cache_type_name or self.title
    if self._artifact_file and self._artifact_key then
      local ok, entry = pcall(function()
        return require("koassistant.artifacts.action_cache").get(self_ref._artifact_file, self_ref._artifact_key)
      end)
      if ok and type(entry) == "table" then
        window.kinds = require("koassistant.request.privacy_gates").stampedList(entry)
      end
    end
    -- (a whole X-Ray: what other books of the group gave to it, B1027)
    local made = self.text_made
    if made then
      window.made = { text = made.text, books = made.books,
        without = function(files, unnamed) return plainWords(made.without(files, unnamed)) end }
    end
  else
    window.kind = "chat"
    local history = self._message_history or self.original_history
    window.kinds = type(history) == "table" and history.data_kinds or nil
    -- (who answered this chat: its text is nothing new to that provider,
    -- WindowChat.knownTo)
    window.provider = type(history) == "table" and history.provider or nil
  end
  return window
end

--- The widget that draws this window's text and its selection
-- (ScrollHtmlWidget holds htmlbox_widget, ScrollTextWidget text_widget)
function ChatGPTViewer:_selectionWidget()
  local scroll = self.scroll_text_w
  return scroll and (scroll.htmlbox_widget or scroll.text_widget) or nil
end

--- Clear text selection highlight from the scroll widget
function ChatGPTViewer:clearTextHighlight()
  local inner = self:_selectionWidget()
  if inner and inner.clearHighlight then
    if inner:clearHighlight() then
      inner:redrawHighlight()
    end
  end
end

--- The selection a text widget shows, as rectangles on the screen, top one
--- first: what an answer about text selected INSIDE a window stands beside
--- (B819; in the book the selection's own boxes serve). Both of KOReader's
--- text widgets, the plain one and the HTML one, keep the rectangles they
--- darken (`highlight_rects`, in their own coordinates); a KOReader older
--- than 2025.04 keeps the hold's two points alone, which give the lines the
--- finger touched. Pure.
--- @param inner table|nil the text widget itself (not its scrolling container)
--- @param line_h number|nil a line's height where the widget does not say (the two-point case)
--- @return table|nil { { x, y, w, h }, ... }; nil = the place is not known
function ChatGPTViewer.selectionBoxes(inner, line_h)
  local d = type(inner) == "table" and inner.dimen or nil
  if type(d) ~= "table" or type(d.x) ~= "number" or type(d.y) ~= "number" then return nil end
  local out = {}
  if type(inner.highlight_rects) == "table" then
    for _idx, r in ipairs(inner.highlight_rects) do
      if type(r) == "table" and type(r.x) == "number" and type(r.y) == "number"
          and type(r.w) == "number" and type(r.h) == "number" and r.w > 0 and r.h > 0 then
        out[#out + 1] = { x = d.x + r.x, y = d.y + r.y, w = r.w, h = r.h }
      end
    end
  end
  if #out == 0 then
    local a, b = inner.hold_start_pos, inner.hold_end_pos
    local w = tonumber(d.w)
    if type(a) ~= "table" or type(b) ~= "table" or type(a.y) ~= "number" or type(b.y) ~= "number"
        or not w or w <= 0 then
      return nil
    end
    local h = tonumber(inner.line_height_px) or tonumber(line_h) or 0
    if h <= 0 then return nil end
    for _idx, point in ipairs({ a, b }) do
      out[#out + 1] = { x = d.x, y = d.y + math.floor(point.y - h / 2), w = w, h = h }
    end
  end
  table.sort(out, function(p, q)
    if p.y ~= q.y then return p.y < q.y end
    return p.x < q.x
  end)
  return out
end

--- A selection made inside a window, for the run or the lookup it starts:
--- where it stands on the screen, and the ONE way its mark in that window
--- comes off. Whoever ends up with it calls `clear` (the dispatch for a run
--- that is no popup run, the popup that shows the answer when it closes, the
--- full window that opens instead, a run that ends with no answer), any
--- number of times. nil where the place is not known: the caller then clears
--- the mark at once, as every window did before.
--- @param boxes table|nil ChatGPTViewer.selectionBoxes'
--- @param clear function|nil takes the window's mark off
--- @return table|nil { boxes, clear }
function ChatGPTViewer.windowSelection(boxes, clear)
  if type(boxes) ~= "table" or #boxes == 0 then return nil end
  local done = false
  return {
    boxes = boxes,
    clear = function()
      if done then return end
      done = true
      -- (the window may be gone by now, rebuilt for a turned screen while
      -- the answer was on its way: its mark went with it, and a clear that
      -- fails must not take the answer's own window down)
      if clear then
        local ok, err = pcall(clear)
        if not ok then logger.dbg("KOAssistant: a window's selection mark was not cleared:", tostring(err)) end
      end
    end,
  }
end

--- A window's description for ONE selection in it: what the window handed
--- over, plus the words its text widget shows right before and right after
--- the selection (B857). A window's text can hold the selected words more
--- than once (a held word, mostly); the neighbours say which place the
--- finger was on, so the sentence sent along as context is that one's. A
--- copy: the window's own table is the window's.
--- @param window table|nil
--- @param inner table|nil the widget that draws the text and its selection
--- @param word string|nil the selected text, where the description is handed
---   on with a lookup (it is then good for that word alone)
--- @return table|nil
function ChatGPTViewer.windowAt(window, inner, word)
  if type(window) ~= "table" then return nil end
  local at = {}
  for k, v in pairs(window) do at[k] = v end
  -- (with no widget at hand the description keeps the neighbours it has)
  if inner then at.around = require("koassistant.ui.selection_extend").around(inner) end
  -- (handed on with a lookup: for that word, now)
  at.for_word = word
  at.at = word and os.time() or nil
  return at
end

--- A dictionary lookup of text selected inside a window: the reader's
--- dictionary flow is told where the text stands (`_koassistant_lookup_place`,
--- which the dictionary bypass takes for its run: main.lua), for this one
--- call, whatever the lookup does, and what window it stands in
--- (`_koassistant_lookup_window`, ChatGPTViewer.windowAt's: the bypass's run,
--- or a button of KOReader's dictionary window that opens for the word, gets
--- the word's sentence from that window's text, B857). The description stays
--- on the dictionary module for a lookup that becomes KOReader's own window,
--- which takes it over when its buttons are built; main.lua's wrappers drop
--- what nobody took. The same way go that the word stood in a window and not on
--- the page (`_koassistant_non_reader_lookup`), and whose window it is (`book`):
--- all of it is written here, for this one lookup (DictButtons.withMarks).
--- @param dict table the dictionary module the lookup goes through
--- @param selection table|nil ChatGPTViewer.windowSelection's
--- @param lookup function starts the lookup
--- KOReader looks the word up off the main loop and is handed the word
--- alone: where the word stands goes along too (`_koassistant_lookup_spot`,
--- for this word, now), for the definition shown beside it in the Minimal
--- Popup (DictPopup.take, B832), and is dropped when a run takes the lookup.
--- @param window table|nil ChatGPTViewer.windowAt's
--- @param word string|nil the selected word, where no window description says it
--- @param book string|nil the window's own book, where the window knows it (else
---   the windows under it say: AskGPT:_lookupOwner)
--- @return boolean a run took the selection over: it takes the window's mark
---   off when it ends. false = nobody did (KOReader's own dictionary window,
---   an X-Ray card, no place known): the mark is still the caller's
function ChatGPTViewer.lookupFromWindow(dict, selection, lookup, window, word, book)
  dict._koassistant_lookup_place = selection
  word = word or (type(window) == "table" and window.for_word) or nil
  -- (the window that answers knows the word as KOReader cleaned it: "brass" of
  -- a selected "brass,", B1160)
  if type(window) == "table" and type(window.for_word) == "string" and type(dict.cleanSelection) == "function" then
    window.looked_up = dict:cleanSelection(window.for_word)
  end
  local ok, err = require("koassistant.ui.dict_buttons").withMarks(dict, {
    _koassistant_non_reader_lookup = true,
    _koassistant_lookup_book = book,
    _koassistant_lookup_window = window,
    _koassistant_lookup_spot = selection and type(word) == "string"
      and { boxes = selection.boxes, word = word, at = os.time() } or nil,
  }, lookup)
  local taken = selection ~= nil and dict._koassistant_lookup_place == nil
  dict._koassistant_lookup_place = nil
  if taken then dict._koassistant_lookup_spot = nil end
  if not ok then error(err, 0) end
  return taken
end

--- The configuration a run started from a window's selection menu goes out
--- with: the reader's settings as they are NOW, on a copy of the run's own
--- (B820). The window's configuration is the copy its own request was made
--- with: a run built on it went out with the Minimal Popup's view, the
--- translator and the model of the moment that chat was started, whatever the
--- reader had changed since with the chat open (its gear leads to Quick
--- Settings), and after a reply on a model of the chat's own it went to that
--- model. Nothing of the window is needed: the text is the selection's, and
--- the run is a new one, as a highlight action's is (the same copy and scrub
--- as the highlight bypass's).
--- @param plugin table|nil the plugin instance (its configuration is the shared one)
--- @param fallback table|nil the window's configuration, for a caller with no plugin
--- @return table a configuration of the run's own, with its own features table
function ChatGPTViewer.selectionRunConfig(plugin, fallback)
  local base = plugin and plugin.configuration
  if base and plugin.updateConfigFromSettings then
    plugin:updateConfigFromSettings()
  end
  base = base or fallback or {}
  local cfg = {}
  for k, v in pairs(base) do cfg[k] = v end
  cfg.features = {}
  for k, v in pairs(base.features or {}) do cfg.features[k] = v end
  -- whatever context the last dialog left on the shared table is not this run's
  if plugin and plugin._scrubContextFeatures then
    plugin:_scrubContextFeatures(cfg.features)
  end
  return cfg
end

--- The UI a word selected in a plugin window is looked up in: the reader or
--- file browser on screen now, else the one the window was opened with. A
--- window keeps its UI, which can close under it (B341: an artifact window
--- opened from the file browser rows held a closed FileManager, whose
--- dictionary wrapper never saw the bypass turned on), and 8 of the 14
--- artifact windows carry none. The lookup carries its book separately
--- (_koassistant_lookup_book), so any live UI serves.
--- @param captured table|nil the window's own UI
--- @return table|nil
function ChatGPTViewer.liveUI(captured)
  local ok_r, ReaderUI = pcall(require, "apps/reader/readerui")
  if ok_r and type(ReaderUI) == "table" and ReaderUI.instance then return ReaderUI.instance end
  local ok_f, FileManager = pcall(require, "apps/filemanager/filemanager")
  if ok_f and type(FileManager) == "table" and FileManager.instance then return FileManager.instance end
  return captured
end

--- Check if hold_duration qualifies as a "long hold" (for single-word popup instead of dictionary).
--- Uses 2x the user's configured hold interval (ges_hold_interval_ms, default 500ms).
--- Since hold_duration starts counting from when the hold gesture is first detected
--- (already after 1x the interval), this means ~3x total touch time for a "long hold"
--- (e.g., 1.5s with default 500ms setting).
--- @param hold_duration userdata|nil Time value from TextBoxWidget
--- @return boolean
function ChatGPTViewer.isLongHold(hold_duration)
  if not hold_duration then return false end
  local time = require("ui/time")
  local threshold_ms = G_reader_settings:readSetting("ges_hold_interval_ms") or 500
  return hold_duration >= time.ms(threshold_ms * 2)
end

--- Whose a run started from a window's selection menu is (B829): the book the
--- window belongs to, whatever book is open (an X-Ray, a saved result or a
--- chat of another book; a window KOReader opened over a book hands that
--- book), or, for a general or a library chat's window, no book at all and
--- that chat store. Pure.
--- @param document_path string|nil what the window handed the menu
--- @return table { book = path|nil, store = "__GENERAL_CHATS__"|"__LIBRARY_CHATS__"|nil }
function ChatGPTViewer.selectionOwner(document_path)
  if document_path == "__GENERAL_CHATS__" or document_path == "__LIBRARY_CHATS__" then
    return { store = document_path }
  end
  if type(document_path) == "string" and document_path ~= "" then
    return { book = document_path }
  end
  return {}
end

--- The owner a run's configuration carries (B829), written in one place: the
--- per-book settings, the saved chat and the answer's own window all follow
--- it (BookSettings.highlightRunBook, the dialogs module's executeDirectAction).
--- A window that handed no owner leaves the configuration as it is: the run
--- is the open book's, as a highlight's is.
--- @param cfg table the run's own configuration (never the shared one)
--- @param owner table ChatGPTViewer.selectionOwner's
function ChatGPTViewer.applySelectionOwner(cfg, owner)
  if owner.book then
    cfg.features._xray_entry_book = owner.book
    cfg.document_path = owner.book
  elseif owner.store then
    cfg.features._xray_entry_book = false
    cfg.document_path = owner.store
  else
    cfg.features._xray_entry_book = nil
    cfg.document_path = nil
  end
end

--- The book this window belongs to, as its selection menu and the windows
--- opened from it take it (B829): the chat's own book, or the store of a chat
--- that belongs to none (a general or a library chat names its store only
--- once it is saved or continued; its context says so from the start).
--- @return string|nil
function ChatGPTViewer:ownerPath()
  local cfg = self.configuration
  if type(cfg) ~= "table" then return nil end
  if cfg.document_path then return cfg.document_path end
  local f = cfg.features or {}
  if f.is_general_context then return "__GENERAL_CHATS__" end
  if f.is_library_context then return "__LIBRARY_CHATS__" end
  return nil
end

--- Whose a window is that names no owner itself (B829): the nearest window
--- under it that does. KOReader's own windows carry no book (its dictionary
--- and Wikipedia window, a footnote popup, a text viewer); one opened from a
--- chat, an X-Ray or a saved result of ANOTHER book than the open one, or
--- from a general chat, belongs with that window, and so does everything
--- opened from there in turn (the maintainer, 2026-12-03: "once a book's
--- owned window is opened, the rest belongs to it"). A window names its owner
--- with an `ownerPath()` of its own (every chat window), with
--- `_koassistant_owner` (a KOReader window the plugin opened for a book: the
--- X-Ray browser's list) or with the book a lookup carried
--- (`_koassistant_lookup_book`, KOReader's dictionary window).
--- @param widget table|nil the window asked about; nil = from the window on top
--- @return string|nil the owner as a window hands it to its menu (a book's
---   path, or a chat store's sentinel); nil = nobody under it says, so the
---   open book's, as before
function ChatGPTViewer.ownerUnder(widget)
  local stack = UIManager._window_stack
  if type(stack) ~= "table" then return nil end
  local from = #stack
  if widget then
    for i = #stack, 1, -1 do
      if stack[i].widget == widget then
        from = i - 1
        break
      end
    end
  end
  for i = from, 1, -1 do
    local w = stack[i].widget
    if type(w) == "table" then
      local owner
      if type(w.ownerPath) == "function" then
        owner = w:ownerPath()
      else
        owner = w._koassistant_owner or w._koassistant_lookup_book
      end
      if type(owner) == "string" and owner ~= "" then return owner end
    end
  end
  return nil
end

--- The action rows a selection's menu offers (B824), in the reader's order:
--- the highlight actions of the menu's own list (Menus & Buttons, Selection
--- Menu Actions; `ActionService:getSelectionMenuActions`: until the reader
--- changes it, Translate and then the Minimal Popup's other actions by name),
--- each enabled, a request, with nothing to type, and none that needs the
--- open book where the open book is not the window's (no book open, another
--- book's window, a general chat's: B829). Translate is the reader's edited
--- copy, the shipped one only where the service has none (B438). A label a
--- row of the menu already has is told apart by the plugin's mark
--- ("Dictionary" is KOReader's lookup there).
--- @param plugin table|nil
--- @param ui table|nil
--- @param taken table|nil the rows the menu already has ({ text = ... })
--- @param owner table|nil ChatGPTViewer.selectionOwner's (nil = the open book's)
--- @return table { { action, text }, ... }
function ChatGPTViewer.selectionActionRows(plugin, ui, taken, owner)
  local rows = {}
  if not (plugin and ui) then return rows end
  local service = plugin.action_service
  local list
  if service and service.getSelectionMenuActions and plugin.settings then
    list = service:getSelectionMenuActions()
  else
    list = { "translate" }
  end
  local labels = {}
  for _idx, button in ipairs(taken or {}) do
    if button.text then labels[button.text] = true end
  end
  local owner_is_open = ui.document ~= nil
    and not (owner and (owner.store or (owner.book and owner.book ~= ui.document.file)))
  local offered = {}
  if service and service.getAllActions then
    local ActionService = require("koassistant.prompts.action_service")
    for _idx, action in ipairs(service:getAllActions("highlight", false, owner_is_open) or {}) do
      if ActionService.fitsSelectionMenu(action) then offered[action.id] = action end
    end
  end
  for _idx, id in ipairs(list) do
    local action, label = offered[id], nil
    if id == Constants.SELECTION_MENU_CHAT_ID then
      -- no action: the input window on the selection (B824 step 3), under
      -- the name the same door has in the book's highlight menu (the
      -- maintainer, 2026-12-06; "Chat about this" is the button for a whole
      -- entry or result)
      rows[#rows + 1] = { chat = true, text = _("Chat/Action") }
    end
    if id == "translate" then
      action = (service and service.getAction and service:getAction("highlight", "translate"))
        or require("koassistant.prompts.actions").getById("translate")
      label = _("Translate")
    end
    if action then
      label = label or action.text or id
      if labels[label] then label = Constants.koaLabel(label) end
      labels[label] = true
      rows[#rows + 1] = { action = action, text = label }
    end
  end
  return rows
end

--- Shared text selection popup builder. Used by ChatGPTViewer and X-Ray browser.
--- @param text string Selected text
--- @param opts table Options: ui, plugin, document_path, configuration, append_to_notebook, add_to_reply, clear_highlight
function ChatGPTViewer.buildTextSelectionPopup(text, opts)
  local ui = opts.ui
  local plugin = opts.plugin
  local as_given = { text = text, opts = opts }
  -- The selected words as the window's own text writes them, where the
  -- window handed that text over: KOReader's HTML widget gives a selection
  -- as the words it drew, joined by spaces (a word broken at a line's end
  -- with its hyphen, a word ended after a typographic apostrophe in two)
  if opts.window then
    -- (with what stands around the selection: words the window's text holds
    -- more than once are found where the finger was, B857; the whole text
    -- has no neighbours)
    local at = ChatGPTViewer.windowAt(opts.window, opts.text_widget)
    if opts.all_selected then at.around = nil end
    local own = {}
    for k, v in pairs(opts) do own[k] = v end
    own.window = at
    opts = own
    text = require("koassistant.ui.window_chat").asWritten(opts.window, text)
  end
  local document_path = opts.document_path
  local clear_highlight = opts.clear_highlight
  -- Real book path only — chat stores use sentinel paths
  local book_path = document_path
  if book_path == "__GENERAL_CHATS__" or book_path == "__LIBRARY_CHATS__" then
    book_path = nil
  end

  local flat_buttons = {}
  local dialog_ref = {}

  local function close_and_clear()
    if dialog_ref.dialog then
      UIManager:close(dialog_ref.dialog)
    end
    if clear_highlight then clear_highlight() end
  end
  -- Where the selection stands on the screen, with the one way its mark comes
  -- off (B819): for the two rows whose answer can be a popup beside it. The
  -- other rows clear the mark as they close the popup.
  local selection = ChatGPTViewer.windowSelection(opts.selection_boxes, clear_highlight)

  -- Select and Select all (B841): the selection made longer than one hold
  -- makes it. Select is KOReader's own word and way for a book's page: the
  -- selection stays, the reader scrolls this window and holds a word, and
  -- the menu opens again on everything between (the widget hands the
  -- window's own callback the joined text, koassistant/ui/selection_extend.lua).
  -- Select all opens the menu again on the window's whole text.
  local select_row
  do
    local SelectionExtend = require("koassistant.ui.selection_extend")
    local inner = opts.text_widget
    if inner and not opts.all_selected and SelectionExtend.canAll(inner) then
      select_row = {}
      if SelectionExtend.can(inner) then
        select_row[#select_row + 1] = {
          text = _("Select"),
          callback = function()
            -- the menu goes, the mark stays: the next hold here ends the selection
            if dialog_ref.dialog then UIManager:close(dialog_ref.dialog) end
            if SelectionExtend.start(inner) then
              UIManager:show(Notification:new{
                text = _("Long-press the last word. You can scroll first."),
                timeout = 4,
              })
            elseif clear_highlight then
              clear_highlight()
            end
          end,
        }
      end
      select_row[#select_row + 1] = {
        text = _("Select all"),
        callback = function()
          if dialog_ref.dialog then UIManager:close(dialog_ref.dialog) end
          local all = SelectionExtend.all(inner)
          if not all then
            if clear_highlight then clear_highlight() end
            return
          end
          local again = {}
          for k, v in pairs(opts) do again[k] = v end
          again.selection_boxes = ChatGPTViewer.selectionBoxes(inner)
          again.all_selected = true
          ChatGPTViewer.buildTextSelectionPopup(all, again)
        end,
      }
    end
  end

  -- Copy
  table.insert(flat_buttons, {
    text = _("Copy"),
    callback = function()
      close_and_clear()
      if Device:hasClipboard() then
        Device.input.setClipboardText(text)
        UIManager:show(Notification:new{
          text = _("Copied to clipboard."),
        })
      end
    end,
  })

  -- Save Selection to Note (B790): the selected part alone becomes the note
  -- of the word or passage the answer is about (a card wants three words of a
  -- definition, not the entry). Offered by a window that has such a place:
  -- a chat, dictionary or translate window with its selection, KOReader's own
  -- dictionary window after a lookup in the book.
  if opts.save_selection then
    table.insert(flat_buttons, {
      text = _("Save Selection to Note"),
      callback = function()
        close_and_clear()
        opts.save_selection(text)
      end,
    })
  end

  -- Dictionary and Wikipedia: the live UI (B341), resolved when the row is
  -- tapped; the actions below keep the window's own
  local lookup_ui = ChatGPTViewer.liveUI(ui)
  -- The actions' UI: the window's own, and for a window that has none
  -- (another book's X-Ray page, most saved-result windows) the reader or file
  -- browser on screen. Such a window offered no action row at all; whose the
  -- run is does not rest on the UI (B829: the owner the window handed over)
  local run_ui = ui or lookup_ui
  if lookup_ui and lookup_ui.dictionary then
    table.insert(flat_buttons, {
      text = _("Dictionary"),
      callback = function()
        local dui = ChatGPTViewer.liveUI(ui)
        if not (dui and dui.dictionary) then
          close_and_clear()
          return
        end
        if dialog_ref.dialog then UIManager:close(dialog_ref.dialog) end
        -- Dictionary picked by name: the reader's dictionary flow, never the
        -- X-Ray card (a name that is an entry opened its card from here, with
        -- "Look up in X-Ray" one row away). Set for this one call: the
        -- wrapper clears it, and so does this row when no wrapper is installed.
        dui.dictionary._koassistant_skip_xray = true
        -- (the bypass's answer stands beside the selection, which stays
        -- marked until then; any other lookup clears the mark at once; the
        -- surface's own book goes along for bypass / dict-popup X-Ray lookups)
        local taken = ChatGPTViewer.lookupFromWindow(dui.dictionary, selection, function()
          dui.dictionary:onLookupWord(text)
        end, ChatGPTViewer.windowAt(opts.window, nil, text), nil, book_path)
        dui.dictionary._koassistant_skip_xray = nil
        if not taken and clear_highlight then clear_highlight() end
      end,
    })
  end

  -- Wikipedia (KOReader's own lookup; ReaderWikipedia handles the
  -- offline case itself via willRerunWhenOnline)
  if lookup_ui and lookup_ui.wikipedia then
    table.insert(flat_buttons, {
      text = _("Wikipedia"),
      callback = function()
        close_and_clear()
        local wui = ChatGPTViewer.liveUI(ui)
        if wui and wui.wikipedia then wui.wikipedia:onLookupWikipedia(text) end
      end,
    })
  end

  -- Look up in X-Ray — targets this surface's OWN book, so it works without a
  -- reader/dictionary module (chats opened from the file browser) and for
  -- multi-word entity names the dictionary fast path never covers
  if plugin and book_path
      and require("koassistant.artifacts.action_cache").hasAnyXray(book_path) then
    table.insert(flat_buttons, {
      text = _("Look up in X-Ray"),
      callback = function()
        close_and_clear()
        local Actions = require("koassistant.prompts.actions")
        local Dialogs = require("koassistant.ui.dialogs")
        local action = Actions.getById("xray_lookup")
        if action then
          -- (the reader's settings as they are now, B820; the book is the
          -- surface's own, handed over)
          Dialogs.executeDirectAction(ui, action, text,
            ChatGPTViewer.selectionRunConfig(plugin, opts.configuration), plugin,
            { document_path = book_path })
        end
      end,
    })
  end

  -- A run of one highlight action on the selected text: Translate, and the
  -- quick actions the reader keeps on this menu (B824).
  -- The selection stays marked in its window while the answer is on its way
  -- and while a popup shows it beside it (B819): the run takes the mark off.
  -- With no place known, or no run, it goes now.
  local function runOnSelectedText(action, variant)
    if not (action and selection) then
      close_and_clear()
    elseif dialog_ref.dialog then
      UIManager:close(dialog_ref.dialog)
    end
    if not action then return end
    local Dialogs = require("koassistant.ui.dialogs")
    -- This selection came from an in-plugin viewer / dictionary popup, never the
    -- open document. Mark it (on a private copy — never mutate the shared config)
    -- so handlePredefinedPrompt won't pull the open book's surrounding context or
    -- identity into the request (B3). The copy is of the reader's
    -- settings as they are now, never of the window's own (B820).
    local cfg = ChatGPTViewer.selectionRunConfig(plugin, opts.configuration)
    cfg.features._non_document_selection = true
    -- Nor is it the passage the window it was selected in is about (a
    -- chat about a selection carries that passage on its config): the
    -- translation of a piece of an answer was kept on that passage, by
    -- Auto-save unasked, and its popup stood by the passage under the
    -- window (B819)
    cfg.features.selection_data = nil
    -- The run is the window's book's, whatever book is open, or no book's
    -- (B829): its per-book settings, its saved chat, its answer's window
    ChatGPTViewer.applySelectionOwner(cfg, ChatGPTViewer.selectionOwner(document_path))
    -- Where the selected text stands in its window: the popup's place
    cfg.features._window_selection = selection
    -- Force highlight context (like executeDictAction does for dictionary): a
    -- selection run must not inherit a book/library/general context from the
    -- originating chat, or it would resolve in the wrong branch and re-pull book
    -- identity, sidestepping the guard above (B3).
    cfg.features.is_book_context = nil
    cfg.features.is_library_context = nil
    cfg.features.is_general_context = nil
    -- What kind of window the words were selected in (B824): on the saved
    -- chat's record, and said to the model in one sentence for an action
    -- that answers about the words (a translation and a dictionary-shaped
    -- answer are about the words alone). The action takes of the window's
    -- text what it takes of the text around a selection in the book (B846):
    -- the note carries as much of it as the reader's setting for windows
    -- says, an action about one word gets the words' sentence as a lookup
    -- does, a translation nothing. The dispatch asks for that
    -- text where it needs the reader's yes and leaves it out where it may
    -- not go (WindowChat.neededKinds, requestPrefix, the dispatch's gate).
    local WindowChat = require("koassistant.ui.window_chat")
    local wc = WindowChat.attachToRun(cfg, opts.window, text, action, book_path, run_ui)
    -- Words of a window never have a sentence of the open book around them
    -- (as a lookup made in a window has none, executeDictAction): the
    -- window's own sentence is put there at the dispatch, and where the
    -- window has none for these words the window that shows the answer has no
    -- context to switch on
    if require("koassistant.prompts.actions").takesWordContext(action) then
      cfg.features.dictionary_context = ""
      if not WindowChat.hasDictionaryContext(wc, cfg.features.dictionary_context_chars) then
        cfg.features._original_context = ""
        cfg.features._no_context_available = true
      end
    end
    -- (`variant`: a run option picked in the row's long-press menu, B345)
    Dialogs.executeDirectAction(run_ui, action, text, cfg, plugin,
      variant and { run_variant = variant } or nil)
  end

  -- "Chat/Action": the input window on the selection, as the X-Ray
  -- chat's opens on an entry (the window's book, the X-Ray Chat action list,
  -- a sentence that says where the words were selected, the window's text
  -- along as the reader set it). The selection's mark goes now: the input
  -- window covers it.
  local function chatAboutSelection()
    close_and_clear()
    require("koassistant.ui.window_chat").start(text, {
      ui = run_ui, plugin = plugin, configuration = opts.configuration,
      document_path = document_path, window = opts.window,
    })
  end

  -- The menu's action rows (B824): Translate and the reader's quick actions,
  -- in the order of the menu's own list (Menus & Buttons, Selection Menu
  -- Actions; Translate and the Minimal Popup's actions until the reader
  -- changes it), each run on the selected text alone
  for _idx, row in ipairs(ChatGPTViewer.selectionActionRows(plugin, run_ui, flat_buttons,
      ChatGPTViewer.selectionOwner(document_path))) do
    local action = row.action
    table.insert(flat_buttons, {
      text = row.text,
      callback = row.chat and chatAboutSelection or function() runOnSelectedText(action) end,
      -- A long press: the window every action button has (B849, B858; the
      -- maintainer, 2026-12-08: "Should we long press here too?"), with the
      -- selection menu open under it, which comes back as it is by then
      hold_callback = (not row.chat and action and plugin and plugin.action_service) and function()
        require("koassistant.ui.action_hold").show(plugin, action, {
          surface = "selection", book_file = book_path,
          run = function(variant) runOnSelectedText(action, variant) end,
          on_change = function()
            UIManager:close(dialog_ref.dialog)
            ChatGPTViewer.buildTextSelectionPopup(as_given.text, as_given.opts)
          end,
        })
      end or nil,
    })
  end

  -- Add to Notebook (book chats only, when notebook path is valid)
  if opts.append_to_notebook and document_path
      and document_path ~= "__GENERAL_CHATS__"
      and document_path ~= "__LIBRARY_CHATS__" then
    local Notebook = require("koassistant.chat.notebook")
    if Notebook.getPath(document_path) then
      table.insert(flat_buttons, {
        text = _("Add to Notebook"),
        callback = function()
          close_and_clear()
          opts.append_to_notebook(text)
        end,
      })
    end
  end

  -- Add to reply (full chat viewer only — the caller passes the seam when a live
  -- Reply input exists; gating logic in koassistant/ui/reply_quote.lua)
  if opts.add_to_reply then
    table.insert(flat_buttons, {
      text = _("Add to reply"),
      callback = function()
        close_and_clear()
        opts.add_to_reply(text)
      end,
    })
  end

  -- Arrange in 2-column grid, the two rows that change WHAT is selected first
  -- and on a row of their own (as KOReader's own highlight menu starts with
  -- Select)
  local buttons = {}
  if select_row then buttons[1] = select_row end
  for i = 1, #flat_buttons, 2 do
    if flat_buttons[i + 1] then
      table.insert(buttons, { flat_buttons[i], flat_buttons[i + 1] })
    else
      table.insert(buttons, { flat_buttons[i] })
    end
  end

  dialog_ref.dialog = ButtonDialog:new{
    buttons = buttons,
    dismissable = true,
    tap_close_callback = clear_highlight,
  }
  UIManager:show(dialog_ref.dialog)
end

--- Static: append a snippet to a book's notebook with user feedback toasts.
--- Shared by the viewer selection popups, the patched TextViewer/DictQuickLookup
--- handlers (main.lua), the X-Ray browser, and the highlight-menu button.
--- @param document_path string|nil Target book (nil/general/library → error message)
--- @param text string Selected text
--- @param opts table|nil { page_info = reader-origin position, book_title = toast label }
function ChatGPTViewer.appendSnippetToNotebook(document_path, text, opts)
  local Notebook = require("koassistant.chat.notebook")
  local ok, err = Notebook.appendSnippet(document_path, text, opts)
  if not ok then
    UIManager:show(InfoMessage:new{
      text = err or _("Failed to save to notebook"),
      timeout = 4,
    })
    return
  end
  -- Name the target book when known — matters when the selection came from a viewer
  -- showing OTHER content than the book the notebook belongs to (Q3 decision).
  local title = opts and opts.book_title
  UIManager:show(Notification:new{
    text = title and T(_("Added to notebook: %1"), title) or _("Added to notebook"),
    timeout = 2,
  })
end

function ChatGPTViewer:appendSelectionToNotebook(text)
  local document_path = self.configuration and self.configuration.document_path
  local features = self.configuration and self.configuration.features or {}
  -- (a saved result or an X-Ray's page is about its own book, whatever book
  -- the shared settings name)
  local book_title = self._artifact_book_title
    or features.book_metadata and features.book_metadata.title
  ChatGPTViewer.appendSnippetToNotebook(document_path, text, { book_title = book_title })
end

function ChatGPTViewer:update(new_text, scroll_to_bottom)
  self.text = new_text
  -- New content invalidates the init-time carry anchor: keeping it would pin a
  -- stray page break at an old paragraph. A reply landing on this path (B5
  -- fallback) late-consumes the slot in landOnStreamPosition — page-granular,
  -- since this rebuild carries no injection.
  self._stream_carry_anchor = nil

  -- Default to true for backward compatibility
  if scroll_to_bottom == nil then
    scroll_to_bottom = true
  end
  
  if self.render_markdown then
    -- Recreate the ScrollHtmlWidget with new content
    self.scroll_text_w = self:_htmlWidget(self:_markdownHtml(new_text),
      self.width - 2 * self.text_padding - 2 * self.text_margin,
      self.textw:getSize().h - 2 * self.text_padding - 2 * self.text_margin)

    -- Update the frame container with the new scroll widget
    self.textw:clear()
    self.textw[1] = self.scroll_text_w

    -- Scroll to bottom INLINE, before the setDirty below — the widget swap is
    -- synchronous, so the repaint then shows the bottom directly (the old
    -- scheduleIn ran after that repaint: a second visible jump, the same
    -- e-ink flash class as the onShow landing, device 2026-08-13)
    if scroll_to_bottom and self.scroll_text_w then
      self.scroll_text_w:scrollToRatio(1)
    end
  else
    self.scroll_text_w = self:_plainWidget(self:_plainText(new_text),
      self.width - 2 * self.text_padding - 2 * self.text_margin,
      self.textw:getSize().h - 2 * self.text_padding - 2 * self.text_margin)

    -- Update the frame container with the new scroll widget
    self.textw:clear()
    self.textw[1] = self.scroll_text_w

    -- Inline for the same one-repaint reason as the markdown branch above
    if scroll_to_bottom and self.scroll_text_w
        and type(self.scroll_text_w.scrollToBottom) == "function" then
      self.scroll_text_w:scrollToBottom()
    end
  end

  UIManager:setDirty(self, function()
    return "ui", self.frame.dimen
  end)
end

-- Add method to update the title
function ChatGPTViewer:setTitle(new_title)
  self.title = new_title
  -- Update the titlebar title - need to find it first
  if self.movable and self.movable.vertical_group then
    local vg = self.movable.vertical_group
    for _idx, widget in ipairs(vg) do
      if widget.title_bar and widget.title_bar.setTitle then
        widget.title_bar:setTitle(new_title)
        UIManager:setDirty(self, function()
          return "ui", widget.title_bar.dimen
        end)
        break
      end
    end
  end
  -- Call update_title_callback if provided
  if self.update_title_callback then
    self.update_title_callback(self)
  end
end

function ChatGPTViewer:resetLayout()
  -- Implementation of resetLayout method
end

function ChatGPTViewer:toggleMarkdown()
  -- Toggle markdown rendering for THIS chat only (maintainer 2026-08-12).
  -- Live field + the render_markdown_override chain through every viewer
  -- recreation (reply/rotation/expand) — deliberately NOT the config table:
  -- its features alias settings state that updateConfigFromSettings re-merges
  -- from disk mid-chat, which is exactly the "reverts on reply" the device
  -- rounds hit. The GLOBAL default lives in the MD/TXT hold popup.
  self.render_markdown = not self.render_markdown

  -- Persist WITH the chat (maintainer 2026-08-12: "if I set text, it should
  -- stay text — reply, close and open"): the save chokepoint
  -- (ChatHistoryManager.captureControlState) reads this transient into
  -- control_state.render_markdown; underscore keys never touch disk settings,
  -- so the settings re-merge cannot revert it, and continueChat restores it
  -- on reopen.
  if self.configuration and self.configuration.features then
    self.configuration.features._chat_view_mode = self.render_markdown
  end

  logger.dbg("KOAssistant: toggleMarkdown — this chat now",
    self.render_markdown and "markdown" or "plain text")

  -- Write-through to the SAVED chat (device round 2026-08-12: tap → close →
  -- reopen reverted, because close-without-reply never reaches a save site —
  -- the transient only persists when something saves).
  self:saveControlState({ render_markdown = self.render_markdown })

  self:rebuildScrollWidget()
end

--- A change of this chat's controls written through to its saved copy: a
--- change followed by a close with no reply reaches no save site. Unsaved
--- chats (no chat_id yet) keep it on their config until their first save.
--- @param patch table fields merged into the saved control_state
function ChatGPTViewer:saveControlState(patch)
  local hist = self._message_history or self.original_history
  local chat_id = hist and hist.chat_id
  if not chat_id then return end
  local cfg = self.configuration or {}
  local cfgf = cfg.features or {}
  local store_path = cfg.document_path
  if not store_path then
    if cfgf.is_library_context then
      store_path = "__LIBRARY_CHATS__"
    elseif cfgf.is_general_context then
      store_path = "__GENERAL_CHATS__"
    end
  end
  if store_path then
    local ok_m, CHM = pcall(require, "koassistant.chat.chat_history_manager")
    if ok_m and CHM and CHM.new then
      local ok_w = CHM:new():updateChatControlState(store_path, chat_id, patch)
      logger.dbg("KOAssistant: control state write-through",
        ok_w and "ok" or "FAILED", store_path)
    end
  else
    logger.dbg("KOAssistant: control state — no store path; transient only")
  end
end

-- Rebuild the scroll widget for the CURRENT render mode (markdown or plain text).
-- Extracted from toggleMarkdown so other display-setting changes (strip-markdown in
-- text mode, slice (e) note E) can re-render in place without flipping the mode.
function ChatGPTViewer:rebuildScrollWidget()
  -- Rebuild the scroll widget with new rendering mode, at the place the old
  -- one shows
  local place = self:capturePlace()
  local textw_height = self.textw:getSize().h

  if self.render_markdown then
    self.scroll_text_w = self:_htmlWidget(self:_markdownHtml(self.text),
      self.width - 2 * self.text_padding - 2 * self.text_margin,
      textw_height - 2 * self.text_padding - 2 * self.text_margin)
  else
    self.scroll_text_w = self:_plainWidget(self:_plainText(self.text),
      self.width - 2 * self.text_padding - 2 * self.text_margin,
      textw_height - 2 * self.text_padding - 2 * self.text_margin)
  end

  -- Update the frame container
  self.textw:clear()
  self.textw[1] = self.scroll_text_w

  self:_relabelButton("toggle_markdown", self.render_markdown and "MD ON" or "TXT ON")

  if place then self:restorePlace(place) end

  -- Refresh display
  UIManager:setDirty(self, function()
    return "ui", self.frame.dimen
  end)
end

-- What a window's note is, by the kind of answer the window shows: the setting
-- that names its content, whether the highlight is the passage as KOReader's
-- own Add note saves it (a looked-up word stays the word), the kind recorded.
local NOTE_KINDS = {
  dictionary = { setting = "dictionary_note_content", default = "response", extend = false },
  translate = { setting = "translate_note_content", default = "response", extend = true },
  chat = { setting = "note_content", default = "qa", extend = true },
}

-- What Copy copies, by the same kinds
local COPY_KINDS = {
  dictionary = { setting = "dictionary_copy_content", default = "response" },
  translate = { setting = "translate_copy_content", default = "response" },
  chat = { setting = "copy_content", default = "full" },
}

-- The Settings page the choices of a kind of window belong to
local KIND_SCREENS = { dictionary = "dictionary_settings", translate = "translate_settings", chat = "content_format" }

--- The kind of answer this window shows, for its note and for Copy. THE one
--- place that says it: "dictionary" (a definition: the answer of a dictionary
--- action, in whatever window, until the chat goes on), "translate" (the
--- translate window), "chat".
function ChatGPTViewer:noteKind()
  local features = self.configuration and self.configuration.features or {}
  if features._dictionary_action then
    local history = self._message_history or self.original_history
    local answers = history and history.getAssistantTurnCount and history:getAssistantTurnCount() or 0
    if answers < 2 then return "dictionary" end
  end
  if self.translate_view then return "translate" end
  return "chat"
end

-- The reader this window's note goes to, and the chat it comes from; nil and
-- the reason (a sentence for the reader) when a note cannot be saved from here
local function noteSource(viewer)
  if not viewer.selection_data then
    return nil, nil, _("No highlight selection data available")
  end
  local reader_ui = require("apps/reader/readerui").instance
  if not reader_ui or not reader_ui.highlight then
    return nil, nil, _("No document open")
  end
  local history = viewer._message_history or viewer.original_history
  if not history then
    return nil, nil, _("No response to save")
  end
  return reader_ui, history
end

--- Whether this window's answer can be kept as a note (a selection in an open book)
function ChatGPTViewer:canKeepNote()
  return noteSource(self) ~= nil
end

-- The highlight action this window's first answer is from, as it is now; nil for a chat
-- the reader typed
function ChatGPTViewer:_answeredAction()
  local features = self.configuration and self.configuration.features or {}
  local service = self._plugin and self._plugin.action_service
  return service and features._note_action and service:getAction("highlight", features._note_action) or nil
end

-- The picture of the words this window's first answer was asked to begin with; nil = it was not
function ChatGPTViewer:_wordsOnTop()
  local Pictures = require("koassistant.request.pictures")
  local picked = Pictures.passage(self.configuration and self.configuration.features, self.original_highlighted_text)
  return picked and Pictures.wordsFirst(picked.record, self:_answeredAction()) and picked.record or nil
end

--- What this window's note is saved on: the selection, or the part of a page that was
--- picked as a picture (picture_menu.lua). A picked word, or a few, is known by what the
--- answer about it begins with (a dictionary's, and Pictures.wordsFirst); any other words
--- are yet to be read (`unread`).
function ChatGPTViewer:notePassage()
  local passage = self.selection_data
  if not (passage and passage.unread) then return passage end
  local features = self.configuration and self.configuration.features
  local word = (features and features._dictionary_action or self:_wordsOnTop()) and self:aboutWord()
  if not word then return passage end
  local known = {}
  for k, v in pairs(passage) do known[k] = v end
  known.text, known.unread = word, nil
  return known
end

-- An answer that is the picked passage itself, written out (Read as Text), is no note on
-- it: the passage becomes a highlight with that text.
-- @return table|nil what HighlightNote.mark returned; nil = it is kept as any answer is
--   (another action's, one of a chat that went on, a table or a figure)
function ChatGPTViewer:_keepAsHighlight(reader_ui, history)
  local features = self.configuration and self.configuration.features or {}
  local action = self:_answeredAction()
  local Pictures = require("koassistant.request.pictures")
  local picked = action and action.passage_as_text and Pictures.passage(features, self.original_highlighted_text)
  if not picked or not (picked.record.words or picked.record.unit == "formula") then return nil end
  local answer
  for _i, msg in ipairs(history:getMessages() or {}) do
    if msg.role == "assistant" then
      if answer then return nil end
      answer = msg.content
    end
  end
  local text = Pictures.asPassage(picked.record, answer)
  if not text then return nil end
  local HighlightNote = require("koassistant.chat.highlight_note")
  local passage, name = {}, self.selection_data.text
  for k, v in pairs(self.selection_data) do passage[k] = v end
  if passage.unread then passage.text = text end
  local made = HighlightNote.mark(reader_ui, passage)
  -- (it was a highlight before, whose words nobody had read)
  if made and not made.created and passage.unread then
    HighlightNote.giveText(reader_ui, made.annotation, text, name)
  end
  return made
end

--- One of the reader's settings as it is now. This window's own copy of them
--- is from when it opened, and what Copy, Save to Note, Notebook and Export
--- take by themselves can be changed while it is open (standingRows, the
--- Settings screen). A key the reader never set: the window's own copy.
function ChatGPTViewer:_setting(key)
  local plugin = self._plugin
  local now = plugin and plugin.settings and plugin.settings.readSetting
    and plugin.settings:readSetting("features")
  if type(now) == "table" and now[key] ~= nil then return now[key] end
  local features = self.configuration and self.configuration.features
  return features and features[key]
end

-- What a button takes by itself in this kind of window: the reader's setting,
-- Follow global setting resolved to the chat window's. "ask" = Ask every time.
-- @param kinds table NOTE_KINDS or COPY_KINDS
-- @return string the content choice
-- @return table the kind's entry
function ChatGPTViewer:_standingContent(kinds)
  local spec = kinds[self:noteKind()]
  local content = self:_setting(spec.setting) or spec.default
  if content == "global" then
    content = self:_setting(kinds.chat.setting) or kinds.chat.default
  end
  return content, spec
end

-- What this window's note holds
function ChatGPTViewer:_noteContent()
  return self:_standingContent(NOTE_KINDS)
end

--- The way from a button's long press to the settings that button follows,
--- over this window: a feature's quick panel where it has one (the same door
--- as in the Minimal Popup's menus), its Settings page otherwise.
-- @param screen_id string the page's id in the schema
-- @return table|nil { text, callback }; nil in a window that knows no plugin
function ChatGPTViewer:settingsDoor(screen_id)
  local plugin = self._plugin
  if not (plugin and plugin.settings) then return nil end
  if screen_id == "translate_settings" or screen_id == "dictionary_settings" then
    return {
      text = screen_id == "translate_settings" and _("Translate Settings…") or _("Dictionary Settings…"),
      callback = function() plugin:showFeaturePanel(screen_id) end,
    }
  end
  return {
    text = screen_id == "notebooks" and _("Notebook Settings…")
      or screen_id == "content_format" and _("Content Format…") or _("Saving & Exporting…"),
    callback = function() plugin:onKOAssistantSettings(screen_id) end,
  }
end

--- The rows that end a button's long-press list (B689), under a double line:
--- what a plain tap on it takes from now on, with its value (the Settings row
--- itself, whose list hangs from the same button; the long-press list shows
--- again after it, the new choice ticked), then settingsDoor.
-- @param setting_id string the setting's row in the schema
-- @param screen_id string the screen it belongs to
-- @param anchor function|nil where the lists hang (_anchorToButton)
-- @param again function shows the long-press list again
-- @param named boolean|nil the row under its Settings name, in a menu whose title does not say what is chosen
-- (`screen_id` nil: no way to the settings, for a list opened from a menu that has it)
-- @return table rows as showContentPicker's `extra` takes them, the double
--   line first; empty in a window that knows no settings
function ChatGPTViewer:standingRows(setting_id, screen_id, anchor, again, named)
  local rows = {}
  local plugin = self._plugin
  if not (plugin and plugin.settings) then return rows end
  local dial = require("koassistant.ui.quick_panel").row(plugin, setting_id)
  if dial then
    rows[#rows + 1] = {
      text = named and dial.text or T(_("Always: %1"), dial.value),
      callback = function() dial.pick(again, anchor) end,
    }
  end
  if screen_id then rows[#rows + 1] = self:settingsDoor(screen_id) end
  table.insert(rows, 1, { separator = true })
  return rows
end

--- Copy, in every window of a chat (the chat window, the translate window, the
--- dictionary windows): a tap copies what the window's kind has set; `pick` (a
--- hold, or that setting on Ask every time) asks what to copy this time.
function ChatGPTViewer:copyChat(pick)
  local history = self._message_history or self.original_history
  if not history then
    UIManager:show(Notification:new{ text = _("No response to copy"), timeout = 2 })
    return
  end
  local function copy(selected_content)
    local Export = require("koassistant.chat.export")
    local features = self.configuration and self.configuration.features or {}
    local books_info = features.is_library_context and features.books_info or nil
    local data = Export.fromHistory(history, self.original_highlighted_text, features.book_metadata, books_info)
    Device.input.setClipboardText(Export.format(data, selected_content, self:_setting("export_style") or "markdown"))
    local done, seconds = _("Copied"), 2
    if not pick then done, seconds = require("koassistant.ui.window_buttons").withHoldHint(self._plugin, done) end
    UIManager:show(Notification:new{ text = done, timeout = seconds })
  end
  local content, spec = self:_standingContent(COPY_KINDS)
  if pick or content == "ask" then
    local anchor = self:_anchorToButton("copy_chat")
    local kind = self:noteKind()
    showContentPicker(_("Copy Content"), kind, copy, anchor,
      self:standingRows(spec.setting, KIND_SCREENS[kind], anchor, function() self:copyChat(true) end),
      content ~= "ask" and content or nil)
  else
    copy(content)
  end
end

-- The note's text for a content choice ("" when there is no answer). A chat
-- that is one answer with nothing the reader typed has no question to put
-- beside it: what was asked is the action, so its Whole chat is one line that
-- names the action and the answer under it. Last response only is the answer
-- alone, always. A note's first line never opens with a bracket (plain_line):
-- KOReader's note window draws one as a link with no address. The picked words
-- such an answer begins with (_wordsOnTop) are its highlight's own text: they
-- are left out.
-- @return string the text
-- @return number|nil how many bytes of it stand before the answer, where the
--   text is one answer under its line or alone (nil = questions and answers)
function ChatGPTViewer:_noteText(history, selected_content)
  local features = self.configuration and self.configuration.features or {}
  local Export = require("koassistant.chat.export")
  local books_info = features.is_library_context and features.books_info or nil
  local data = Export.fromHistory(history, self.original_highlighted_text, features.book_metadata, books_info)
  local picture = self:_wordsOnTop()
  if picture then
    data.last_response = require("koassistant.request.pictures").withoutWords(picture, data.last_response)
  end
  if selected_content == "qa" and Export.isSingleAnswer(data) then
    return Export.singleAnswerNote(data, history.prompt_action)
  end
  return Export.format(data, selected_content, self:_setting("export_style") or "markdown", { plain_line = true }),
    selected_content == "response" and 0 or nil
end

-- What the record keeps of a note this window writes, and how its highlight
-- is made: the kind of answer, the action the chat was started with (its id
-- where the request named one, a highlight action; its name as the reader saw
-- it), where the answer starts in the saved text (after the action's line),
-- what answered (the chat's model and provider: where an answer came from,
-- for a reader who asks later), and the chat itself: the id it is saved
-- under, when it is saved (the way back)
--- Whether this window's answer is a translation no model wrote (B785:
--- KOReader's translator). Nothing of its chat went to an AI provider.
function ChatGPTViewer:isMachineTranslation()
  return self.configuration ~= nil and self.configuration._machine_answer ~= nil
end

--- The same text translated again by the AI model: the one door from a machine
--- translation to a model. A new run of Translate with the engine set for
--- that run, so everything a run asks first is asked (a page's text is the
--- text around what you tap: its question names the AI provider this time;
--- the allowance given for the machine translation is not carried over).
-- @return boolean whether a run was started
function ChatGPTViewer:translateAgainWithAI()
  local cfg = self.configuration
  if not (cfg and cfg._rerun_action and self.original_highlighted_text) then return false end
  local new_config = {}
  for k, v in pairs(cfg) do
    if type(k) ~= "string" or not k:match("^_rerun_") then
      new_config[k] = v
    end
  end
  new_config.features = {}
  for k, v in pairs(cfg.features or {}) do
    new_config.features[k] = v
  end
  new_config._machine_answer = nil
  new_config.features._data_once = nil
  local variant = {}
  for k, v in pairs(cfg._rerun_run_variant or {}) do
    variant[k] = v
  end
  variant.engine = "ai"
  local ui, action, plugin, text = cfg._rerun_ui, cfg._rerun_action, cfg._rerun_plugin, self.original_highlighted_text
  local function run()
    require("koassistant.ui.dialogs").executeDirectAction(ui, action, text, new_config, plugin,
      { run_variant = variant })
  end
  UIManager:close(self)
  if new_config.features.is_full_page_translate and plugin and plugin._withPageAccess then
    new_config.features._run_variant = variant
    plugin:_withPageAccess(action, new_config.features, new_config.provider, run)
  else
    run()
  end
  return true
end

--- The row that starts it, for a menu that belongs to this answer (the
--- minimal popup's mark): nil for a model's answer.
-- @param before function|nil run first (the popup closes itself)
function ChatGPTViewer:translateAgainRow(before)
  if not self:isMachineTranslation() or not (self.configuration and self.configuration._rerun_action) then
    return nil
  end
  return {
    text = _("Translate again with AI"),
    callback = function()
      if before then before() end
      self:translateAgainWithAI()
    end,
  }
end

function ChatGPTViewer:_noteOrigin(history, spec, lead)
  local config = self.configuration or {}
  local features = config.features or {}
  local origin = { extend = spec.extend, kind = self:noteKind(), action = features._note_action,
    action_name = history.prompt_action, lead = lead,
    model = history.getModel and history:getModel() or config.model,
    provider = history.provider or config.provider,
    chat = history.chat_id or history.conversation_id }
  -- (a picked passage this answer does not hold the words of: the model that answered
  -- about it reads them for the highlight)
  local picked = self:notePassage().unread and self._plugin
    and require("koassistant.request.pictures").passage(features, self.original_highlighted_text)
  if picked then
    origin.words = function(annotation)
      require("koassistant.ui.picture_menu").readFor(self._plugin, picked, annotation,
        { provider = origin.provider, model = origin.model })
    end
  end
  return origin
end

--- Keep this window's answer as the note of the selection's highlight, with
--- no window and no notice of its own (the minimal popup's mark, the
--- automatic save). Ask every time has no one to ask here: the kind's own
--- default content.
-- @param selected_content the note's content for this save (nil = the window's setting)
-- @return table|nil what HighlightNote.save returned
-- @return string|nil a sentence for the reader when nothing was saved
function ChatGPTViewer:keepAsNote(selected_content)
  local reader_ui, history, why = noteSource(self)
  if not reader_ui then return nil, why end
  local made = not selected_content and self:_keepAsHighlight(reader_ui, history)
  if made then return made end
  local content, spec = self:_noteContent()
  if not selected_content then
    selected_content = content == "ask" and spec.default or content
  end
  local note_text, lead = self:_noteText(history, selected_content)
  if note_text == "" then return nil, _("No response to save") end
  local saved = require("koassistant.chat.highlight_note").save(reader_ui, self:notePassage(), note_text,
    self:_noteOrigin(history, spec, lead))
  if not saved then return nil, _("Failed to create highlight") end
  return saved
end

--- A part of this window's answer, as the reader selected it, kept as the
--- note of the selection's highlight (B790). Recorded as an answer of this
--- window's kind whose text is the part, so it is shown again and exported
--- like any saved answer.
-- @return boolean
function ChatGPTViewer:keepPartAsNote(part)
  local reader_ui, history, why = noteSource(self)
  local function notify(text)
    UIManager:show(Notification:new{ text = text, timeout = 2 })
  end
  if not reader_ui then
    notify(why)
    return false
  end
  if type(part) ~= "string" or not part:find("%S") then
    notify(_("No response to save"))
    return false
  end
  local _content, spec = self:_noteContent()
  local HighlightNote = require("koassistant.chat.highlight_note")
  local text = part:gsub("^%s+", ""):gsub("%s+$", "")
  -- A part taken out of a drawn answer has the answer's lines as line breaks:
  -- each a paragraph of the note, which is drawn as Markdown again (one line
  -- break is a space there). A translation's note is plain text: as selected.
  if self:noteKind() ~= "translate" then text = HighlightNote.linesAsParagraphs(text) end
  local saved = HighlightNote.save(reader_ui, self:notePassage(), text,
    self:_noteOrigin(history, spec, 0))
  if not saved then
    notify(_("Failed to create highlight"))
    return false
  end
  if saved.already then
    notify(_("Already in this highlight's note"))
  elseif saved.created then
    notify(_("Saved as a note"))
  else
    notify(_("Added to the highlight's note"))
  end
  return true
end

--- Take a kept answer back out of its highlight (HighlightNote.remove). Says
--- why when the note is no longer as it was left.
-- @param saved what keepAsNote returned
-- @return boolean the answer is no longer kept
function ChatGPTViewer:dropNote(saved)
  local reader_ui = require("apps/reader/readerui").instance
  local removed, why = require("koassistant.chat.highlight_note").remove(reader_ui, saved)
  if removed or why == "gone" then return true end
  UIManager:show(Notification:new{
    text = _("The note was changed. Remove it in the book."),
    timeout = 3,
  })
  return false
end

--- Save to Note and +Note: the answer becomes the note of the selection's
--- highlight. A tap saves at once (keepAsNote); `pick` (a hold, or the content
--- setting on Ask every time) asks first what the note holds this time, and
--- offers KOReader's note editor before the save. "edit": that editor at once.
-- @param opts for a caller that shows this window's answer itself (the minimal popup):
--   popup = the answer is in the popup, this window is not on screen (no notice of a save, nothing to close),
--   on_saved(saved), before_edit() = before KOReader's editor opens,
--   anchor = where the picker opens (the popup's mark; this window's own button otherwise)
function ChatGPTViewer:saveToNote(pick, opts)
  opts = opts or {}
  local reader_ui, history, why = noteSource(self)
  local function notify(text, seconds)
    UIManager:show(Notification:new{ text = text, timeout = seconds or 2 })
  end
  if not reader_ui then
    notify(why)
    return
  end
  local content, spec = self:_noteContent()

  local function saveNow(selected_content)
    local saved, why_not = self:keepAsNote(selected_content)
    if not saved then
      notify(why_not)
      return
    end
    if not opts.popup then
      self._kept_note = saved  -- (for the popup this window may go back to)
      -- The translate window is done once its translation is kept: the page shows again
      if self.translate_view then
        UIManager:close(self)
      end
      if saved.marked then
        notify(saved.created and _("Saved as a highlight") or _("This passage is a highlight already"))
      elseif saved.already then
        notify(_("Already in this highlight's note"))
      elseif saved.created then
        local done, seconds = _("Saved as a note"), nil
        if not pick then done, seconds = require("koassistant.ui.window_buttons").withHoldHint(self._plugin, done) end
        notify(done, seconds)
      else
        notify(_("Added to the highlight's note"))
      end
    end
    if opts.on_saved then opts.on_saved(saved) end
  end

  -- KOReader's note editor first (the note is the reader's to change there;
  -- what its Save writes is recorded as a save at once is, by the writer).
  -- It opens over the page, so what shows the answer closes before it.
  local function editFirst()
    local note_text, lead = self:_noteText(history, content == "ask" and spec.default or content)
    if note_text == "" then
      notify(_("No response to save"))
      return
    end
    if opts.before_edit then opts.before_edit() end
    if self.translate_view and not opts.popup then
      UIManager:close(self)
    end
    if not require("koassistant.chat.highlight_note").edit(reader_ui, self:notePassage(), note_text,
        self:_noteOrigin(history, spec, lead)) then
      notify(_("Failed to create highlight"))
    end
  end

  if pick == "edit" then
    editFirst()
  elseif pick or content == "ask" then
    local anchor = opts.anchor
    if not anchor and not opts.popup then anchor = self:_anchorToButton("save_to_note") end
    local rows = { { text = _("Edit before saving…"), callback = editFirst } }
    -- (the way to the settings is in the popup's own menu)
    for _idx, row in ipairs(self:standingRows(spec.setting, not opts.popup and KIND_SCREENS[self:noteKind()] or nil,
        anchor, function() self:saveToNote(true, opts) end)) do
      rows[#rows + 1] = row
    end
    -- the row a plain tap saves, which is also what "Edit before saving…" opens
    showContentPicker(_("Note Content"), self:noteKind(), saveNow, anchor, rows,
      content ~= "ask" and content or nil)
  else
    saveNow()
  end
end

function ChatGPTViewer:showNotebookPopup()
  local Notebook = require("koassistant.chat.notebook")
  local document_path = self.configuration and self.configuration.document_path

  -- Centralized path check
  if not Notebook.getPath(document_path) then
    UIManager:show(InfoMessage:new{
      text = Notebook.getPathError(document_path),
      timeout = 4,
    })
    return
  end

  local notebook_exists = Notebook.exists(document_path)
  local self_ref = self
  local buttons = {}

  -- Add Chat to Notebook — always available (auto-creates if needed)
  table.insert(buttons, {{
    text = _("Add Chat to Notebook"),
    callback = function()
      UIManager:close(self_ref._notebook_dialog)
      self_ref:saveToNotebook()
    end,
  }})

  -- Choose the format on the fly (Response only vs Question + Response) instead of
  -- the notebook_content_format default (controls parity slice (e) item 5).
  table.insert(buttons, {{
    text = _("Add (choose format)..."),
    callback = function()
      UIManager:close(self_ref._notebook_dialog)
      self_ref:chooseNotebookFormatAndSave()
    end,
  }})

  if notebook_exists then
    -- One button per row (anchored popup reads as a narrow vertical list).
    table.insert(buttons, {{
      text = _("View Notebook"),
      callback = function()
        UIManager:close(self_ref._notebook_dialog)
        if self_ref._plugin then
          self_ref._plugin:openNotebookForFile(document_path)
        end
      end,
    }})
    table.insert(buttons, {{
      text = _("Edit Notebook"),
      callback = function()
        UIManager:close(self_ref._notebook_dialog)
        if self_ref._plugin then
          self_ref._plugin:openNotebookForFile(document_path, true)
        end
      end,
    }})
  end

  local anchor = self:_anchorToButton("save_to_notebook")
  for _idx, row in ipairs(self:standingRows("notebook_content_format", "notebooks", anchor,
      function() self_ref:showNotebookPopup() end, true)) do
    table.insert(buttons, row.separator and {} or {{
      text = row.text,
      callback = function()
        UIManager:close(self_ref._notebook_dialog)
        row.callback()
      end,
    }})
  end

  self._notebook_dialog = ButtonDialog:new{
    shrink_unneeded_width = true,
    anchor = anchor,
    buttons = buttons,
  }
  UIManager:show(self._notebook_dialog)
end

function ChatGPTViewer:saveToNotebook(format_override)
  -- Save chat to per-book notebook file
  local Notebook = require("koassistant.chat.notebook")
  local document_path = self.configuration and self.configuration.document_path

  -- Centralized path check (handles general/library, custom-without-path, etc.)
  if not Notebook.getPath(document_path) then
    UIManager:show(InfoMessage:new{
      text = Notebook.getPathError(document_path),
      timeout = 4,
    })
    return
  end

  local history = self._message_history or self.original_history
  if not history then
    UIManager:show(Notification:new{
      text = _("No response to save"),
      timeout = 2,
    })
    return
  end

  -- Get ReaderUI for page info
  local ReaderUI = require("apps/reader/readerui")
  local reader_ui = ReaderUI.instance

  -- Content format: an explicit pick (Add (choose format)...) wins over the
  -- notebook_content_format setting default.
  local content_format = format_override or self:_setting("notebook_content_format") or "full_qa"

  -- Save to notebook
  local model_name = self.configuration and require("koassistant.request.model_constraints").dispatchModel(self.configuration)
  local ok, err = Notebook.saveChat(document_path, history, self.original_highlighted_text, reader_ui, content_format, model_name)

  if ok then
    -- Update notebook index directly (same as main.lua:updateNotebookIndex)
    local stats = Notebook.getStats(document_path)
    if stats then
      local index = G_reader_settings:readSetting("koassistant_notebook_index", {})
      index[document_path] = stats
      G_reader_settings:saveSetting("koassistant_notebook_index", index)
      G_reader_settings:flush()
    end

    UIManager:show(Notification:new{
      text = _("Saved to notebook"),
      timeout = 2,
    })
  else
    UIManager:show(Notification:new{
      text = T(_("Failed to save: %1"), err or _("Unknown error")),
      timeout = 3,
    })
  end
end

--- Small format picker for the notebook popup's "Add (choose format)..." row (item
--- 5). The notebook formatter only distinguishes "response" (answer only) from "qa"
--- (highlighted text + user input + response), so a focused two-way pick is clearer
--- than the four-option content picker used for Copy/Save-to-Note.
function ChatGPTViewer:chooseNotebookFormatAndSave()
  local ButtonDialog = require("ui/widget/buttondialog")
  local self_ref = self
  local dialog
  dialog = ButtonDialog:new{
    shrink_unneeded_width = true,
    anchor = self:_anchorToButton("save_to_notebook"),
    title = _("Add to notebook as:"),
    buttons = {
      {{
        text = _("Question + Response"),
        callback = function()
          UIManager:close(dialog)
          self_ref:saveToNotebook("qa")
        end,
      }},
      {{
        text = _("Last response only"),
        callback = function()
          UIManager:close(dialog)
          self_ref:saveToNotebook("response")
        end,
      }},
      {{
        text = _("Cancel"),
        callback = function()
          UIManager:close(dialog)
        end,
      }},
    },
  }
  UIManager:show(dialog)
end

--- Export: the chat into a file, in the folder the settings name. A tap
--- exports what is set; `pick` (a hold, or that setting on Ask every time)
--- asks what to export this time.
function ChatGPTViewer:showExportDialog(pick)
  local history = self._message_history or self.original_history
  if not history then
    UIManager:show(Notification:new{
      text = _("No chat to export"),
      timeout = 2,
    })
    return
  end

  local features = self.configuration and self.configuration.features or {}
  local content_setting = self:_setting("export_content") or "global"
  if content_setting == "global" then
    content_setting = self:_setting(COPY_KINDS.chat.setting) or COPY_KINDS.chat.default
  end
  local style = self:_setting("export_style") or "markdown"

  -- Get book title and chat title for filename
  -- For unsaved chats: use prompt_action as title, current time as timestamp
  -- Priority: book_metadata > configuration > document path extraction
  -- (a general or a library chat reopened from the history names its store
  -- there, which is no book)
  local book_title = nil
  local own_path = self.configuration and self.configuration.document_path
  if features.book_metadata and features.book_metadata.title then
    book_title = features.book_metadata.title
  elseif self.configuration and self.configuration.book_title then
    book_title = self.configuration.book_title
  elseif own_path and own_path ~= "__GENERAL_CHATS__" and own_path ~= "__LIBRARY_CHATS__" then
    -- Extract filename from path as fallback
    book_title = own_path:match("([^/\\]+)$") or nil
    if book_title then
      book_title = book_title:gsub("%.[^.]+$", "")  -- Remove extension
    end
  end
  local chat_title = history.prompt_action or nil  -- Action name for unsaved chats
  -- For unsaved chats, timestamp will be nil (uses current time)

  local Export = require("koassistant.chat.export")
  local viewer_self = self
  local export_book_metadata = features.book_metadata
  local export_books_info = features.is_library_context and features.books_info or nil

  -- Determine chat type for subfolder routing
  local document_path = self.configuration and self.configuration.document_path
  local chat_type = "book"
  if features.is_library_context then
    chat_type = "library"
  elseif not document_path or document_path == "" or document_path == "__GENERAL_CHATS__" then
    chat_type = "general"
  end

  -- Helper to perform save to file
  local function doSave(selected_content, target_dir, skip_book_title)
    local data = Export.fromHistory(history, viewer_self.original_highlighted_text, export_book_metadata, export_books_info)
    local text = Export.format(data, selected_content, style)

    if not text or text == "" then
      UIManager:show(InfoMessage:new{
        text = _("No content to export"),
        timeout = 2,
      })
      return
    end

    local extension = (style == "markdown") and "md" or "txt"
    local filename = Export.getFilename(book_title, chat_title, history.created_at, extension, skip_book_title)
    local filepath = target_dir .. "/" .. filename

    local success, err = Export.saveToFile(text, filepath)
    if success then
      UIManager:show(InfoMessage:new{
        text = T(_("Saved to:\n%1"), filepath),
        timeout = 4,
      })
    else
      UIManager:show(InfoMessage:new{
        text = T(_("Failed to save: %1"), err or "Unknown error"),
        timeout = 3,
      })
    end
  end

  -- Save to file directly (no copy-or-save choice — Copy button handles clipboard)
  local function performSave(selected_content)
    local where = {
      export_save_directory = self:_setting("export_save_directory") or "exports_folder",
      export_custom_path = self:_setting("export_custom_path"),
      export_book_to_book_folder = self:_setting("export_book_to_book_folder"),
    }

    if where.export_save_directory == "ask" then
      -- Show PathChooser
      local PathChooser = require("ui/widget/pathchooser")
      local DataStorage = require("datastorage")
      -- Use KOReader's fallback chain: home_dir setting → Device.home_dir → DataStorage
      local start_path = G_reader_settings:readSetting("home_dir") or Device.home_dir or DataStorage:getDataDir()
      local path_chooser = PathChooser:new{
        title = _("Select Export Directory"),
        path = start_path,
        select_directory = true,
        select_file = false,
        onConfirm = function(path)
          doSave(selected_content, path, false)  -- User-chosen path, don't skip book title
        end,
      }
      UIManager:show(path_chooser)
    else
      -- Use configured directory
      local target_dir, dir_err, skip_book_title = Export.getDirectory(where, document_path, chat_type)
      if not target_dir then
        UIManager:show(InfoMessage:new{
          text = T(_("Invalid export directory: %1"), dir_err or "Unknown error"),
          timeout = 3,
        })
        return
      end
      doSave(selected_content, target_dir, skip_book_title)
    end
  end

  if pick or content_setting == "ask" then
    -- Show content picker first, then save (one setting for every kind of window)
    local anchor = self:_anchorToButton("export_chat")
    showContentPicker(_("Export Content"), nil, performSave, anchor,
      self:standingRows("export_content", "content_format", anchor, function() self:showExportDialog(true) end),
      content_setting ~= "ask" and content_setting or nil)
  else
    -- Content is predetermined, save directly
    performSave(content_setting)
  end
end

--- A saved result's Export. A result is one text, so a tap asks for its folder
--- alone; `pick` (a hold): that, and the way to the settings the folder comes
--- from.
function ChatGPTViewer:exportResult(pick)
  local function export()
    if self.on_export then
      self.on_export()
    else
      self:exportCacheContent()
    end
  end
  local door = pick and self:settingsDoor("saving_and_exporting")
  if not door then return export() end
  local dialog
  local function row(text, run)
    return {{
      text = text,
      callback = function()
        UIManager:close(dialog)
        run()
      end,
    }}
  end
  dialog = ButtonDialog:new{
    shrink_unneeded_width = true,
    anchor = self:_anchorToButton("export_cache"),
    buttons = { row(_("Choose a folder…"), export), {}, row(door.text, door.callback) },
  }
  UIManager:show(dialog)
end

--- Export cached content to file (simple_view only)
-- Uses PathChooser to select directory, then saves with metadata header
function ChatGPTViewer:exportCacheContent()
  if not self.cache_metadata then
    UIManager:show(InfoMessage:new{
      text = _("No export metadata available."),
    })
    return
  end

  local PathChooser = require("ui/widget/pathchooser")
  local Export = require("koassistant.chat.export")
  local DataStorage = require("datastorage")

  -- Default path from main export settings
  local default_path
  local dir_option = self:_setting("export_save_directory") or "exports_folder"
  local custom_path = self:_setting("export_custom_path")

  if dir_option == "custom" and custom_path and custom_path ~= "" then
    default_path = custom_path
  elseif dir_option == "exports_folder" or dir_option == "ask" then
    default_path = DataStorage:getDataDir() .. "/koassistant_exports"
  else
    default_path = DataStorage:getDataDir()
  end

  local path_chooser = PathChooser:new{
    title = _("Select export folder"),
    path = default_path,
    show_hidden = false,
    select_directory = true,
    select_file = false,
    onConfirm = function(selected_path)
      -- Generate filename
      local filename = Export.getCacheFilename(
        self.cache_metadata.book_title,
        self.cache_metadata.cache_type,
        self.cache_metadata.timestamp
      )
      local filepath = selected_path .. "/" .. filename

      -- Format content with metadata
      -- Use _cache_content (original text without info header) to avoid duplicating metadata
      local formatted = Export.formatCacheContent(
        self._cache_content or self.text,
        self.cache_metadata,
        "markdown"
      )

      -- Save to file
      local success, err = Export.saveToFile(formatted, filepath)
      if success then
        UIManager:show(Notification:new{
          text = T(_("Saved to %1"), filename),
          timeout = 3,
        })
      else
        UIManager:show(InfoMessage:new{
          text = T(_("Export failed: %1"), err or "unknown error"),
        })
      end
    end,
  }
  UIManager:show(path_chooser)
end

function ChatGPTViewer:toggleTranslateQuoteVisibility()
  -- Toggle visibility of original text in translate view
  self.translate_hide_quote = not self.translate_hide_quote

  -- Update configuration
  if self.configuration.features then
    self.configuration.features.translate_hide_quote = self.translate_hide_quote
  end

  -- Rebuild the text using translate view formatting
  if self.original_history then
    self.text = self.original_history:createTranslateViewText(
      self.original_highlighted_text,
      self.translate_hide_quote
    )
  end

  -- Rebuild the scroll widget
  local textw_height = self.textw:getSize().h

  if self.render_markdown then
    self.scroll_text_w = self:_htmlWidget(self:_markdownHtml(self.text),
      self.scroll_text_w.width, self.scroll_text_w.height)
  else
    -- Plain text mode with optional markdown stripping
    local display_text = self.strip_markdown_in_text_mode and stripMarkdown(self.text, self.para_direction_rtl) or self.text
    -- (the one builder: this site once left the line height and the button
    -- row's scroll report out, so Show Original changed the line spacing)
    self.scroll_text_w = self:_plainWidget(display_text, self.scroll_text_w.width, self.scroll_text_w.height)
  end

  -- Update the frame container
  self.textw:clear()
  self.textw[1] = self.scroll_text_w

  self:_relabelButton("toggle_quote", self.translate_hide_quote and _("Show Original") or _("Hide Original"))

  -- Refresh display
  UIManager:setDirty(self, function()
    return "ui", self.frame.dimen
  end)
end

function ChatGPTViewer:toggleDebugMode()
  -- Toggle debug display (not console logging - that's controlled separately in settings)
  self.show_debug_in_chat = not self.show_debug_in_chat

  -- Session-only: update this viewer's in-memory config so the current chat
  -- (including replies) reflects the toggle, but deliberately do NOT persist it.
  -- The Settings menu item (features.show_debug_in_chat on disk) stays the
  -- untouched default; this gear toggle is a temporary peek that resets when the
  -- viewer/session goes away, rather than staying on across chats and restarts.
  if self.configuration.features then
    self.configuration.features.show_debug_in_chat = self.show_debug_in_chat
  end

  -- If debug display was toggled and we have update_debug_callback, call it
  if self.update_debug_callback then
    self.update_debug_callback(self.show_debug_in_chat)
  end

  -- Rebuild the display with debug info shown/hidden
  if self.original_history then
    -- Create a temporary config with updated display setting (the view flags
    -- too: dictionary windows render without prefixes or the reasoning line)
    local temp_config = {
      features = {
        compact_view = self.compact_view,
        dictionary_view = self.dictionary_view,
        show_debug_in_chat = self.show_debug_in_chat,
        debug_display_level = self.configuration.features and self.configuration.features.debug_display_level,
        hide_highlighted_text = self.configuration.features and self.configuration.features.hide_highlighted_text,
        hide_long_highlights = self.configuration.features and self.configuration.features.hide_long_highlights,
        long_highlight_threshold = self.configuration.features and self.configuration.features.long_highlight_threshold,
        is_file_browser_context = self.configuration.features and self.configuration.features.is_file_browser_context,
        is_book_context = self.configuration.features and self.configuration.features.is_book_context,
        is_library_context = self.configuration.features and self.configuration.features.is_library_context,
        selected_behavior = self.configuration.features and self.configuration.features.selected_behavior,
        selected_domain = self.configuration.features and self.configuration.features.selected_domain,
        show_reasoning_indicator = self.configuration.features and self.configuration.features.show_reasoning_indicator,
        show_web_search_indicator = self.configuration.features and self.configuration.features.show_web_search_indicator,
        show_book_tools_indicator = self.configuration.features and self.configuration.features.show_book_tools_indicator,
      },
      model = self.configuration.model,
      additional_parameters = self.configuration.additional_parameters,
      api_params = self.configuration.api_params,
      system = self.configuration.system,
    }

    -- Recreate the text with new display setting
    local new_text = self.original_history:createResultText(self.original_highlighted_text or "", temp_config)
    self:update(new_text, false)  -- false = don't scroll to bottom
  end

  -- Show notification
  UIManager:show(Notification:new{
    text = self.show_debug_in_chat and _("Showing debug info") or _("Debug info hidden"),
    timeout = 2,
  })

  -- Refresh display
  UIManager:setDirty(self, function()
    return "ui", self.frame.dimen
  end)
end

-- Show pin/star dialog popup
function ChatGPTViewer:showPinStarDialog()
  -- Check current state
  local is_pinned = false
  if self.get_pin_state then
      is_pinned = self.get_pin_state()
  end
  local is_starred = false
  if self.get_star_state then
      is_starred = self.get_star_state()
  end

  local pin_text = is_pinned and _("Unpin from Artifacts") or _("Pin Last Response as Artifact")
  local star_text = is_starred
      and ("\u{2605} " .. _("Unstar Conversation"))
      or ("\u{2606} " .. _("Star Conversation"))

  local dialog
  dialog = ButtonDialog:new{
    shrink_unneeded_width = true,
    anchor = self:_anchorToButton("pin_star"),
    buttons = {
      {
        {
          text = pin_text,
          callback = function()
            UIManager:close(dialog)
            if self.pin_callback then
              self.pin_callback()
            else
              UIManager:show(Notification:new{
                text = _("Pin function not available"),
                timeout = 2,
              })
            end
          end,
        },
      },
      {
        {
          text = star_text,
          callback = function()
            UIManager:close(dialog)
            if self.star_callback then
              self.star_callback()
            else
              UIManager:show(Notification:new{
                text = _("Star function not available"),
                timeout = 2,
              })
            end
          end,
        },
      },
    },
  }
  UIManager:show(dialog)
end

-- Toggle highlighted text visibility (session-only, does not persist)
function ChatGPTViewer:toggleHighlightVisibility()
  self.hide_highlighted_text = not self.hide_highlighted_text

  -- Rebuild display with updated visibility
  if self.original_history then
    -- Create a temporary config with updated display setting
    local temp_config = {
      features = {
        show_debug_in_chat = self.show_debug_in_chat,
        debug_display_level = self.configuration.features and self.configuration.features.debug_display_level,
        hide_highlighted_text = self.hide_highlighted_text,  -- Use toggled value
        hide_long_highlights = false,  -- Disable auto-hide when manually toggling
        long_highlight_threshold = self.configuration.features and self.configuration.features.long_highlight_threshold,
        is_file_browser_context = self.configuration.features and self.configuration.features.is_file_browser_context,
        is_book_context = self.configuration.features and self.configuration.features.is_book_context,
        is_library_context = self.configuration.features and self.configuration.features.is_library_context,
        selected_behavior = self.configuration.features and self.configuration.features.selected_behavior,
        selected_domain = self.configuration.features and self.configuration.features.selected_domain,
        show_reasoning_indicator = self.configuration.features and self.configuration.features.show_reasoning_indicator,
        show_web_search_indicator = self.configuration.features and self.configuration.features.show_web_search_indicator,
        show_book_tools_indicator = self.configuration.features and self.configuration.features.show_book_tools_indicator,
      },
      model = self.configuration.model,
      additional_parameters = self.configuration.additional_parameters,
      api_params = self.configuration.api_params,
      system = self.configuration.system,
    }

    -- Recreate the text with new display setting
    local new_text = self.original_history:createResultText(self.original_highlighted_text or "", temp_config)
    self:update(new_text, false)  -- false = don't scroll to bottom
  end

  self:_relabelButton("toggle_highlight", self.hide_highlighted_text and _("Show Highlighted Text") or _("Hide Highlighted Text"))

  -- Show notification
  UIManager:show(Notification:new{
    text = self.hide_highlighted_text and _("Highlighted text hidden") or _("Highlighted text shown"),
    timeout = 2,
  })

  -- Refresh display
  UIManager:setDirty(self, function()
    return "ui", self.frame.dimen
  end)
end

--- The pictures of this chat that can be shown (B085), in the order they were
--- sent, and the book they are of.
--- @return table records, string|nil path
function ChatGPTViewer:_chatPictures()
  local history = self._message_history or self.original_history
  local list = {}
  local book = self:ownerPath() or (self._ui and self._ui.document and self._ui.document.file)
  if history and history.getMessages then
    local ChatPictures = require("koassistant.chat.chat_pictures")
    for _idx, record in ipairs(ChatPictures.ofChat(history:getMessages())) do
      if ChatPictures.canBring(record, book) then list[#list + 1] = record end
    end
  end
  return list, book
end

--- They fill the screen in KOReader's picture viewer; `only` = one of them.
function ChatGPTViewer:showPictures(only)
  local records, book = self:_chatPictures()
  require("koassistant.ui.picture_menu").view(only and { only } or records, book, self._ui)
end

-- The window's text with the lines that name this chat's pictures ("Picture:
-- part of page 12") as links that open them. Each picture's line comes before
-- the answers that speak of it, so the first one not yet a link is its own.
-- `links` = the window's own (NameLinks.new)
function ChatGPTViewer:_linkPictures(text, links)
  local records = type(text) == "string" and self:_chatPictures() or {}
  if #records == 0 then return text end
  local label = require("koassistant.ui.picture_menu").label
  for _idx, record in ipairs(records) do
    local words, from = label(record), 1
    while true do
      local s, e = text:find(words, from, true)
      if not s then break end
      local before = text:sub(math.max(1, s - 4), s - 1)
      -- (a line of its own; the translate window's first line has its mark)
      if (s == 1 or before:sub(-1) == "\n" or before == "▶ ") and (e == #text or text:sub(e + 1, e + 1) == "\n") then
        text = text:sub(1, s - 1) .. links:link(words, { picture = record }) .. text:sub(e + 1)
        break
      end
      from = e + 1
    end
  end
  return text
end

-- The window's text with what of it leads somewhere in the chat itself as
-- links: the lines that name its pictures, and the line under an answer that
-- names its thinking and its sources (answer_links.lua). They carry the dotted
-- line of every link of ours (name_links.lua), put on by _htmlWidget. Where
-- KOReader follows no link they are words.
function ChatGPTViewer:_linkOwn(text)
  self._own_links = nil
  if type(text) ~= "string" then return text end
  local AnswerLinks = require("koassistant.ui.answer_links")
  local NameLinks = require("koassistant.xray.name_links")
  if not NameLinks.followed() then return AnswerLinks.asWords(text, self.minimal_buttons, true) end
  local links = NameLinks.new()
  self._own_links = links
  text = self:_linkPictures(text, links)
  if not AnswerLinks.has(text) then return text end
  return AnswerLinks.linked(text, links,
    require("koassistant.tools.book_tool_runner").hidesThinking(self.configuration, self._ui))
end

-- A tap on one of them
function ChatGPTViewer:_openOwnLink(to)
  if to.picture then return self:showPictures(to.picture) end
  if to.what == "reasoning" then return self:showReasoningViewer(to.index) end
  self:showProvenanceViewer(to.index, to.what)
end

-- Check if there's any reasoning content available to view
function ChatGPTViewer:hasReasoningContent()
  if not self.original_history then
    return false
  end

  local entries = self.original_history:getReasoningEntries()
  return entries and #entries > 0
end

-- Read-only viewer for the Reasoning / Sources content (controls parity slice (e)
-- item 6). Renders through the same markdown+link pipeline the main chat viewer uses
-- via a minimal simple_view instance, so source URLs formatted as [title](url) are
-- TAPPABLE (open the link dialog) and the lists/headers are formatted -- a plain
-- TextViewer could do neither. The simple_view instance also brings the
-- text-selection popup (Copy / Dictionary / Translate / Add to notebook) and the
-- MD/TXT toggle for free. With no artifact callbacks the buttons stay minimal:
-- Row 1 = Copy / Export / scroll, Row 2 = MD/TXT / Close.
-- @param render_mode string|nil "markdown" forces markdown ON (Sources -- so the
--   [title](url) links stay tappable); "thinking" = a model's thinking, in the
--   reader's View Mode and the look of its own; nil follows the global text-mode.
--   Either way the user can still toggle MD/TXT in-viewer.
function ChatGPTViewer:showToolTextViewer(title, text, export_basename, render_mode)
  -- Shallow-copy the config so forcing a mode never mutates the parent viewer's
  -- shared configuration (CLAUDE.md config-copy rule).
  local parent_config = self.configuration or {}
  local sub_config = {}
  for k, v in pairs(parent_config) do sub_config[k] = v end
  sub_config.features = {}
  for k, v in pairs(parent_config.features or {}) do sub_config.features[k] = v end
  if render_mode == "markdown" then
    sub_config.features.render_markdown = true
  end
  -- This window is a saved result's, whatever window it was opened from: a
  -- dictionary or translate window's flags gave it that window's rows, and an
  -- answer's own mark what is kept of a definition
  for _idx, flag in ipairs({ "compact_view", "dictionary_view", "minimal_buttons",
      "translate_view", "translate_hide_quote", "_dictionary_action" }) do
    sub_config.features[flag] = nil
  end

  local book_title = sub_config.features.book_metadata
    and sub_config.features.book_metadata.title or nil

  local viewer = ChatGPTViewer:new{
    title = title,
    text = text,
    _ui = self._ui,
    _plugin = self._plugin,
    configuration = sub_config,
    simple_view = true,
    thinking = render_mode == "thinking",
    on_export = function()
      local PathChooser = require("ui/widget/pathchooser")
      local Export = require("koassistant.chat.export")
      local DataStorage = require("datastorage")
      UIManager:show(PathChooser:new{
        title = _("Select export folder"),
        path = DataStorage:getDataDir(),
        show_hidden = false,
        select_directory = true,
        select_file = false,
        onConfirm = function(selected_path)
          local filename = Export.getFilename(book_title, export_basename, nil, "txt")
          local filepath = selected_path .. "/" .. filename
          local success, err = Export.saveToFile(text, filepath)
          if success then
            UIManager:show(Notification:new{ text = T(_("Saved to %1"), filename), timeout = 3 })
          else
            UIManager:show(InfoMessage:new{ text = T(_("Export failed: %1"), err or "unknown error") })
          end
        end,
      })
    end,
  }
  UIManager:show(viewer)
end

-- One answer's entry among those of every answer (`index` = its place among
-- the chat's messages; nil = all of them)
local function entriesOf(entries, index)
  if not (index and entries) then return entries end
  local one = {}
  for _idx, entry in ipairs(entries) do
    if entry.index == index then one[#one + 1] = entry end
  end
  return one
end

--- Shows the model's thinking in a window.
-- @param index number|nil one answer's place among the chat's messages (the
--   link under it); nil = every answer's
function ChatGPTViewer:showReasoningViewer(index)
  if not self.original_history then
    UIManager:show(Notification:new{
      text = _("No conversation history available"),
      timeout = 2,
    })
    return
  end

  local entries = entriesOf(self.original_history:getReasoningEntries(), index)
  if not entries or #entries == 0 then
    UIManager:show(Notification:new{
      text = _("No reasoning content available"),
      timeout = 2,
    })
    return
  end

  -- Build the content to display (a heading over each only where there are
  -- several, as Show Sources has it)
  local content_parts = {}
  local has_viewable_content = false

  for _idx, entry in ipairs(entries) do
    if #entries > 1 then
      table.insert(content_parts, string.format("## Response #%d\n\n", entry.msg_num))
    end

    if entry.requested_only then
      -- OpenAI: reasoning was requested but not exposed
      local effort = entry.effort and (" (" .. entry.effort .. ")") or ""
      table.insert(content_parts, string.format("Reasoning was requested%s but OpenAI does not expose reasoning content.\n", effort))
    elseif entry.has_content then
      -- Full reasoning content available
      table.insert(content_parts, entry.reasoning .. "\n")
      has_viewable_content = true
    else
      -- Legacy: reasoning was detected but content not captured (old streaming format)
      table.insert(content_parts, "Reasoning/thinking was used but content was not captured.\n(This message is from an older chat - new chats capture reasoning content)\n")
    end

    table.insert(content_parts, "\n")
  end

  local title = has_viewable_content and _("AI Reasoning") or _("Reasoning Status")

  self:showToolTextViewer(title, table.concat(content_parts), _("reasoning"), "thinking")
end

-- Check if there's any response provenance (web sources / book lookups) to view
function ChatGPTViewer:hasProvenanceContent()
  if not self.original_history or not self.original_history.getProvenanceEntries then
    return false
  end

  local entries = self.original_history:getProvenanceEntries()
  return entries and #entries > 0
end

--- Shows what the answers came from in a window: the web searches with their
--- sources, and the lookups in the text.
-- @param index number|nil one answer's place among the chat's messages (a
--   link under it); nil = every answer's
-- @param only string|nil "web" or "text": that link's part alone
function ChatGPTViewer:showProvenanceViewer(index, only)
  if not self.original_history or not self.original_history.getProvenanceEntries then
    UIManager:show(Notification:new{
      text = _("No conversation history available"),
      timeout = 2,
    })
    return
  end

  local entries = entriesOf(self.original_history:getProvenanceEntries(), index)
  if not entries or #entries == 0 then
    UIManager:show(Notification:new{
      text = _("No sources or lookups recorded"),
      timeout = 2,
    })
    return
  end

  -- Markdown-formatted so source URLs render as tappable [title](url) links in the
  -- viewer (controls parity slice (e) item 6). The "## Response #N" header only
  -- appears when the chat has more than one response (noise for the common single).
  local content_parts = {}
  local multi = #entries > 1
  for _idx, entry in ipairs(entries) do
    if multi then
      table.insert(content_parts, string.format("## Response #%d\n\n", entry.msg_num))
    end

    if entry.web_search_used and only ~= "text" then
      if entry.queries and #entry.queries > 0 then
        table.insert(content_parts, "**" .. _("Web search queries:") .. "**\n\n")
        for _q, query in ipairs(entry.queries) do
          table.insert(content_parts, "- " .. query .. "\n")
        end
        table.insert(content_parts, "\n")
      end
      if entry.sources and #entry.sources > 0 then
        table.insert(content_parts, "**" .. _("Web sources:") .. "**\n\n")
        for i, source in ipairs(entry.sources) do
          -- Gemini grounding returns opaque, expiring Google redirect URLs; the
          -- domain title is the only human-usable part, so don't link the blob
          -- (the full URL stays stored on the message; this is display-only)
          local is_google_redirect = type(source.url) == "string"
            and source.url:find("^https://vertexaisearch%.cloud%.google%.com/") ~= nil
          if is_google_redirect then
            table.insert(content_parts, string.format("%d. %s\n", i,
              source.title or _("(Google search result)")))
          elseif source.title and source.title ~= "" then
            -- Strip brackets/newlines from the title so they can't break the
            -- [title](url) link parse.
            local safe_title = tostring(source.title):gsub("[%[%]\n]", " ")
            table.insert(content_parts, string.format("%d. [%s](%s)\n", i, safe_title, source.url))
          else
            table.insert(content_parts, string.format("%d. %s\n", i, source.url))
          end
        end
        table.insert(content_parts, "\n")
      end
      if (not entry.sources or #entry.sources == 0) and (not entry.queries or #entry.queries == 0) then
        table.insert(content_parts, _("Web search was used, but this provider/response did not report sources.") .. "\n\n")
      end
    end

    if entry.book_tools_used and only ~= "web" then
      local n = tonumber(entry.lookups) or 0
      -- (none, and what was read: a text short enough to be sent whole)
      local whole = n == 0 and entry.trace and #entry.trace > 0
      table.insert(content_parts, "**"
        .. (whole and _("The text was sent whole:") or T(_("Lookups in the text: %1"), n)) .. "**\n\n")
      if entry.trace and #entry.trace > 0 then
        for _t, line in ipairs(entry.trace) do
          table.insert(content_parts, "- " .. line .. "\n")
        end
        table.insert(content_parts, "\n")
      end
    end
  end

  local title = only == "web" and _("Sources") or only == "text" and _("Text Search") or _("Sources & Lookups")
  self:showToolTextViewer(title, table.concat(content_parts), _("sources"), "markdown")
end

-- Internal function to handle rotation/resize recreation
-- Called by both onSetRotationMode and onScreenResize, and by cycleWindowSize
-- with immediate=true (see the schedule below).
-- The windows KOReader shows over `widget`, bottom to top (UIManager's own
-- window list, read and reordered here for one purpose: the two functions
-- below keep an order, they add and remove nothing)
local function windowsAbove(widget)
  local stack = UIManager._window_stack
  local above, seen = {}, false
  for _i, entry in ipairs(type(stack) == "table" and stack or {}) do
    if seen then above[#above + 1] = entry.widget end
    if entry.widget == widget then seen = true end
  end
  return above
end

-- A rebuilt window is shown on top, where KOReader puts every new window.
-- Back under the windows that stood over the old one and still are shown: a
-- reply box, Save Chat, a menu. Without this a turned screen left the reader
-- looking at the chat window with the dialog they were in hidden beneath it
local function settleBelow(above)
  local stack = UIManager._window_stack
  if type(stack) ~= "table" or #above == 0 or #stack < 2 then return end
  local was_above = {}
  for _i, w in ipairs(above) do was_above[w] = true end
  local top = stack[#stack]
  if was_above[top.widget] then return end
  for i = 1, #stack - 1 do
    if was_above[stack[i].widget] then
      table.remove(stack, #stack)
      table.insert(stack, i, top)
      UIManager:setDirty("all", "ui")
      return
    end
  end
end
ChatGPTViewer._windowsAbove, ChatGPTViewer._settleBelow = windowsAbove, settleBelow

-- The windows under `widget`, top first, without the app itself (the reader
-- or the file browser, which lays itself out when it turns the screen)
local function windowsBelow(widget, app)
  local stack = UIManager._window_stack
  local below, seen = {}, false
  for i = #(type(stack) == "table" and stack or {}), 1, -1 do
    local w = stack[i].widget
    if w == widget then
      seen = true
    elseif seen and w ~= app then
      below[#below + 1] = w
    end
  end
  return below
end
ChatGPTViewer._windowsBelow = windowsBelow

--- Builds this window again for a change that is every window's (Window
--- Size, the rows of buttons), and with it our own windows under it: one
--- left as it was would show the old size or the old rows when this one
--- closes. Top first, as a resize told to every window goes (the wait in
--- _handleScreenChange counts the windows still under).
-- @return boolean whether this window was built again
function ChatGPTViewer:_rebuildWithThoseBelow()
  local below = windowsBelow(self)
  local rebuilt = self:_handleScreenChange(true)
  for _i, w in ipairs(below) do
    if type(w) == "table" and w._recreate_func and w._handleScreenChange then
      w:_handleScreenChange(true)
    end
  end
  return rebuilt
end

function ChatGPTViewer:_handleScreenChange(immediate)
  if not self._recreate_func then
    return false
  end

  -- Prevent double recreation if both events fire
  if self._recreating then
    return true
  end
  self._recreating = true

  -- Capture current state before closing
  local state = self:captureState()
  -- (More…'s menu goes with the window: its rows act on this window, and the
  -- button it hangs from moves)
  if self._row_buttons then require("koassistant.ui.window_buttons").closeMore(self) end
  local above = windowsAbove(self)
  -- A window over another one that is built again too (Reasoning over its
  -- chat) comes back after it: KOReader tells the top window first, and each
  -- new window is shown on top, so without the wait the two changed places
  local rebuilt_below = 0
  for _i, entry in ipairs(type(UIManager._window_stack) == "table" and UIManager._window_stack or {}) do
    if entry.widget == self then break end
    if type(entry.widget) == "table" and entry.widget._recreate_func and entry.widget._handleScreenChange then
      rebuilt_below = rebuilt_below + 1
    end
  end

  -- Close current viewer
  UIManager:close(self)
  if _G.ActiveChatViewer == self then
    _G.ActiveChatViewer = nil
  end

  -- Schedule recreation with enough delay for screen dimensions to update
  -- Use 0.2s to ensure Screen:getWidth()/getHeight() return new values.
  -- A window-size toggle has nothing to settle — the screen is unchanged and
  -- the new geometry is already in the constants — so it recreates at once.
  local function recreate()
    self._recreate_func(state)
    settleBelow(above)
  end
  if immediate and rebuilt_below == 0 then
    UIManager:nextTick(recreate)
  else
    UIManager:scheduleIn((immediate and 0 or 0.2) + 0.05 * rebuilt_below, recreate)
  end

  return true
end

-- Handle screen rotation by recreating the viewer with new dimensions
-- This preserves state (text, scroll position, settings) across rotation.
-- A device whose own sensor KOReader reads (a Kobo, a Kindle) hands a turn to
-- the window on top and to nobody else: the window turns the screen itself,
-- through the reader or the file browser underneath, as KOReader's own
-- full-screen lists do (Menu:onSetRotationMode). It did not, so the screen
-- stayed as it was and the window was rebuilt for nothing. An Android device
-- turns its own surface and tells every window (onScreenResize below).
function ChatGPTViewer:onSetRotationMode(rotation)
  local below, w_before, h_before
  if self._recreate_func and rotation ~= nil and rotation ~= Screen:getRotationMode() then
    local ui = ChatGPTViewer.liveUI()
    w_before, h_before = Screen:getWidth(), Screen:getHeight()
    if ui and ui.view and ui.view.onSetRotationMode then
      below = windowsBelow(self, ui)
      ui.view:onSetRotationMode(rotation)
    elseif ui and ui.onSetRotationMode then
      below = windowsBelow(self, ui)
      ui:onSetRotationMode(rotation)
    end
  end
  local handled = self:_handleScreenChange()
  -- The turn was handed to this window alone, so the windows under it know
  -- nothing of it: a list would keep the old screen's shape, a window of
  -- ours its old size. They are told what a resize told to every window
  -- tells them (top first, as that goes): the list lays itself out again,
  -- our window is built again. Nothing to tell after a half turn: the
  -- screen has the size it had.
  if below and #below > 0 and (Screen:getWidth() ~= w_before or Screen:getHeight() ~= h_before) then
    local Event = require("ui/event")
    local size = Screen:getSize()
    for _i, w in ipairs(below) do
      if type(w) == "table" and w.handleEvent and UIManager:isWidgetShown(w) then
        w:handleEvent(Event:new("ScreenResize", size))
      end
    end
  end
  return handled
end

-- Alternative handler for screen resize events (some KOReader builds use this)
function ChatGPTViewer:onScreenResize(dimen)
  return self:_handleScreenChange()
end

-- Capture current viewer state for restoration after recreation
function ChatGPTViewer:captureState()
  -- where the reader is, for the rebuilt window (capturePlace; nil = the top),
  -- and with it whether the newest reply starts a page of its own, as it does
  -- in a window that opened on it: without that the reply followed the question
  -- directly in the rebuilt window, and every page held other text
  local place = self:capturePlace()
  if self.scroll_to_last_question or self._reply_page then
    place = place or {}
    place.reply_page = true
  end
  return {
    title = self.title,
    text = self.text,
    render_markdown = self.render_markdown,
    show_debug_in_chat = self.show_debug_in_chat,
    place = place,
    configuration = self.configuration,
    original_history = self.original_history,
    original_highlighted_text = self.original_highlighted_text,
    reply_draft = self.reply_draft,
    selection_data = self.selection_data,  -- Preserve for "Save to Note" feature
    back_to_popup = self.back_to_popup,
    _kept_note = self._kept_note,
    -- Plugin/UI references for text selection dictionary lookup
    _plugin = self._plugin,
    _ui = self._ui,
    -- Callbacks (will be re-bound by recreate function)
    onAskQuestion = self.onAskQuestion,
    save_callback = self.save_callback,
    export_callback = self.export_callback,
    tag_callback = self.tag_callback,
    pin_callback = self.pin_callback,
    star_callback = self.star_callback,
    get_pin_state = self.get_pin_state,
    get_star_state = self.get_star_state,
    close_callback = self.close_callback,
    settings_callback = self.settings_callback,
    update_debug_callback = self.update_debug_callback,
  }
end

-- How many pages each side of the expected one the Markdown view is read for
-- the place's words
local PLACE_PAGES = 4

--- The place this window shows, to find again in another layout of the same
--- text (the view switched, the window's size toggled, the screen rotated):
--- { ratio = how far through, words = the first words on screen }, nil at the
--- top. Read from KOReader's own widgets: the HTML widget's page (the names
--- are checked against the installed bundle in tests/unit/test_viewer_place.lua)
--- or the plain-text widget's first visible line.
function ChatGPTViewer:capturePlace()
  local w = self.scroll_text_w
  if not w then return nil end
  local box = w.htmlbox_widget
  if box then
    local page, count = tonumber(box.page_number), tonumber(box.page_count)
    if not (page and count and page > 1 and count > 0 and box.document) then return nil end
    return { ratio = (page - 1) / count, words = Place.anchor(Place.pageText(box, page)) }
  end
  local tw = w.text_widget
  local lines = tw and tw.vertical_string_list
  local top = tw and tonumber(tw.virtual_line_num)
  if not (type(lines) == "table" and top and top > 1 and lines[top]) then return nil end
  local words
  if type(tw.text) == "string" then
    local from = Place.byteOfChar(tw.text, lines[top].offset or 1)
    words = Place.anchor(tw.text:sub(from, from + 600))
  end
  return { ratio = (top - 1) / #lines, words = words }
end

--- The place of some words of a text, as capturePlace describes one, for a
--- window that is to open there (`_initial_place`): a chat a search found.
--- @param line string the words, as a row showed them ("… rung by hand when")
--- @param text string the window's text
--- @return table|nil nil when the text does not hold them, or they are too few to find again
function ChatGPTViewer.placeOf(line, text)
  local words = Place.anchor((line:gsub("^… ", "")))
  local at = words and Place.find(text, words)
  -- (anywhere: how far through the text is not how far through its pages where
  -- a long table or code stands before the words)
  return at and { ratio = (at - 1) / #text, words = words, anywhere = true } or nil
end

--- Show the place a capture describes (capturePlace): the copy of its words
--- nearest as far through this layout, else as far through. The Markdown view
--- shows the page the words start on; the plain-text view tops their line.
--- Returns false when there is nothing to do it with.
function ChatGPTViewer:restorePlace(place)
  local w = self.scroll_text_w
  if not (w and w.scrollToRatio and type(place) == "table") then return false end
  local ratio = math.max(0, math.min(1, tonumber(place.ratio) or 0))
  local box = w.htmlbox_widget
  if box then
    local count = tonumber(box.page_count) or 1
    if count <= 1 then return false end
    local expected = math.min(count, 1 + math.floor(ratio * count))
    local target = expected
    if place.words and box.document then
      local function among(from, to)
        local pages = {}
        for n = from, to do pages[#pages + 1] = { number = n, text = Place.pageText(box, n) } end
        return Place.findPage(pages, place.words, expected)
      end
      target = among(math.max(1, expected - PLACE_PAGES), math.min(count, expected + PLACE_PAGES))
        or place.anywhere and among(1, count) or expected
    end
    logger.dbg("KOAssistant: restorePlace md — page", target, "of", count, "expected", expected)
    if target ~= box.page_number then
      -- mid-page ratio: 1 + floor(count * (target - 0.5) / count) == target
      w:scrollToRatio((target - 0.5) / count)
    end
    return true
  end
  local tw = w.text_widget
  local lines = tw and tw.vertical_string_list
  if not (type(lines) == "table" and #lines > 0 and tw.lines_per_page) then return false end
  local line
  if place.words and type(tw.text) == "string" then
    local at = Place.find(tw.text, place.words, math.floor(ratio * #tw.text))
    if at then line = Place.lineOfChar(lines, Place.charOfByte(tw.text, at)) end
  end
  line = line or (1 + math.floor(ratio * #lines))
  logger.dbg("KOAssistant: restorePlace txt — line", line, "of", #lines)
  topAlignLine(w, line)
  return true
end

-- Helper to get display name for text alignment
local function getAlignmentDisplayName(align)
  if align == "justify" then return _("Justified")
  elseif align == "right" then return _("Right")
  elseif align == "left" then return _("Left")
  else return _("Auto")
  end
end

-- Helper to get display name for the chat window size (global setting)
local function getWindowSizeDisplayName()
  return UIConstants.expandedWindows() and _("Expanded") or _("Standard")
end

-- Persist a features.* viewer setting so it survives across viewer opens.
-- Mirrors koassistant/ui/dialogs.lua's settings_callback, but also handles the many
-- artifact/cache/X-Ray viewer construction sites that never wire a settings_callback
-- (they DO pass _plugin) — otherwise the gear-cycled value only lived in memory (#94).
function ChatGPTViewer:persistFeatureSetting(feature_key, value)
  if self.configuration and self.configuration.features then
    self.configuration.features[feature_key] = value
  end
  if self.settings_callback then
    self.settings_callback("features." .. feature_key, value)
  elseif self._plugin and self._plugin.settings then
    local features = self._plugin.settings:readSetting("features") or {}
    features[feature_key] = value
    self._plugin.settings:saveSetting("features", features)
    self._plugin.settings:flush()
    if self._plugin.updateConfigFromSettings then
      self._plugin:updateConfigFromSettings()
    end
  end
end

-- Show viewer settings dialog (font size, text alignment)
--- Whether this window is a chat with a Reply button (B806): the windows
--- whose gear names the model the next reply goes to. A dictionary or
--- translate window gets there through its way on to the chat; a translation
--- no model wrote has no reply at all.
function ChatGPTViewer:hasReplyModel()
  if self.simple_view or self.minimal_buttons or self.translate_view then return false end
  if not (self.onAskQuestion and self.configuration) then return false end
  if not (self._plugin and self._plugin.settings) then return false end
  return not self:isMachineTranslation()
end

--- The rows this chat's gear and its reply box start with (B806): the model
--- the next reply goes to, and Quick Settings. The model's list has two tabs:
--- For this chat (a pick is THIS chat's model, written on the chat's own
--- config, never the shared one) and Global (the reader's model for good,
--- which the chat then follows). Under the model, the chat's AI response
--- language (B893, chatLanguageSpec). A window with no reply gets Quick
--- Settings alone.
-- @param close function that closes the menu the rows are in
-- @param after function run after a pick or when the panel closes (may be nil)
function ChatGPTViewer:chatGearRows(close, after)
  local plugin = self._plugin
  if not (plugin and plugin.settings and plugin.onKOAssistantAISettings) then return {} end
  local ModelSwitch = require("koassistant.ui.model_switch")
  if not self:hasReplyModel() then
    local rows = ModelSwitch.gearRows(plugin, { close = close, after = after })
    return { rows[#rows] }
  end
  local viewer = self
  return ModelSwitch.gearRows(plugin, {
    close = close,
    after = after,
    chat = {
      target = function()
        return require("koassistant.ui.dialogs").replyTarget(viewer.configuration, plugin)
      end,
      -- Whether the chat has no model of its own: it was told to follow, or
      -- nothing was picked for it (in its gear, with a long-press on Send or
      -- on the action that started it) and its next reply goes to the
      -- reader's model anyway. A chat started on a model of its own (an
      -- action's, the Quick preset's) is on a model of its own.
      follows = function()
        local f = type(viewer.configuration) == "table" and viewer.configuration.features or {}
        local sm = f._session_model
        if type(sm) == "table" then return sm.follow == true end
        if type(f._run_model) == "table" and f._run_model.provider then return false end
        local provider, model = require("koassistant.ui.dialogs").replyTarget(viewer.configuration, plugin)
        return provider == plugin:getCurrentProvider() and model == plugin:getCurrentModel()
      end,
      pick = function(provider, model) viewer:pickChatModel(provider, model) end,
      -- the reply's own rule reads this as "the reader's model as it is at
      -- the send" (applyQuickReplyOverrides), so a chat started on another
      -- model follows too
      follow = function()
        local cfg = require("koassistant.ui.dialogs").privateChatConfig(viewer)
        cfg.features = cfg.features or {}
        cfg.features._session_model = { follow = true }
      end,
    },
    language = self:chatLanguageSpec(),
  })
end

--- This chat's own model from now on (its gear's pick, and the one picked when
--- a picture was to go to a model that reads none): the reader's model stays
--- what it is.
function ChatGPTViewer:pickChatModel(provider, model)
  local cfg = require("koassistant.ui.dialogs").privateChatConfig(self)
  cfg.features = cfg.features or {}
  cfg.features._session_model = { provider = provider, model = model }
end

--- The chat's AI response language, for its gear (B893): nil when its system
--- text names no language (a chat an action that names its own started:
--- Translate, the dictionary). A pick is the chat's own (its private config,
--- written through to the saved chat); Follow takes it away and the chat is
--- answered as its system text was built.
function ChatGPTViewer:chatLanguageSpec()
  local cfg = self.configuration
  local system = type(cfg) == "table" and cfg.system or nil
  if type(system) ~= "table" or type(system.components) ~= "table"
      or type(system.components.language) ~= "string" then
    return nil
  end
  local viewer = self
  return {
    picked = function()
      local f = type(viewer.configuration) == "table" and viewer.configuration.features
      return type(f) == "table" and f._session_language or nil
    end,
    -- the language the chat's own system text names (nil for a chat saved
    -- before it was recorded: the global one is named)
    follows = function()
      local sys = type(viewer.configuration) == "table" and viewer.configuration.system
      return type(sys) == "table" and sys.response_language or nil
    end,
    pick = function(language)
      local private = require("koassistant.ui.dialogs").privateChatConfig(viewer)
      private.features = private.features or {}
      private.features._session_language = language
      -- false: Follow (a patch cannot remove a key)
      viewer:saveControlState({ language = language or false })
    end,
    say = true,
  }
end

function ChatGPTViewer:showViewerSettings()
  local dialog  -- declared first so the button closures below capture this local

  -- What the next message goes to, and the way to the settings, first and
  -- above a double line: the rows under it are how this window looks. A page
  -- of the plugin's own puts its own settings above them
  local function close() UIManager:close(dialog) end
  local page = self.full_page
  local buttons = page and page.gear_rows and page.gear_rows(close) or {}
  for _idx, row in ipairs(self:chatGearRows(close)) do table.insert(buttons, row) end
  if #buttons > 0 then table.insert(buttons, {}) end
  local display_rows = {
    {
      {
        text = _("Font Size") .. ": " .. self.markdown_font_size,
        callback = function()
          UIManager:close(dialog)
          self:showFontSizeSpinner()
        end,
      },
    },
    {
      {
        text = _("Alignment") .. ": " .. getAlignmentDisplayName(self.text_align),
        callback = function()
          self:cycleAlignment()
          -- Reopen settings to show updated label
          UIManager:close(dialog)
          self:showViewerSettings()
        end,
      },
    },
    {
      {
        text = _("Reset to Defaults"),
        callback = function()
          UIManager:close(dialog)
          self:resetViewerSettings()
        end,
      },
    },
  }
  for _idx, row in ipairs(display_rows) do table.insert(buttons, row) end

  -- This window, in a group of its own (an empty row renders as ButtonTable's
  -- double rule) below Reset to Defaults, which covers the rendering controls
  -- above it, not these.
  -- Its view and its quote come first (this chat's alone; buttons of its row
  -- too, for who wants them there), then Window Size, the global setting,
  -- surfaced here as a shortcut because this is where you
  -- notice you want the room: skipped on compact_view, which the setting does
  -- not govern, and on a full page, which has the whole screen.
  -- Show Excerpt (dictionary windows) is the Dictionary Settings toggle,
  -- surfaced here for the same reason. Last, which buttons the window's row
  -- has: its list, as the gear of the window where a reader types has Toolbar
  -- Buttons…
  local own_rows, buttons_door = require("koassistant.ui.window_buttons").gearRows(self, close)
  if not self.compact_view and not page then
    table.insert(own_rows, {
      {
        text = _("Window Size") .. ": " .. getWindowSizeDisplayName(),
        callback = function()
          UIManager:close(dialog)
          self:cycleWindowSize()
        end,
      },
    })
  end
  if self.compact_view or self.dictionary_view then
    local excerpt_on = self.configuration and self.configuration.features
      and self.configuration.features.dictionary_show_excerpt == true
    table.insert(own_rows, {
      {
        text = T(_("Show Excerpt: %1"), excerpt_on and _("On") or _("Off")),
        callback = function()
          UIManager:close(dialog)
          self:toggleExcerpt()
        end,
      },
    })
  end
  if buttons_door then table.insert(own_rows, buttons_door) end
  if #own_rows > 0 then
    table.insert(buttons, {})
    for _idx, row in ipairs(own_rows) do table.insert(buttons, row) end
  end
  if not page then table.insert(buttons, {}) end

  -- Export on the gear is for chat-style views only: it exports the CONVERSATION
  -- (showExportDialog needs chat history). Artifact (simple_view) viewers have no
  -- history AND their own Export button, so the gear entry is skipped there (it
  -- would otherwise fail with "No chat to export"). Slice (e) note B.
  -- A window whose row is the reader's (window_buttons.lua) has Export, Show
  -- Reasoning and Show Sources as buttons, on the row or under More…: its
  -- gear holds settings alone.
  local as_buttons = self._row_buttons and self._row_buttons.defs.export_chat ~= nil
  if self.back_to_popup and not as_buttons then
    table.insert(buttons, { {
      text = _("Back to Popup"),
      callback = function()
        close()
        self:backToPopup()
      end,
    } })
  end
  if not self.simple_view and not as_buttons then
    table.insert(buttons, {
      {
        text = _("Export"),
        callback = function()
          UIManager:close(dialog)
          self:showExportDialog()
        end,
        hold_callback = function()
          UIManager:close(dialog)
          self:showExportDialog(true)
        end,
      },
    })
  end

  -- Show Reasoning / Show Sources need conversation history, which artifact
  -- (simple_view) viewers never have — caches persist only used_reasoning /
  -- web_search_used booleans, so there is no content to show and the rows sat
  -- permanently disabled there. Skip them like Export above; the Info button
  -- already reports "Reasoning: Yes" / "Web search: Yes" for artifacts.
  if not self.simple_view and not as_buttons then
    table.insert(buttons, {
      {
        text = require("koassistant.ui.window_buttons").menuText({ id = "show_reasoning" }, self),
        enabled_func = function()
          return self:hasReasoningContent()
        end,
        callback = function()
          UIManager:close(dialog)
          self:showReasoningViewer()
        end,
      },
    })
    table.insert(buttons, {
      {
        text = _("Show Sources"),
        enabled_func = function()
          return self:hasProvenanceContent()
        end,
        callback = function()
          UIManager:close(dialog)
          self:showProvenanceViewer()
        end,
      },
    })
  end
  if not page then
    table.insert(buttons, {
      {
        text_func = function()
          return self.show_debug_in_chat and _("Hide Debug") or _("Show Debug")
        end,
        callback = function()
          UIManager:close(dialog)
          self:toggleDebugMode()
        end,
      },
    })
  end

  dialog = ButtonDialog:new{
    shrink_unneeded_width = true,
    anchor = self._titlebar and self._titlebar.left_button and function()
        return self._titlebar.left_button.image.dimen, true
    end or nil,
    buttons = buttons,
  }
  UIManager:show(dialog)
end

-- Cycle text alignment left -> justify -> right -> left, persist, re-render, and toast.
-- Shared by the gear (showViewerSettings) and the MD/TXT quick menu so both behave
-- identically; each caller reopens its own dialog afterward.
function ChatGPTViewer:cycleAlignment()
  local order = {"auto", "left", "justify", "right"}
  local current = self.text_align or "auto"
  local idx = 1
  for i, v in ipairs(order) do
    if v == current then idx = i; break end
  end
  local next_align = order[(idx % #order) + 1]
  self.text_align = next_align
  -- Keep the plain-text path in step (recon 2g): a later MD/TXT toggle
  -- rebuilds with this value
  self.justified = next_align == "justify"
  self:persistFeatureSetting("text_align", next_align)
  self:refreshMarkdownDisplay()
  UIManager:show(Notification:new{
    text = T(_("Alignment: %1"), getAlignmentDisplayName(next_align)),
    timeout = 2,
  })
end

-- Show Excerpt on the gear of dictionary windows: the Dictionary Settings
-- toggle (saved), and this window redrawn with or without the excerpt. The
-- line was worked out when the lookup ran (history.excerpt_line); a lookup
-- that sent no context has none, and only the setting changes. A compact
-- popup reopens at the height its new text needs.
function ChatGPTViewer:toggleExcerpt()
  local features = self.configuration and self.configuration.features
  local on = not (features and features.dictionary_show_excerpt == true)
  self:persistFeatureSetting("dictionary_show_excerpt", on)
  local history = self.original_history
  local line = history and history.excerpt_line
  if line then
    history.source_excerpt = on and line or nil
    -- The excerpt stands in for the quote, which dictionary windows hide
    self.hide_highlighted_text = not on
    if features then features.hide_highlighted_text = not on end
    local render_config = {}
    for k, v in pairs(self.configuration) do render_config[k] = v end
    render_config.features = {}
    for k, v in pairs(features or {}) do render_config.features[k] = v end
    render_config.features.show_debug_in_chat = self.show_debug_in_chat
    self.text = history:createResultText(self.original_highlighted_text or "", render_config)
    if not (self.compact_view and self:_handleScreenChange(true)) then
      self:update(self.text, false)
    end
  end
  UIManager:show(Notification:new{
    text = T(_("Show Excerpt: %1"), on and _("On") or _("Off")),
    timeout = 2,
  })
end

-- Toggle the GLOBAL window size (the setting Window Size) from the gear.
-- Sticky, not a per-window mode: the next chat, artifact, quiz and streaming
-- dialog all follow it. The live window is rebuilt where it can be: a chat
-- window through the _recreate_func its construction site wired, a saved
-- result's window through its own (rebuilderOf). A window with neither (a
-- dictionary or translate window built without one) gets the change at the
-- next open, which the notification says.
function ChatGPTViewer:cycleWindowSize()
  local next_value = UIConstants.expandedWindows() and "standard" or "expanded"
  self:persistFeatureSetting("chat_window_size", next_value)
  -- Push it straight into the constants too: persistFeatureSetting's
  -- settings_callback path does not run updateConfigFromSettings.
  UIConstants.setExpandedWindows(next_value == "expanded")
  local rebuilt = self:_rebuildWithThoseBelow()
  UIManager:show(Notification:new{
    text = rebuilt and T(_("Window size: %1"), getWindowSizeDisplayName())
      or T(_("Window size: %1 (from the next window)"), getWindowSizeDisplayName()),
    timeout = 2,
  })
end

--- The languages to run this window's action again in (the Language button of
--- the translate window and of the compact dictionary window): a list that
--- hangs from the button. A pick closes the window and starts the same action
--- over in that language, for this run alone.
--- @param set function(features, lang): writes the pick into the run's own
--- features (lang is the English id, which the direction rule reads)
function ChatGPTViewer:chooseRunLanguage(set)
  local source = self.configuration
  if not (source and source._rerun_action) then return end
  local plugin = source._rerun_plugin
  local languages = plugin and plugin.getCombinedLanguages and plugin:getCombinedLanguages() or {}
  if #languages == 0 then
    UIManager:show(Notification:new{
      text = _("Configure languages in Settings first"),
      timeout = 2,
    })
    return
  end
  local dialog
  local rows = {}
  for _idx, lang in ipairs(languages) do
    table.insert(rows, {{
      text = Languages.getDisplay(lang),  -- Native script display
      align = "left",
      callback = function()
        UIManager:close(dialog)
        -- A config copy of its own; the _rerun_* keys (complex objects) stay out
        local new_config = {}
        for k, v in pairs(source) do
          if type(k) ~= "string" or not k:match("^_rerun_") then
            new_config[k] = v
          end
        end
        new_config.features = {}
        for k, v in pairs(source.features) do
          new_config.features[k] = v
        end
        set(new_config.features, lang)
        UIManager:close(self)
        require("koassistant.ui.dialogs").executeDirectAction(
          source._rerun_ui, source._rerun_action,
          self.original_highlighted_text, new_config, plugin,
          -- Same action again: its run option (B345) stays with the window
          source._rerun_run_variant and { run_variant = source._rerun_run_variant } or nil)
      end,
    }})
  end
  dialog = ButtonDialog:new{
    buttons = rows,
    shrink_unneeded_width = true,
    anchor = self:_anchorToButton("change_language"),
  }
  UIManager:show(dialog)
end

-- Where a menu opened by one of this window's buttons hangs, for a
-- ButtonDialog's `anchor`: from the button, from More… for one that is a row of
-- it, from the gear for one that is a row of the gear's (WindowButtons.anchor).
function ChatGPTViewer:_anchorToButton(button_id)
  return require("koassistant.ui.window_buttons").anchor(self, button_id)
end

-- A button's words after what it does changed (MD ON / TXT ON, Hide / Show
-- Quote; WindowButtons.relabel). One that is under More… has nothing to
-- change: its row is made when that menu opens. One that shows its icon
-- keeps it.
function ChatGPTViewer:_relabelButton(button_id, text)
  local WindowButtons = require("koassistant.ui.window_buttons")
  if WindowButtons.showsIcon(self, button_id) then return end
  WindowButtons.relabel(self.button_table, button_id, text)
end

-- A long press on Show / Hide Highlighted Text: the Settings' own row, for the chats to come (the
-- tap is this chat's alone, as with the view switch)
function ChatGPTViewer:showQuoteQuickSettings()
  local QuickPanel = require("koassistant.ui.quick_panel")
  local entry = self._plugin and QuickPanel.entry(self._plugin, "show_quote")
  if not entry then return end
  QuickPanel.list(self._plugin, _("Show Highlighted Text (new chats)"),
    entry.menu_item.sub_item_table or entry.menu_item.sub_item_table_func(), nil, self:_anchorToButton("toggle_highlight"))
end

-- Quick display settings, opened by long-pressing the MD/TXT toggle (slice (e) note
-- E): a focused subset of the gear's rendering controls, anchored to the toggle
-- button. Font size and alignment apply to markdown rendering; strip-markdown applies
-- to plain-text mode -- each takes effect in its relevant mode.
function ChatGPTViewer:showRenderingQuickSettings()
  -- Global default for the view mode (the TAP toggle is per-chat since
  -- 2026-08-12). Read/write the settings truth, NOT this viewer's config —
  -- flipping the default must not yank the chat in front of you.
  local function globalRenderMarkdown()
    if self._plugin and self._plugin.settings then
      local f = self._plugin.settings:readSetting("features") or {}
      return f.render_markdown ~= false
    end
    local f = self.configuration and self.configuration.features or {}
    return f.render_markdown ~= false
  end
  local function setGlobalRenderMarkdown(v)
    if self.settings_callback then
      self.settings_callback("features.render_markdown", v)
    elseif self._plugin and self._plugin.settings then
      local f = self._plugin.settings:readSetting("features") or {}
      f.render_markdown = v
      self._plugin.settings:saveSetting("features", f)
      self._plugin.settings:flush()
      if self._plugin.updateConfigFromSettings then
        self._plugin:updateConfigFromSettings()
      end
    end
  end
  local dialog
  dialog = ButtonDialog:new{
    shrink_unneeded_width = true,
    anchor = self:_anchorToButton("toggle_markdown"),
    title = _("Display"),
    buttons = {
      {{
        -- The default any chat follows until its MD/TXT is tapped (tapped
        -- chats keep their explicit per-chat choice)
        text = _("Default view mode") .. ": "
          .. (globalRenderMarkdown() and _("Markdown") or _("Plain Text")),
        callback = function()
          setGlobalRenderMarkdown(not globalRenderMarkdown())
          UIManager:close(dialog)
          self:showRenderingQuickSettings()
        end,
      }},
      {{
        text = _("Latest Reply on New Page") .. ": "
          .. (not (self.configuration and self.configuration.features
               and self.configuration.features.chat_exchange_page_breaks == false)
              and _("On") or _("Off")),
        callback = function()
          local cur = not (self.configuration and self.configuration.features
              and self.configuration.features.chat_exchange_page_breaks == false)
          self:persistFeatureSetting("chat_exchange_page_breaks", not cur)
          if self.render_markdown then
            self:rebuildScrollWidget()
          end
          UIManager:close(dialog)
          self:showRenderingQuickSettings()
        end,
      }},
      {{
        text = _("Font Size") .. ": " .. self.markdown_font_size,
        callback = function()
          UIManager:close(dialog)
          self:showFontSizeSpinner()
        end,
      }},
      {{
        text = _("Alignment") .. ": " .. getAlignmentDisplayName(self.text_align),
        callback = function()
          -- Shared with the gear's Alignment row (identical behavior).
          self:cycleAlignment()
          UIManager:close(dialog)
          self:showRenderingQuickSettings()
        end,
      }},
      {{
        text = _("Strip Markdown in Plain Text") .. ": "
          .. (self.strip_markdown_in_text_mode and _("On") or _("Off")),
        callback = function()
          self.strip_markdown_in_text_mode = not self.strip_markdown_in_text_mode
          self:persistFeatureSetting("strip_markdown_in_text_mode", self.strip_markdown_in_text_mode)
          -- Only affects plain-text mode; re-render in place when that mode is active.
          if not self.render_markdown then
            self:rebuildScrollWidget()
          end
          UIManager:close(dialog)
          self:showRenderingQuickSettings()
        end,
      }},
    },
  }
  UIManager:show(dialog)
end

-- Show font size spinner
function ChatGPTViewer:showFontSizeSpinner()
  local spin_widget = SpinWidget:new{
    title_text = _("Font Size"),
    value = self.markdown_font_size,
    value_min = 12,
    value_max = 32,
    value_step = 1,
    default_value = 20,
    ok_text = _("Set"),
    callback = function(spin)
      self.markdown_font_size = spin.value

      -- Save to configuration and persist (via _plugin fallback too, so it sticks on
      -- artifact/X-Ray viewers that carry no settings_callback — #94)
      self:persistFeatureSetting("markdown_font_size", spin.value)

      -- Refresh display
      self:refreshMarkdownDisplay()

      UIManager:show(Notification:new{
        text = T(_("Font size set to %1"), spin.value),
        timeout = 2,
      })
    end,
  }
  UIManager:show(spin_widget)
end

-- Reset viewer settings to defaults
function ChatGPTViewer:resetViewerSettings()
  self.markdown_font_size = 20
  self.text_align = "auto"
  self.justified = false

  -- Save to configuration and persist (via _plugin fallback too, so Reset sticks on
  -- artifact/X-Ray viewers that carry no settings_callback — #94)
  self:persistFeatureSetting("markdown_font_size", 20)
  self:persistFeatureSetting("text_align", "auto")

  -- Refresh display
  self:refreshMarkdownDisplay()

  UIManager:show(Notification:new{
    text = _("Settings reset to defaults"),
    timeout = 2,
  })
end

-- Refresh the markdown display after settings change
function ChatGPTViewer:refreshMarkdownDisplay()
  -- (Plain Text has one fixed size, but for a page of the plugin's own)
  if not self.render_markdown and not self.full_page then
    return
  end
  -- The one Markdown pipeline (the math pass, the IPA fix, the direction pass
  -- with the alignment, the page breaks): a font size, alignment or Reset
  -- rebuilt through a hand copy that had drifted (no math, no alignment
  -- swap; the sweep of 2026-11-06)
  self:rebuildScrollWidget()
end

-- Shared text-mode pipeline (koassistant/ui/minimal_popup.lua): the popup renders in
-- a bare TextBoxWidget — same widget class as this viewer's plain-text mode — so it
-- reuses THESE passes (PTF bold + LRM bidi fixes + IPA reorder + dominant-RTL
-- detection) rather than growing its own. Any text-mode rendering fix made here
-- reaches the popup for free.
ChatGPTViewer.stripMarkdown = stripMarkdown
-- the task-list passes, for tests
ChatGPTViewer._taskListBoxes = taskListBoxes
ChatGPTViewer._taskListItems = taskListItems
ChatGPTViewer._tables = preprocessMarkdownTables
ChatGPTViewer._lineParagraphs = lineParagraphs
ChatGPTViewer._typedLineParagraphs = typedLineParagraphs
ChatGPTViewer._linesAreParagraphs = linesAreParagraphs
ChatGPTViewer.fixIPABidi = fixIPABidi
ChatGPTViewer.hasDominantRTL = hasDominantRTL

-- The Markdown pipeline and the CSS for a window that is not this viewer
-- (the streaming window's Markdown view, koassistant/request/stream_handler.lua):
-- opts = { features = the request's features, text_align = the setting }.
-- The exchange page breaks need the transcript markers, which a streamed
-- answer has none of, so none are added there.
local function standInViewer(opts)
  opts = opts or {}
  local features = opts.features or {}
  return {
    render_math = features.render_math ~= false,
    text_align = opts.text_align or features.text_align or "auto",
    configuration = { features = features },
    no_transcript = true,
  }
end
function ChatGPTViewer.markdownHtml(text, opts)
  return (markdownHtml(standInViewer(opts), text, {}))
end
-- The pipeline's two halves (see markdownBlocks above): the first for a
-- piece of the text, nil and the error when the Markdown library fails on
-- it; the second for the joined HTML of the pieces
function ChatGPTViewer.markdownBlocks(text, opts)
  return markdownBlocks(standInViewer(opts), text, { quiet = true })
end
function ChatGPTViewer.markdownFinish(html_body, opts)
  return (finishHtml(standInViewer(opts), html_body, {}))
end
-- A model's thinking (the blocks of its Markdown, and its text) in the look
-- that tells it from an answer; `set_in` = under a heading, a little to the
-- side its lines begin on
function ChatGPTViewer.thinkingHtml(blocks, text, set_in)
  local style = ""
  if set_in then
    style = Bidi.mainDirection(text) == "rtl" and ' style="margin-right:1em"' or ' style="margin-left:1em"'
  end
  return '<div class="koa-thinking"' .. style .. ">" .. blocks .. "</div>"
end
-- Returns the style sheet and the folder its fonts are found from: a window
-- built on this style sheet passes the folder as html_resource_directory
function ChatGPTViewer.viewerCSS(text_align, features, html_body)
  local font_css, font_dir = ScriptFonts.css(features, html_body)
  return getViewerCSS(text_align or "auto", font_css), font_dir
end

-- Exported for the stream capture side (2026-08-15): the occurrence ordinal
-- must be counted against the SAME anchor the viewer will extract, so the
-- extractor is shared rather than duplicated (inline-required there — no
-- module cycle: capture runs long after both modules are loaded)
ChatGPTViewer.extractCarryAnchor = extractCarryAnchor

--- Whether a dictionary window (compact or full-size) shows Plain Text
--- whatever the View Mode: Dictionary Settings' Plain Text. One rule
--- for the window (`window` = the viewer, whose caller may have set its kind
--- on it) and for the stream that fills it (the request's features alone:
--- StreamMarkdown.applies).
function ChatGPTViewer.dictionaryPlainText(features, window)
    if type(features) ~= "table" or not features.dictionary_text_mode then return false end
    return (features.compact_view or features.dictionary_view
        or (window and (window.compact_view or window.dictionary_view))) and true or false
end
-- Test seam (tests/unit/test_viewer_landing.lua): the spacer after the label
ChatGPTViewer._applyExchangePageBreaks = applyExchangePageBreaks

return ChatGPTViewer
