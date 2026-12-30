-- Unit tests for koassistant/ui/mark_font.lua: the two fonts lent to KOReader
-- while it runs. The crossed-out marks' small one (B920): how it joins KOReader's
-- fallback fonts, and the three places that must name the same marks
-- (ActionService.MARKS, MarkFont.CROSSED and scripts/build_marks_font.py), read
-- against the font file itself. The emojis' (B1196): where it stands, and that
-- whatever was drawn before it came keeps its fonts.
--
-- What KOReader itself does with them (the drawing, texts already on the screen,
-- the engine's limit) is the headless scenarios': tests/scenarios/
-- s30_crossed_marks.lua and s98_emojis_lent.lua.
--
-- Run: lua tests/unit/test_mark_font.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
    return plugin_dir
end
local plugin_dir = setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

local MarkFont = require("koassistant.ui.mark_font")
local ActionService = require("koassistant.prompts.action_service")
local kept_font, kept_path = MarkFont._fontModule, MarkFont._path

local PATH = "/plugin/fonts/KOAssistantMarks-Regular.ttf"

-- KOReader's font module as far as the marks' font meets it
local function koreader(fallbacks, opts)
    opts = opts or {}
    local opened = {}
    local Font = { fallbacks = fallbacks, faces = opts.faces or {}, opened = opened,
        hasBoldVariant = function(_self, name) return (opts.bold or {})[name] ~= nil end,
        getFace = function(_self, name, size)
            opened[#opened + 1] = { name = name, size = size }
            if opts.raises then error("a font that cannot be read") end
            if opts.unreadable then return nil end
            return { orig_font = name }
        end }
    MarkFont.reset()
    MarkFont._fontModule = function() return Font end
    MarkFont._path = function() return PATH end
    return Font
end

print("Running: test_mark_font")
print("")

TestRunner:test("the font joins at the END of the fallbacks, once", function()
    local list = { "NotoSansCJKsc-Regular.otf", "NotoNaskhArabic-Regular.ttf", "/fonts/NotoEmoji-Regular.ttf" }
    local Font = koreader(list)
    TestRunner:assertEqual(MarkFont.crossed("web"), MarkFont.CROSSED.web)
    TestRunner:assertEqual(#Font.fallbacks, 4)
    TestRunner:assertEqual(Font.fallbacks[4], PATH, "after every font that is there: a widget on the screen reads by number")
    TestRunner:assertEqual(Font.fallbacks, list, "KOReader's own list, which its text widgets hold")
    TestRunner:assertEqual(Font.fallbacks[1], "NotoSansCJKsc-Regular.otf")
    MarkFont.crossed("quick")
    MarkFont.ensure()
    TestRunner:assertEqual(#Font.fallbacks, 4, "once in a run")
    TestRunner:assertEqual(#Font.opened, 1, "and opened once, to see that KOReader can")
    -- a second instance of the module in the same run (KOReader reloads a plugin's files
    -- between the file browser and a book) finds it there and adds nothing
    MarkFont.reset()
    TestRunner:assertEqual(MarkFont.ensure(), true)
    TestRunner:assertEqual(#Font.fallbacks, 4, "not twice")
end)

TestRunner:test("a face that has seen the list's end is told that more follows", function()
    local ended = { fallbacks = { {}, {}, false } }
    local never_looked = { fallbacks = { {} } }
    local none_yet = {}
    koreader({ "a.ttf", "b.ttf" }, { faces = { h1 = ended, h2 = never_looked, h3 = none_yet } })
    TestRunner:assertEqual(MarkFont.ensure(), true)
    TestRunner:assertEqual(#ended.fallbacks, 2, "the remembered end is taken back")
    TestRunner:assertEqual(ended.fallbacks[3], nil)
    TestRunner:assertEqual(#never_looked.fallbacks, 1, "one still inside the list is left alone")
    TestRunner:assertEqual(none_yet.fallbacks, nil)
end)

TestRunner:test("where the font cannot serve, nothing is changed and there is no mark", function()
    local function untouched(Font, n, why)
        TestRunner:assertEqual(MarkFont.crossed("web"), nil, why)
        TestRunner:assertEqual(#Font.fallbacks, n, why .. ": the list as it was")
    end
    local Font = koreader({ "a.ttf" })
    MarkFont._path = function() return nil end
    untouched(Font, 1, "the file is not there")
    Font = koreader({ "a.ttf" }, { unreadable = true })
    untouched(Font, 1, "KOReader cannot open it")
    Font = koreader({ "a.ttf" }, { raises = true })
    untouched(Font, 1, "opening it raises")
    MarkFont.reset()
    MarkFont._fontModule = function() return nil end
    TestRunner:assertEqual(MarkFont.crossed("web"), nil, "no font module")
    MarkFont.reset()
    MarkFont._fontModule = function() return {} end
    TestRunner:assertEqual(MarkFont.crossed("web"), nil, "a KOReader without the list")
end)

TestRunner:test("KOReader's text engine takes 15 fonts after the text's own: no room, no mark", function()
    TestRunner:assertEqual(MarkFont.MAX_FALLBACKS, 15)
    local function list(n)
        local t = {}
        for i = 1, n do t[i] = "f" .. i .. ".ttf" end
        return t
    end
    local Font = koreader(list(14))
    TestRunner:assertEqual(MarkFont.ensure(), true, "14 before it: the fifteenth")
    TestRunner:assertEqual(#Font.fallbacks, 15)
    Font = koreader(list(15))
    TestRunner:assertEqual(MarkFont.ensure(), false, "15 before it")
    TestRunner:assertEqual(#Font.fallbacks, 15)
    -- a bold text goes through a fallback's bold file first: each counts
    Font = koreader(list(13), { bold = { ["f1.ttf"] = true, ["f2.ttf"] = true } })
    TestRunner:assertEqual(MarkFont.fontsBefore(Font), 15)
    TestRunner:assertEqual(MarkFont.ensure(), false, "13 fallbacks, two of them with a bold file")
end)

-- ── The emojis ─────────────────────────────────────────────────────────────

local EMOJI = "/plugin/fonts/NotoEmoji-Regular.ttf"

-- KOReader's font module in small: a face, and how it goes through the list by number,
-- keeping what it has met (ui/font.lua, _getFallbackFont). gone = names it cannot open
local function numbered(list, gone)
    local Font = { fallbacks = list, faces = {}, additional_fallback_insert_indice = 3 }
    function Font:hasBoldVariant() return false end
    function Font:getRegularVariantName(name) return name end
    function Font:getFace(name, size)
        if gone and gone[name] then return nil end
        local hash = name .. size
        if self.faces[hash] then return self.faces[hash] end
        local face = { realname = name, orig_size = size }
        face.getFallbackFont = function(num)
            if num == 0 then
                face.for_bold = true
                return face
            end
            face.fallbacks = face.fallbacks or {}
            if face.fallbacks[num] ~= nil then return face.fallbacks[num] end
            local next_num, n = #face.fallbacks + 1, 0
            for _idx, listed in ipairs(self.fallbacks) do
                local follows = listed ~= name and self:getFace(listed, size)
                if follows then n = n + 1 end
                if follows and n == next_num then
                    face.fallbacks[n] = follows
                    return follows
                end
            end
            face.fallbacks[next_num] = false
            return false
        end
        self.faces[hash] = face
        return face
    end
    MarkFont.reset()
    MarkFont._fontModule = function() return Font end
    MarkFont._path = function(file) return file == MarkFont.EMOJI and EMOJI or PATH end
    return Font
end

-- the fonts a face goes through, in its own numbers, `upto` of them or to the end
local function goesThrough(face, upto)
    local out, n = {}, 1
    while n <= (upto or 20) do
        local follows = face.getFallbackFont(n)
        if not follows then break end
        out[n] = follows.realname:match("[^/]+$")
        n = n + 1
    end
    return table.concat(out, " ")
end

TestRunner:test("the emojis' font: with our icons on where KOReader puts a reader's own fonts, else at the end", function()
    local Font = numbered({ "sans", "cjk", "arabic", "symbols" })
    MarkFont.lendEmoji(true)
    TestRunner:assertEqual(table.concat(Font.fallbacks, " "), "sans cjk " .. EMOJI .. " arabic symbols")
    MarkFont.lendEmoji(true)
    MarkFont.lendEmoji(false)
    TestRunner:assertEqual(#Font.fallbacks, 5, "once in a run")
    MarkFont.reset()
    MarkFont.lendEmoji(true)
    TestRunner:assertEqual(#Font.fallbacks, 5, "by a second instance of the module too")
    TestRunner:assertEqual(MarkFont.ensure(), true)
    TestRunner:assertEqual(Font.fallbacks[6], PATH, "the marks' font still comes last")

    Font = numbered({ "sans", "cjk", "arabic", "symbols" })
    MarkFont.lendEmoji(false)
    TestRunner:assertEqual(table.concat(Font.fallbacks, " "), "sans cjk arabic symbols " .. EMOJI, "no icons: KOReader's own symbols come first")
    MarkFont.lendEmoji(nil)
    MarkFont.reset()
    MarkFont.lendEmoji(false)
    TestRunner:assertEqual(#Font.fallbacks, 5)
    MarkFont.lendEmoji(true)
    TestRunner:assertEqual(Font.fallbacks[3], EMOJI, "turned on later in the same run")
end)

TestRunner:test("an emoji font of the reader's own goes first and ours right behind it; one that was deleted counts for none", function()
    for _idx, name in ipairs({ "/fonts/NotoEmoji-Regular.ttf", "/fonts/NotoEmoji-VariableFont_wght.ttf" }) do
        for _j, icons in ipairs({ true, false }) do
            local Font = numbered({ "sans", "cjk", "greek", name, "symbols" })
            MarkFont.lendEmoji(icons)
            MarkFont.reset()
            MarkFont.lendEmoji(true)
            TestRunner:assertEqual(table.concat(Font.fallbacks, " "), "sans cjk greek " .. name .. " " .. EMOJI .. " symbols", name)
        end
        local Font = numbered({ "sans", "cjk", name, "symbols" }, { [name] = true })
        MarkFont.lendEmoji(true)
        TestRunner:assertEqual(table.concat(Font.fallbacks, " "), "sans cjk " .. EMOJI .. " " .. name .. " symbols", name)
    end
end)

TestRunner:test("whatever was drawn before the emojis came keeps its fonts by number, and finds ours next", function()
    local Font = numbered({ "sans", "cjk", "arabic", "symbols" })
    local whole, part, none = Font:getFace("sans", 1), Font:getFace("sans", 2), Font:getFace("sans", 3)
    TestRunner:assertEqual(goesThrough(whole), "cjk arabic symbols")
    TestRunner:assertEqual(goesThrough(part, 2), "cjk arabic")
    TestRunner:assertEqual(goesThrough(none, 1), "cjk")
    MarkFont.lendEmoji(true)
    TestRunner:assertEqual(goesThrough(whole), "cjk arabic symbols NotoEmoji-Regular.ttf")
    TestRunner:assertEqual(goesThrough(part), "cjk arabic NotoEmoji-Regular.ttf symbols", "none is left out, none comes twice")
    TestRunner:assertEqual(goesThrough(none), "cjk NotoEmoji-Regular.ttf arabic symbols")
    TestRunner:assertTrue(whole.getFallbackFont(4).for_bold, "it can be drawn bold")
    -- what is drawn from now on gets a face of the new order; one that had not come so far is kept
    for _idx, size in ipairs({ 1, 2 }) do
        TestRunner:assertEqual(goesThrough(Font:getFace("sans", size)), "cjk NotoEmoji-Regular.ttf arabic symbols")
    end
    TestRunner:assertTrue(Font:getFace("sans", 3) == none)
end)

TestRunner:test("no emojis where the file is not there or KOReader cannot open it: its list is as it was", function()
    local Font = numbered({ "sans", "cjk", "symbols" }, { [EMOJI] = true })
    MarkFont.lendEmoji(true)
    MarkFont.lendEmoji(false)
    TestRunner:assertEqual(#Font.fallbacks, 3)
    MarkFont._path = function() return nil end
    MarkFont.lendEmoji(true)
    TestRunner:assertEqual(#Font.fallbacks, 3)
    MarkFont._fontModule = function() return {} end
    MarkFont.lendEmoji(true)
end)

TestRunner:test("a reader whose emojis cannot be drawn is told why, once while they are on", function()
    numbered({ "sans", "cjk", "symbols" })
    TestRunner:assertEqual(MarkFont.emojiProblem(), nil, "nothing has been tried yet")
    MarkFont.lendEmoji(true)
    TestRunner:assertEqual(MarkFont.emojiProblem(), nil, "the font is there")

    local Font = numbered({ "sans", "cjk", "symbols" })
    MarkFont._path = function() return nil end
    MarkFont.lendEmoji(true)
    local words = MarkFont.emojiProblem(true)
    TestRunner:assertTrue(words:find("fonts/NotoEmoji-Regular.ttf", 1, true) ~= nil
        and words:find("Settings → Menus & Buttons → Emoji & Icons", 1, true) ~= nil, words)
    MarkFont.lendEmoji(true)
    TestRunner:assertEqual(MarkFont.emojiProblem(true), nil, "by itself once")
    for _idx = 1, 2 do
        local asked = MarkFont.emojiProblem()
        TestRunner:assertTrue(words:sub(1, #asked) == asked and asked:find("again brings it back.", 1, true) ~= nil,
            "where it is asked for, each time, and without the way to the switch: " .. tostring(asked))
    end
    MarkFont.lendEmoji(false)
    MarkFont.lendEmoji(true)
    TestRunner:assertEqual(MarkFont.emojiProblem(true), words, "and when they are turned on again")
    -- the file is back while KOReader runs: the next look finds it
    MarkFont._path = function() return EMOJI end
    MarkFont.lendEmoji(true)
    TestRunner:assertEqual(MarkFont.emojiProblem(), nil)
    TestRunner:assertEqual(Font.fallbacks[3], EMOJI)

    -- a font of the reader's own draws them: nothing is wrong
    numbered({ "sans", "cjk", "/fonts/NotoEmoji-Regular.ttf", "symbols" })
    MarkFont._path = function() return nil end
    MarkFont.lendEmoji(true)
    TestRunner:assertEqual(MarkFont.emojiProblem(), nil)
end)

TestRunner:test("a name KOReader has no crossed copy for gives none", function()
    koreader({ "a.ttf" })
    TestRunner:assertEqual(MarkFont.crossed("nothing_of_ours"), nil)
    TestRunner:assertEqual(MarkFont.crossed(nil), nil)
end)

MarkFont._fontModule, MarkFont._path = kept_font, kept_path
MarkFont.reset()

-- KOReader puts its own fonts folder before a name it is given, before a full
-- path too in every release up to 2026.07 (the nightly the headless scenarios run
-- on takes a path as it is, so they cannot show this): the name handed over must
-- open the file whatever folder comes before it.
TestRunner:test("the name handed to KOReader opens the font from inside KOReader's own fonts folder", function()
    local Paths = require("koassistant.core.paths")
    local kept_root = Paths.ROOT
    local lfs = package.loaded["libs/libkoreader-lfs"]
    local pipe = assert(io.popen("pwd"))
    local here = pipe:read("*l")
    pipe:close()
    local asked, there = nil, "file"
    package.loaded["libs/libkoreader-lfs"] = {
        attributes = function(path, what)
            asked = { path = path, what = what }
            return there
        end,
        currentdir = function() return here end,
    }
    local function bytes(path)
        local f = io.open(path, "rb")
        if not f then return nil end
        local s = f:read("*a")
        f:close()
        return s
    end
    local ok, err = pcall(function()
        -- the root this run was started with (a relative one), and the same as a full path
        local full = plugin_dir:sub(1, 1) == "/" and plugin_dir or (here .. "/" .. plugin_dir)
        local font = assert(bytes(plugin_dir .. "/" .. MarkFont.FILE))
        for _idx, root in ipairs({ kept_root, full .. "/", plugin_dir .. "/" }) do
            Paths.ROOT = root
            local name = MarkFont._path()
            TestRunner:assertEqual(asked.path, root .. MarkFont.FILE, "the plugin's own file is looked for")
            TestRunner:assertEqual(asked.what, "mode")
            TestRunner:assertTrue(not name:match("^%.?/"), "a name every version puts its folder before: " .. name)
            for _i, folder in ipairs({ "/fonts/", "/tests/unit/", "/koassistant/ui/" }) do
                TestRunner:assertTrue(bytes(plugin_dir .. folder .. name) == font,
                    "from " .. folder .. " with the root " .. root)
            end
        end
        there = nil
        TestRunner:assertEqual(MarkFont._path(), nil, "a plugin folder without the file")
    end)
    Paths.ROOT = kept_root
    package.loaded["libs/libkoreader-lfs"] = lfs
    if not ok then error(err, 0) end
end)

-- ── The three tables and the file ──────────────────────────────────────────

local function read(rel, mode)
    local f = assert(io.open(plugin_dir .. "/" .. rel, mode or "r"))
    local s = f:read("*a")
    f:close()
    return s
end

-- the code point of a one-character string
local function codepoint(s)
    local b1, b2, b3, b4 = s:byte(1, 4)
    if b1 < 0x80 then return b1 end
    if b1 < 0xE0 then return (b1 - 0xC0) * 0x40 + (b2 - 0x80) end
    if b1 < 0xF0 then return ((b1 - 0xE0) * 0x40 + (b2 - 0x80)) * 0x40 + (b3 - 0x80) end
    return (((b1 - 0xF0) * 0x40 + (b2 - 0x80)) * 0x40 + (b3 - 0x80)) * 0x40 + (b4 - 0x80)
end

TestRunner:test("every mark has a crossed copy, and the script draws the same pairs", function()
    local n_marks, n_crossed, used = 0, 0, {}
    for name, glyph in pairs(ActionService.MARKS) do
        n_marks = n_marks + 1
        TestRunner:assertTrue(MarkFont.CROSSED[name] ~= nil, "a mark without a crossed copy: " .. name)
        TestRunner:assertTrue(MarkFont.CROSSED[name] ~= glyph, name)
    end
    for name, glyph in pairs(MarkFont.CROSSED) do
        n_crossed = n_crossed + 1
        TestRunner:assertTrue(ActionService.MARKS[name] ~= nil, "a crossed copy of no mark: " .. name)
        local cp = codepoint(glyph)
        TestRunner:assertTrue(cp >= 0x100000 and cp <= 0x10FFFD, name .. ": in plane 16, private to its end")
        TestRunner:assertEqual(used[cp], nil, name .. ": a code point of its own")
        used[cp] = name
    end
    TestRunner:assertEqual(n_crossed, n_marks)
    local in_script = 0
    for name, emoji, to in read("scripts/build_marks_font.py"):gmatch('%("([%w_]+)", (0x%x+), (0x%x+)%)') do
        in_script = in_script + 1
        TestRunner:assertEqual(codepoint(ActionService.MARKS[name]), tonumber(emoji), name .. ": the emoji it is drawn from")
        TestRunner:assertEqual(codepoint(MarkFont.CROSSED[name]), tonumber(to), name .. ": the crossed copy's code point")
    end
    TestRunner:assertEqual(in_script, n_marks, "the script's own table")
end)

TestRunner:test("the font file holds a drawn glyph for each crossed copy, under a name of its own", function()
    local font = read(MarkFont.FILE, "rb")
    local function u16(at) local a, b = font:byte(at + 1, at + 2) return a * 256 + b end
    local function u32(at) return u16(at) * 65536 + u16(at + 2) end
    local tables = {}
    for i = 0, u16(4) - 1 do
        local at = 12 + i * 16
        tables[font:sub(at + 1, at + 4)] = { at = u32(at + 8), size = u32(at + 12) }
    end
    -- cmap: the one subtable the script writes (format 12: groups of code points)
    local cmap = tables["cmap"].at
    TestRunner:assertEqual(u16(cmap + 2), 1, "one subtable")
    local sub = cmap + u32(cmap + 4 + 4)
    TestRunner:assertEqual(u16(sub), 12, "format 12")
    local glyph_of, mapped = {}, 0
    for g = 0, u32(sub + 12) - 1 do
        local at = sub + 16 + g * 12
        for cp = u32(at), u32(at + 4) do
            glyph_of[cp] = u32(at + 8) + cp - u32(at)
            mapped = mapped + 1
        end
    end
    -- loca: where each glyph's drawing starts and ends (an empty one starts where it ends)
    local long = u16(tables["head"].at + 50) == 1
    local function loca(i)
        if long then return u32(tables["loca"].at + i * 4) end
        return u16(tables["loca"].at + i * 2) * 2
    end
    local n = 0
    for name, glyph in pairs(MarkFont.CROSSED) do
        n = n + 1
        local id = glyph_of[codepoint(glyph)]
        TestRunner:assertTrue(id ~= nil and id > 0, name .. ": in the font")
        TestRunner:assertTrue(loca(id + 1) > loca(id), name .. ": drawn, not empty")
    end
    TestRunner:assertEqual(mapped, n, "and nothing else: the marks themselves stay the emoji font's")
    -- the emoji font reserves no name; ours goes by its own all the same (the OFL's way)
    TestRunner:assertTrue(font:find(("KOAssistant Marks"):gsub(".", "\0%0"), 1, true) ~= nil, "its own name")
    TestRunner:assertTrue(font:find(("SIL Open Font License"):gsub(".", "\0%0"), 1, true) ~= nil, "the licence it is under")
end)

return TestRunner:summary()
