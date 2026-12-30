--[[
The fonts of the chat window (script_fonts.lua), as KOReader's page engine loads them
(B1196): the emojis' file out of the plugin's own folder, KOReader's Arabic, Hebrew and
Devanagari files out of KOReader's, each read where it lies and none copied. The unit
tests hold how the rules name a file; this holds that MuPDF finds it by that name:
  * each script looks as with the file named the plainest way there is, by its bare name
    in the folder it lies in, and not as without a font;
  * a folder with spaces, brackets, a quote and letters beyond ASCII in its name;
  * a picture that an answer names shows as "[image]" and its file is not opened, while a
    dictionary's entry keeps the pictures of its own folder;
  * the copies older versions made are gone, with their folder; a reader's own file in it stays;
  * on a device that lets no app list its top folder, as Android, each font is drawn from a
    copy, and no page is handed that folder: KOReader ended there at once (v0.27.0).
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local Mupdf = require("ffi/mupdf")
local DrawContext = require("ffi/drawcontext")
local ScriptFonts = require("koassistant.ui.script_fonts")
local Viewer = require("koassistant.ui.chatgptviewer")

-- A page as KOReader's HTML widget makes it, drawn: its pixels
local function drawn(html, css, folder, name)
    local doc = Mupdf.openDocumentFromText("<html><head><style>@page { margin: 0; } body { margin: 0; font-family: 'Noto Sans'; }\n"
        .. css .. "</style></head><body>" .. html .. "</body></html>", "html", folder)
    doc:layoutDocument(560, 200, 30)
    local page = doc:openPage(1)
    local bb = page:draw_new(DrawContext.new(), 560, 200, 0, 0)
    if name then bb:writePNG(S.RUN .. "/shots/" .. S.NAME .. "_" .. name .. ".png") end
    local pixels = ffi.string(ffi.cast("const char*", bb.data), bb.stride * bb.h)
    page:close()
    doc:close()
    bb:free()
    return pixels
end

local function write(path, bytes)
    local f = assert(io.open(path, "wb"))
    f:write(bytes)
    f:close()
end
local function read(path)
    local f = assert(io.open(path, "rb"), path)
    local bytes = f:read("*a")
    f:close()
    return bytes
end

lfs.mkdir(S.RUN .. "/shots")

-- ── Each file where it lies ─────────────────────────────────────────────────

local KOREADERS = ScriptFonts._fontsDir()
local TEXTS = {
    { "the emojis", "\u{1F4DA} \u{1F916} \u{1F9E0}", ScriptFonts.EMOJI_CLASS, "KOA Emoji", S.PLUGIN .. "/fonts", "NotoEmoji-Regular.ttf" },
    { "Arabic", "\u{0627}\u{0644}\u{0633}\u{0644}\u{0627}\u{0645}", ScriptFonts.CLASS, ScriptFonts.FAMILY, KOREADERS .. "/noto", "NotoNaskhArabic-Regular.ttf" },
    { "Hebrew", "\u{05E9}\u{05DC}\u{05D5}\u{05DD}", "koa-hebr", "KOA Hebrew", KOREADERS .. "/freefont", "FreeSans.ttf" },
    { "Devanagari", "\u{0928}\u{092E}\u{0938}\u{094D}\u{0924}\u{0947}", "koa-deva", "KOA Devanagari", KOREADERS .. "/noto", "NotoSansDevanagariUI-Regular.ttf" },
}
for _idx, t in ipairs(TEXTS) do
    local what, text, class, family, folder, file = t[1], t[2], t[3], t[4], t[5], t[6]
    local html = Viewer.markdownHtml(text, { features = {} })
    S.check(html:find('class="' .. class .. '"', 1, true) ~= nil, what .. ": in a span of its own")
    local css, dir = ScriptFonts.css({}, html)
    local plain = ("@font-face { font-family: '%s'; src: url('%s'); } .%s { font-family: '%s', 'Noto Sans'; }"):format(family, file, class, family)
    local ours = drawn(html, css, dir, class)
    S.check(ours == drawn(html, plain, folder), what .. ": drawn with " .. file .. ", read where it lies")
    S.check(ours ~= drawn(html, "", nil), "and not as without it")
end
S.check(lfs.attributes(require("datastorage"):getDataDir() .. "/koassistant_fonts", "mode") == nil, "no font was copied")

-- ── A folder with an odd name ───────────────────────────────────────────────

do
    local odd = S.RUN .. "/a folder (odd), n\u{E4}me & 'more' #1 100%"
    lfs.mkdir(odd)
    write(odd .. "/emoji.ttf", read(S.PLUGIN .. "/fonts/NotoEmoji-Regular.ttf"))
    local html = Viewer.markdownHtml("\u{1F4DA}", { features = {} })
    local rule = "@font-face { font-family: 'KOA Emoji'; src: url('%s'); } .koa-emoji { font-family: 'KOA Emoji'; }"
    S.check(drawn(html, rule:format(ScriptFonts.address(odd .. "/emoji.ttf")), "/") == drawn(html, rule:format("emoji.ttf"), odd),
        "a file in a folder with an odd name is found")
end

-- ── A picture that a text names ─────────────────────────────────────────────

do
    local BB = require("ffi/blitbuffer")
    local pic = BB.new(120, 60)
    pic:fill(BB.COLOR_BLACK)
    pic:writePNG(S.RUN .. "/picture.png")
    pic:free()
    local file = S.RUN .. "/picture.png"
    local function page(src, own_pictures)
        local html = ScriptFonts.markRuns("<p>\u{1F4DA} before <img src=\"" .. src .. "\" alt=\"A cat\"/> after</p>", own_pictures)
        local css, dir = ScriptFonts.css({}, html)
        return drawn(html, css, dir)
    end
    S.check(page(file) == page("not-there.png"), "a picture on the device that an answer names: as one that is not there")
    S.check(page(file) ~= page(file, true), "(with its tag left in the page it would be shown)")
    -- (one written as Markdown is a link in our windows)
    local html = Viewer.markdownHtml("\u{1F4DA} ![A cat](" .. file .. ") <IMG alt='>' src=" .. file .. ">", { features = {} })
    S.check(html:lower():find("<img", 1, true) == nil and select(2, html:gsub("%[image%]", "")) == 1, "however its tag is written")
    -- a dictionary's entry, whose pictures lie in the dictionary's own folder
    local entry = ScriptFonts.markRuns('<p>\u{0633} <img src="picture.png"/></p>', true)
    S.check(drawn(entry, "", S.RUN) ~= drawn(entry, "", S.RUN .. "/shots"), "a dictionary's entry keeps the pictures of its own folder")
end

-- ── The chat window itself ──────────────────────────────────────────────────

do
    S.open("Mock Series 3")
    local viewer = Viewer:new{ title = "Chat", render_markdown = true, configuration = { features = {} },
        text = "## \u{1F4DA} Books\n\nThe word \u{0627}\u{0644}\u{0633}\u{0644}\u{0627}\u{0645} and \u{05E9}\u{05DC}\u{05D5}\u{05DD}, \u{2705} done." }
    require("ui/uimanager"):show(viewer)
    S.settle()
    local page = viewer.scroll_text_w
    S.check(type(page) == "table" and page.html_resource_directory == "/", "the window hands its page the way to the fonts")
    S.shot("chat")
    S.closeAll()
end

-- ── The copies of older versions ────────────────────────────────────────────

do
    local old = require("datastorage"):getDataDir() .. "/koassistant_fonts"
    local function copies()
        lfs.mkdir(old)
        write(old .. "/NotoNaskhArabic-Regular-6.ttf", "sixsix")
        write(old .. "/NotoEmoji-Regular-4.ttf.part", "cut")
    end
    copies()
    ScriptFonts.removeCopies()
    S.check(lfs.attributes(old, "mode") == nil, "they are gone, and their folder")
    copies()
    write(old .. "/My Font.ttf", "a reader's own")
    write(old .. "/Other-99.ttf", "not ninety-nine bytes")
    ScriptFonts.removeCopies()
    local left = {}
    for name in lfs.dir(old) do if name ~= "." and name ~= ".." then left[#left + 1] = name end end
    table.sort(left)
    S.check(table.concat(left, ", ") == "My Font.ttf, Other-99.ttf", "a file that is not a copy of ours stays: " .. table.concat(left, ", "))
end

-- ── A device that lets no app list its top folder (Android) ─────────────────

do
    -- What Android does, with MuPDF's own code: the top folder is there and cannot be
    -- listed. A page handed it gets such a folder here, and KOReader ends as it did there
    local closed = S.RUN .. "/closed"
    lfs.mkdir(closed)
    assert(os.execute("chmod 111 '" .. closed .. "'") == 0)
    S.check(not pcall(lfs.dir, closed) and lfs.attributes(closed, "mode") == "directory", "(a folder that is there and cannot be listed)")
    local list, open_text = lfs.dir, Mupdf.openDocumentFromText
    local handed = 0
    lfs.dir = function(path) return list(path == "/" and closed or path) end
    Mupdf.openDocumentFromText = function(text, magic, folder)
        if folder == "/" then handed, folder = handed + 1, closed end
        return open_text(text, magic, folder)
    end
    ScriptFonts.reset()
    for _idx, t in ipairs(TEXTS) do
        local what, text, class, family, folder, file = t[1], t[2], t[3], t[4], t[5], t[6]
        local html = Viewer.markdownHtml(text, { features = {} })
        local css, dir = ScriptFonts.css({}, html)
        local plain = ("@font-face { font-family: '%s'; src: url('%s'); } .%s { font-family: '%s', 'Noto Sans'; }"):format(family, file, class, family)
        S.check(drawn(html, css, dir) == drawn(html, plain, folder), what .. ": drawn, on a device that lets no app list its top folder")
    end
    S.open("Mock Series 3")
    require("ui/uimanager"):show(Viewer:new{ title = "Chat", render_markdown = true, configuration = { features = {} },
        text = "\u{1F50D} Searching: \u{0627}\u{0644}\u{0633}\u{0644}\u{0627}\u{0645} and \u{05E9}\u{05DC}\u{05D5}\u{05DD}, \u{2705} done." })
    S.settle()
    S.shot("chat_android")
    S.closeAll()
    S.check(handed == 0, "no page was handed that folder")
    ScriptFonts.removeCopies()
    S.check(lfs.attributes(ScriptFonts._copiesFolder(), "mode") == "directory", "the copies stay where the fonts are read from them")
    lfs.dir, Mupdf.openDocumentFromText = list, open_text
    os.execute("chmod 755 '" .. closed .. "'")
    ScriptFonts.reset()
end

S.finish()
