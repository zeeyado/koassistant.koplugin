--[[
An X-Ray's pages in the chat windows' drawing (B718): an entry, where things
stand, one step of an entry's history, a name carried from an earlier book.

A page is a list of blocks: the pieces of an entry (XrayParser.itemDetail)
and what the browser puts around them. XrayPage.text writes it as text, for
the Plain Text view and for a chat about words selected in it; XrayPage.html
writes it for the Markdown view, on the chat window's stylesheet and the few
rules of XrayPage.CSS. An entry's words are data: shown as written, never
read as Markdown. In the Markdown view a page can show names in its running
text as links (`names`): a tap on one is its caller's.

What a block is says how it is drawn:
  title      the page's own heading (how far into the book, in a history)
  name       an entry's name, `note` (its role, an event's chapter) quiet
             under it; smaller where the page has a title of its own, and
             where the name is a sentence (an event's)
  quiet      a small grey line about the entry
  text       running text, a paragraph for each of its lines
  labelled   running text after a bold label
  heading    a heading over the blocks after it
  list       a heading and its lines as a list
  book       what another book says: its title, then its text
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local XrayPage = {}

-- What a page adds to the chat window's own stylesheet. The blocks are plain
-- tags: the direction pass (koassistant/ui/bidi.lua) gives a block its
-- direction only where it carries no attribute, so h6 is the quiet line and
-- h4 another book's title. A link's rule names the block it stands in: MuPDF's
-- own (blue, a dark grey on e-ink) outranks one for a bare `a`.
XrayPage.CSS = [[

h1 { margin: 0 0 0.1em 0; }
h3 { margin: 1.2em 0 0.3em 0; }
h4 { font-size: 1em; margin: 0.5em 0 0 0; }
h6 { font-size: 0.85em; font-weight: normal; color: #555555; margin: 0.2em 0 0 0; }
h1 + p, h3 + p, h6 + p { margin-top: 0.75em; }
h4 + p { margin: 0.1em 0 0 0; }
p + h6, ul + h6 { margin-top: 0.9em; }
p a, li a { color: #000000; text-decoration: underline; }
]]

-- What a name's link leads to: a scheme of the page's own (letters alone, or
-- an older MuPDF takes it for a place in the document) and the link's number
local NAME_LINK = "koaentry://"

local function escape(s)
    return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end
XrayPage.escape = escape

-- A line of running text, the names found in it as links
local function lineHtml(line, find)
    local out, at = {}, 1
    for _idx, name in ipairs(find and find(line) or {}) do
        out[#out + 1] = escape(line:sub(at, name.s - 1))
        out[#out + 1] = '<a href="' .. name.uri .. '">' .. escape(line:sub(name.s, name.e)) .. "</a>"
        at = name.e + 1
    end
    out[#out + 1] = escape(line:sub(at))
    return table.concat(out)
end

--- Text as written, a paragraph for each of its lines (HTML reads a line
--- break as a space).
--- @param text string
--- @param before string|nil HTML that opens the first paragraph
--- @param find function|nil the names in a line that are links (XrayPage.html)
--- @return string
function XrayPage.paragraphs(text, before, find)
    local out = {}
    for line in (text .. "\n"):gmatch("(.-)\n") do
        if line:find("%S") then
            out[#out + 1] = "<p>" .. (#out == 0 and before or "") .. lineHtml(line, find) .. "</p>"
        end
    end
    return table.concat(out)
end

-- A label as a heading: without the colon it has before running text (with
-- the space some languages put there)
local function asHeading(label)
    local bare = label:gsub("%s+$", ""):gsub(":$", ""):gsub("\239\188\154$", "")
    return (bare:gsub("%s+$", ""):gsub("\194\160$", ""):gsub("\226\128\175$", ""))
end
XrayPage._asHeading = asHeading  -- test seam

-- A name longer than this (in characters) is a sentence, and drawn smaller
local LONG_NAME = 60

--- The page for the Markdown view.
--- @param blocks table
--- @param find function|nil find(line) → the names in a line of running text
---   that are links, { { s, e = its bytes, uri }, ... } in order; asked for
---   the page's lines from first to last (never for a heading, the entry's
---   own name, a label or a quiet line)
--- @return string HTML
function XrayPage.html(blocks, find)
    local titled = false
    for _idx, b in ipairs(blocks) do titled = titled or b.kind == "title" end
    local out = {}
    local function add(tag, text)
        out[#out + 1] = "<" .. tag .. ">" .. escape(text) .. "</" .. tag .. ">"
    end
    for _idx, b in ipairs(blocks) do
        if b.kind == "title" then
            add("h1", b.text)
        elseif b.kind == "name" then
            local _rest, length = b.text:gsub("[^\128-\191]", "")
            add((titled or length > LONG_NAME) and "h3" or "h1", b.text)
            if b.note then add("h6", b.note) end
        elseif b.kind == "quiet" then
            add("h6", b.text)
        elseif b.kind == "text" then
            out[#out + 1] = XrayPage.paragraphs(b.text, nil, find)
        elseif b.kind == "labelled" then
            out[#out + 1] = XrayPage.paragraphs(b.text, "<b>" .. escape(b.label) .. "</b> ", find)
        elseif b.kind == "heading" then
            add("h3", asHeading(b.text))
        elseif b.kind == "list" then
            add("h3", asHeading(b.label))
            out[#out + 1] = "<ul>"
            for _idx2, line in ipairs(b.items) do
                out[#out + 1] = "<li>" .. lineHtml(line, find) .. "</li>"
            end
            out[#out + 1] = "</ul>"
        elseif b.kind == "book" then
            add("h4", b.title)
            if b.text ~= "" then out[#out + 1] = XrayPage.paragraphs(b.text, nil, find) end
        end
    end
    return table.concat(out)
end

-- The kinds that follow the block before them without a blank line, in text
local CLOSE_UP = {
    quiet = { quiet = true, title = true },
    book = { book = true, heading = true },
}

--- The page as text: the blocks with a blank line between them, quiet lines
--- under one another and the books as a list under their heading.
--- @param blocks table
--- @return string
function XrayPage.text(blocks)
    local out, before = {}, nil
    for _idx, b in ipairs(blocks) do
        local text = b.text
        if b.kind == "name" then
            text = b.line or b.text
        elseif b.kind == "labelled" then
            text = b.label .. " " .. b.text
        elseif b.kind == "list" then
            text = b.label .. "\n- " .. table.concat(b.items, "\n- ")
        elseif b.kind == "book" then
            text = b.text ~= "" and T(_("%1: %2"), b.title, b.text) or b.title
        end
        if before then
            out[#out + 1] = CLOSE_UP[b.kind] and CLOSE_UP[b.kind][before] and "\n" or "\n\n"
        end
        out[#out + 1] = (text:gsub("%s+$", ""))
        before = b.kind
    end
    return table.concat(out)
end

--- What the group's other books say about an entry, apart from the entry
--- itself: one block for each book, under one heading. A book that handed
--- this entry a line says that line; the start of its own entry stands there
--- only where it handed none.
--- @param pieces table the entry's pieces (its "book" pieces are those lines)
--- @param also table|nil the group's books that have this entry: { { file,
---   title, label = the title as shown (default: title), text }, ... }
--- @param heading string the words over them
--- @return table the entry's own pieces
--- @return table the heading and the books (empty when no book says anything)
function XrayPage.splitBooks(pieces, also, heading)
    -- (a line knows its book by the file; one from before that by the title)
    local function key(title) return tostring(title):lower():gsub("^%s+", ""):gsub("%s+$", "") end
    local own, books, by_file, by_title = {}, {}, {}, {}
    for _idx, b in ipairs(pieces) do
        if b.kind ~= "book" then
            own[#own + 1] = b
        else
            books[#books + 1] = b
            if b.file then by_file[b.file] = true else by_title[key(b.title)] = true end
        end
    end
    for _idx, b in ipairs(also or {}) do
        if not (b.file and by_file[b.file]) and not by_title[key(b.title)] then
            books[#books + 1] = { kind = "book", title = b.label or b.title, text = b.text or "", file = b.file }
        end
    end
    if #books > 0 then table.insert(books, 1, { kind = "heading", text = heading }) end
    return own, books
end

--- Opens a page: the chat window over the whole screen, holding the page
--- (ChatGPTViewer's `full_page`). It follows the reader's view, text size and
--- alignment, its gear holds the settings, and on a turned screen it is built
--- again at the same place.
--- @param opts table {
---   blocks = the page, title = the title bar's words,
---   buttons = its rows of buttons, or a function that builds them (asked
---     again for a turned screen),
---   file, book_title = the X-Ray's book, ui = the reader, when it shows that book,
---   plugin, configuration,
---   describe = function: what the page is, for a chat about words selected
---     in it (koassistant/ui/window_chat.lua),
---   after_settings = function: called when the X-Ray Settings panel, opened
---     from the page's gear, closes,
---   prev, next = where a page key or a tap goes at the text's ends,
---   names = function(text): the finder of the names in the page's text that
---     lead somewhere (XrayParser.nameFinder's), or nil,
---   on_name = function(name, box): one of them was tapped (`box` = where it
---     stands on the screen); without it no name is a link,
---   place = where in the text to open it (the window's capturePlace), or nil,
---   close_callback, on_open = function(window): each time the window is
---     built, for who keeps a reference to it }
--- @return table the window
function XrayPage.show(opts)
    local UIManager = require("ui/uimanager")
    local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
    local plugin = opts.plugin
    local text = XrayPage.text(opts.blocks)
    -- The names that are links, by the number in their link. None where a tap
    -- on a link does nothing: no touch screen, or KOReader's own setting for
    -- links in a text switched off
    local names, find = {}, nil
    if opts.names and opts.on_name and require("device"):isTouchDevice()
            and not G_reader_settings:isFalse("tap_to_follow_links") then
        find = opts.names(text)
    end
    local page = {
        html = XrayPage.html(opts.blocks, find and function(line)
            local found = find(line)
            for _idx, name in ipairs(found) do
                names[#names + 1] = name
                name.uri = NAME_LINK .. #names
            end
            return found
        end), css = XrayPage.CSS,
        prev = opts.prev, next = opts.next,
    }
    if #names > 0 then
        page.on_link = function(link, widget)
            local name = names[tonumber(tostring(link.uri):match("^" .. NAME_LINK .. "(%d+)$"))]
            if not name then return false end
            opts.on_name(name, {
                x = widget.dimen.x + link.x0, y = widget.dimen.y + link.y0,
                w = link.x1 - link.x0, h = link.y1 - link.y0,
            })
            return true
        end
    end
    if plugin and plugin.settings and plugin.showFeaturePanel then
        page.gear_rows = function(close)
            return { { {
                text = _("X-Ray Settings…"),
                callback = function()
                    close()
                    plugin:showFeaturePanel("xray_settings_menu", {
                        file = opts.file, on_close = opts.after_settings,
                    })
                end,
            } } }
        end
    end
    local function open(state)
        local buttons = opts.buttons
        if type(buttons) == "function" then buttons = buttons() end
        local viewer = ChatGPTViewer:new{
            title = opts.title,
            text = text,
            simple_view = true,
            full_page = page,
            buttons_table = buttons,
            describe_window = opts.describe,
            close_callback = opts.close_callback,
            configuration = opts.configuration,
            _plugin = plugin,
            _ui = opts.ui,
            _artifact_file = opts.file,
            _artifact_book_title = opts.book_title,
            -- (the screen turned: the same page, where the reader was in it)
            _recreate_func = open,
            _initial_place = state and state.place,
            render_markdown_override = state and state.render_markdown,
        }
        if opts.on_open then opts.on_open(viewer) end
        UIManager:show(viewer)
        return viewer
    end
    return open({ place = opts.place })
end

return XrayPage
