--[[
An X-Ray's pages in the chat windows' drawing (B718): an entry, where things
stand, one step of an entry's history, a name carried from an earlier book.

A page is a list of blocks: the pieces of an entry (XrayParser.itemDetail)
and what the browser puts around them. XrayPage.text writes it as text, for
the Plain Text view and for a chat about words selected in it; XrayPage.html
writes it for the Markdown view, on the chat window's stylesheet and the few
rules of XrayPage.CSS. An entry's words are data: shown as written, never
read as Markdown. In the Markdown view a page can show names in its running
text as links (`names`; name_links.lua): a tap on one is its caller's.

What a block is says how it is drawn:
  title      the page's own heading (how far into the book, in a history)
  name       an entry's name, `note` (its role, an event's chapter) quiet
             under it; smaller where the page has a title of its own, and
             where the name is a sentence (an event's)
  quiet      a small grey line about the entry; with `of_above` it belongs to
             the block before it (what an event means) and follows it closely,
             in text too
  text       running text, a paragraph for each of its lines
  labelled   running text after a bold label
  heading    a heading over the blocks after it
  list       a heading and its lines as a list
  book       what another book says: its title, then its text
]]

local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template
local NameLinks = require("koassistant.xray.name_links")

local XrayPage = {}

-- What a page adds to the chat window's own stylesheet. The blocks are plain
-- tags: the direction pass (koassistant/ui/bidi.lua) gives a block its
-- direction only where it carries no attribute, so h6 is the quiet line and
-- h4 another book's title.
XrayPage.CSS = [[

h1 { margin: 0 0 0.1em 0; }
h3 { margin: 1.2em 0 0.3em 0; }
h4 { font-size: 1em; margin: 0.5em 0 0 0; }
h6 { font-size: 0.85em; font-weight: normal; color: #555555; margin: 0.2em 0 0 0; }
h1 + p, h3 + p, h6 + p { margin-top: 0.75em; }
h4 + p { margin: 0.1em 0 0 0; }
p + h6, ul + h6 { margin-top: 0.9em; }
]]

-- A page of events (XrayPage.show's `css`), each a paragraph and under it, as
-- the quiet line, what it means: that line close to its event, the next event
-- after a gap.
XrayPage.EVENTS_CSS = [[

p + h6 { margin-top: 0.15em; }
h6 + p { margin-top: 0.95em; }
h3 + p { margin-top: 0.3em; }
]]

local escape = NameLinks.escape

-- A line of running text, the names in it that lead somewhere as links
local function lineHtml(line, links)
    return links and links:html(line) or escape(line)
end

--- Text as written, a paragraph for each of its lines (HTML reads a line
--- break as a space).
--- @param text string
--- @param before string|nil HTML that opens the first paragraph
--- @param links table|nil the text's links (NameLinks.new)
--- @return string
function XrayPage.paragraphs(text, before, links)
    local out = {}
    for line in (text .. "\n"):gmatch("(.-)\n") do
        if line:find("%S") then
            out[#out + 1] = "<p>" .. (#out == 0 and before or "") .. lineHtml(line, links) .. "</p>"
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
--- @param links table|nil the page's links (NameLinks.new): names in its
---   running text, asked for the page's lines from first to last (never for a
---   heading, the entry's own name, a label or a quiet line)
--- @return string HTML
function XrayPage.html(blocks, links)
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
            out[#out + 1] = XrayPage.paragraphs(b.text, nil, links)
        elseif b.kind == "labelled" then
            out[#out + 1] = XrayPage.paragraphs(b.text, "<b>" .. escape(b.label) .. "</b> ", links)
        elseif b.kind == "heading" then
            add("h3", asHeading(b.text))
        elseif b.kind == "list" then
            add("h3", asHeading(b.label))
            out[#out + 1] = "<ul>"
            for _idx2, line in ipairs(b.items) do
                out[#out + 1] = "<li>" .. lineHtml(line, links) .. "</li>"
            end
            out[#out + 1] = "</ul>"
        elseif b.kind == "book" then
            add("h4", b.title)
            if b.text ~= "" then out[#out + 1] = XrayPage.paragraphs(b.text, nil, links) end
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
            local close_up = b.of_above or CLOSE_UP[b.kind] and CLOSE_UP[b.kind][before]
            out[#out + 1] = close_up and "\n" or "\n\n"
        end
        out[#out + 1] = (text:gsub("%s+$", ""))
        before = b.kind
    end
    return table.concat(out)
end

--- The page's text for a request about words selected on it, with what other
--- books of the group gave to it (XrayParser.entryText's shape, for
--- Gates.sendable): the lines they handed this entry, and their own entries.
--- @param blocks table
--- @return table { text, books, without }
function XrayPage.made(blocks)
    local books = {}
    for _idx, b in ipairs(blocks) do
        if b.kind == "book" and type(b.file) == "string" then books[b.file] = b.kinds or true end
    end
    return {
        text = XrayPage.text(blocks), books = books,
        without = function(files, unnamed)
            local kept, heading = {}, nil
            for i, b in ipairs(blocks) do
                local after = blocks[i + 1]
                if b.kind == "heading" and after and after.kind == "book" then
                    heading = b -- (over the books: there only while one of them is)
                elseif b.kind ~= "book" then
                    kept[#kept + 1] = b
                elseif not (b.file and files[b.file]) then
                    if heading then kept[#kept + 1], heading = heading, nil end
                    kept[#kept + 1] = unnamed and { kind = "book", title = unnamed, text = b.text } or b
                end
            end
            return XrayPage.text(kept)
        end,
    }
end

--- What the group's other books say about an entry, apart from the entry
--- itself: one block for each book, under one heading. A book that handed
--- this entry a line says that line; the start of its own entry stands there
--- only where it handed none.
--- @param pieces table the entry's pieces (its "book" pieces are those lines)
--- @param also table|nil the group's books that have this entry: { { file,
---   title, label = the title as shown (default: title), text, kinds = what
---   that book's X-Ray was made from }, ... }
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
            books[#books + 1] = { kind = "book", title = b.label or b.title, text = b.text or "", file = b.file,
                kinds = b.kinds }
        end
    end
    if #books > 0 then table.insert(books, 1, { kind = "heading", text = heading }) end
    return own, books
end

--- The two buttons that go to a page's first and last screen, for a page
--- without arrows.
--- @param window function the page's window (it is built after its buttons)
--- @return table, table
function XrayPage.edgeButtons(window)
    return { text = "⇱", id = "top", callback = function() window():scrollToEdge(false) end },
        { text = "⇲", id = "bottom", callback = function() window():scrollToEdge(true) end }
end

--- Opens a page: the chat window over the whole screen, holding the page
--- (ChatGPTViewer's `full_page`). It follows the reader's view, text size and
--- alignment, its gear holds the settings, and on a turned screen it is built
--- again at the same place.
--- @param opts table {
---   blocks = the page, title = the title bar's words,
---   css = style rules of this page alone, after XrayPage.CSS, or nil,
---   buttons = its rows of buttons, or a function that builds them (asked
---     again for a turned screen),
---   file, book_title = the X-Ray's book, ui = the reader, when it shows that book,
---   plugin, configuration,
---   describe = function: what the page is, for a chat about words selected
---     in it (koassistant/ui/window_chat.lua),
---   after_settings = function: called when the X-Ray Settings panel, opened
---     from the page's gear, closes,
---   gear_rows = function(close): this page's own settings, rows of its gear's
---     menu under that one (`close` closes the menu), or nil,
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
    local links = opts.names and opts.on_name and NameLinks.followed()
        and NameLinks.new(opts.names(text)) or nil
    local page = {
        html = XrayPage.html(opts.blocks, links), css = XrayPage.CSS .. (opts.css or ""),
        prev = opts.prev, next = opts.next,
    }
    if links and links:any() then
        page.dress = function(box) links:dress(box, opts.on_name) end
    end
    if plugin and plugin.settings and plugin.showFeaturePanel then
        page.gear_rows = function(close)
            local rows = { { {
                text = _("X-Ray Settings…"),
                callback = function()
                    close()
                    plugin:showFeaturePanel("xray_settings_menu", {
                        file = opts.file, on_close = opts.after_settings,
                    })
                end,
            } } }
            for _idx, row in ipairs(opts.gear_rows and opts.gear_rows(close) or {}) do rows[#rows + 1] = row end
            return rows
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
