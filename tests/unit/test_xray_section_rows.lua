-- B1048: what the X-Ray popup had and the X-Ray browser's ☰ menu had not is
-- built once, in koassistant/xray/xray_rows.lua, and placed by both: a tap on
-- X-Ray can open the X-Ray itself, and then the menu is the only one of the
-- two a reader meets.
--   * sectionRows: the Section X-Rays group (the sections the reader is in,
--     the list, the two ways to build one, the AI merge where no other group
--     has it). The popup spelled it twice.
--   * versionRows' `earlier`: the version at the reader's place, for an X-Ray
--     that reaches past it
--   * stateLines: where the reader is and what comes next (a checkpoint built,
--     one being built: B362), and the last background update that failed
-- B987: one version, one row; and what the question before a delete counts.
--
-- Run: lua tests/unit/test_xray_section_rows.lua  (or lua tests/run_tests.lua --unit)

local plugin_dir
local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()

-- (what this file loads first goes again at its end: it was loaded beside the
-- stand-ins below)
local loaded_before = {}
for name in pairs(package.loaded) do loaded_before[name] = true end
if not package.loaded["docsettings"] then
    package.loaded["docsettings"] = {
        getSidecarDir = function() return "/tmp" end,
        isHashLocationEnabled = function() return false end,
    }
end
local ActionCache = require("koassistant.artifacts.action_cache")
local XrayAuto = require("koassistant.xray.xray_auto")
local XrayRows = require("koassistant.xray.xray_rows")

-- What the builders read of the book's results, put back at the end
local FILE, OTHER = "/b/orchard.epub", "/b/harbour.epub"
local store
local patched = {}
local function patch(name, fn)
    patched[name] = ActionCache[name]
    ActionCache[name] = fn
end
patch("getXrayLadder", function(file) return file == FILE and store.ladder or {} end)
patch("getXrayCheckpoints", function(file) return file == FILE and store.ring or {} end)
patch("getXrayLadderCount", function(file) return file == FILE and #store.ladder or 0 end)
patch("getXrayCheckpointCount", function(file) return file == FILE and #store.ring or 0 end)
patch("getSectionXrayCount", function(file) return file == FILE and store.sections or 0 end)
patch("findMatchingSections", function(file, doc)
    TestRunner:assertTrue(doc ~= nil, "asked for the open book alone")
    return file == FILE and store.here or {}
end)
patch("reconvertPageSummary", function(data) return data.pages end)
patch("getXrayCache", function(file) return file == FILE and store.live or nil end)

-- The plugin as the builders see it
local function plugin(o)
    o = o or {}
    local log = {}
    local p = { log = log, settings = { readSetting = function() return {} end },
        action_service = { getAction = function() return { id = "xray" } end } }
    if not o.closed then
        p.ui = { document = { file = o.open or FILE, info = { has_pages = true, number_of_pages = o.pages or 90 },
                getPageCount = function() return o.pages or 90 end },
            toc = { toc = o.no_toc and {} or { { title = "One", page = 1 }, { title = "Two", page = 40 } } } }
    end
    function p:_xrayPosture() return o.posture or "track" end
    function p:showCacheViewer(info)
        log[#log + 1] = "opens " .. info.name .. (info.checkpoint and " (a version)" or "")
        self.shown = info
    end
    function p:_showSectionXrayList(opts) log[#log + 1] = "list"; self.list_opts = opts end
    function p:_showSectionPicker(action, opts)
        log[#log + 1] = "picker for " .. action.id
        self.picker = opts
    end
    function p:_showSectionRangePicker(action, run_variant, back, from_window)
        log[#log + 1] = "range for " .. action.id
        self.range = { run_variant = run_variant, on_cancel = back, from_window = from_window }
    end
    function p:_startSectionXrayMergeFlow(file, opts) log[#log + 1] = "merge " .. file; self.merge_opts = opts end
    function p:_xrayStopReasonLabel(kind) return kind == "network" and "connection problem" or nil end
    return p
end
local function sections(p, extra)
    local ctx = { plugin = p, file = FILE,
        pre = function() p.log[#p.log + 1] = "pre" end,
        retire = function() p.log[#p.log + 1] = "retire" end,
        back = function() p.log[#p.log + 1] = "back" end }
    for k, v in pairs(extra or {}) do ctx[k] = v end
    return XrayRows.sectionRows(ctx)
end
local function texts(rows)
    local out = {}
    for _idx, row in ipairs(rows) do out[#out + 1] = row[1].text end
    return table.concat(out, " | ")
end
local function tap(rows, text)
    for _idx, row in ipairs(rows) do
        if row[1].text == text then return row[1].callback() end
    end
    error("no row " .. text .. " in: " .. texts(rows), 2)
end
local function said(p)
    local out = table.concat(p.log, ", ")
    for i = #p.log, 1, -1 do p.log[i] = nil end
    return out
end
local function case(name, fn)
    TestRunner:test(name, function()
        store = { ladder = {}, ring = {}, sections = 0, here = {} }
        local ok, err = pcall(fn)
        XrayAuto.endLadderBuild()
        XrayAuto.clearFailure()
        if not ok then error(err, 0) end
    end)
end

print("")
print("  [Section X-Rays, one group for the popup and the browser's menu]")

case("a book with none yet: the two ways to build one, and a label with no number", function()
    local p = plugin()
    local rows, label, title = sections(p)
    TestRunner:assertEqual(texts(rows), "Build Section X-Ray… | Build for several sections…")
    TestRunner:assertEqual(label, "Section X-Rays…")
    TestRunner:assertEqual(title, "Section X-Rays")
    tap(rows, "Build Section X-Ray…")
    TestRunner:assertEqual(said(p), "pre, retire, picker for xray",
        "the menu closes, the X-Ray it was opened from goes, then the picker")
    p.picker.on_cancel()
    TestRunner:assertEqual(said(p), "back", "the picker's Cancel leads back")
    tap(rows, "Build for several sections…")
    TestRunner:assertEqual(said(p), "pre, retire, range for xray")
    p.range.on_cancel()
    TestRunner:assertEqual(said(p), "back")
end)

case("sections there are: the ones the reader is in first, then the list, then new ones", function()
    store.sections = 3
    store.here = { { label = "Part Two", key = "section_xray:2", data = { pages = "pp 40–80" } } }
    local p = plugin()
    local book = { file = FILE, book_title = "The Orchard", book_author = "A. Mock", run_variant = { quick = true },
        from_window = { state = {} } }
    local rows, label = sections(p, { opts = book, align = "left" })
    TestRunner:assertEqual(texts(rows),
        "View \"Part Two\" (pp 40–80) | View Section X-Rays (3) | Build Section X-Ray… | Build for several sections…")
    TestRunner:assertEqual(label, "Section X-Rays (3)…")
    TestRunner:assertEqual(rows[1][1].align, "left")
    tap(rows, "View \"Part Two\" (pp 40–80)")
    TestRunner:assertEqual(said(p), "pre, retire, opens Section X-Ray: Part Two",
        "one X-Ray takes the other's place on screen")
    TestRunner:assertEqual(p.shown.key, "section_xray:2")
    TestRunner:assertEqual(p.shown.file, FILE)
    TestRunner:assertEqual(p.shown.book_title, "The Orchard")
    -- the list leaves the view it was opened from until a section is picked
    tap(rows, "View Section X-Rays (3)")
    TestRunner:assertEqual(said(p), "pre, list")
    TestRunner:assertEqual(p.list_opts, book)
    local own = { file = FILE, close_browser = function() end }
    tap(sections(p, { opts = book, list_opts = own }), "View Section X-Rays (3)")
    TestRunner:assertEqual(p.list_opts, own, "a surface with a list of its own opts")
    -- what the popup was opened with goes along to a build it starts
    said(p)
    tap(rows, "Build Section X-Ray…")
    TestRunner:assertEqual(p.picker.run_variant, book.run_variant)
    TestRunner:assertEqual(p.picker.from_window, book.from_window)
    tap(rows, "Build for several sections…")
    TestRunner:assertEqual(p.range.run_variant, book.run_variant)
    TestRunner:assertEqual(p.range.from_window, book.from_window)
end)

case("the AI merge of sections stands here only where no other group has it, from two sections on", function()
    store.sections = 2
    local p = plugin()
    local rows = sections(p, { merge = true })
    TestRunner:assertEqual(texts(rows):match("[^|]+$"), " AI merge section X-Rays (2)…")
    tap(rows, "AI merge section X-Rays (2)…")
    TestRunner:assertEqual(said(p), "pre, merge " .. FILE)
    TestRunner:assertTrue(texts(sections(p)):find("AI merge", 1, true) == nil)
    store.sections = 1
    TestRunner:assertTrue(texts(sections(p, { merge = true })):find("AI merge", 1, true) == nil)
end)

case("a book that is not open, one with no table of contents, and no book at all", function()
    store.sections = 2
    store.here = { { label = "Part Two", key = "k", data = {} } }
    TestRunner:assertEqual(texts(sections(plugin({ closed = true }))), "View Section X-Rays (2)", "the list needs no open book")
    TestRunner:assertEqual(texts(sections(plugin({ open = OTHER }))), "View Section X-Rays (2)", "nor does another open one count")
    TestRunner:assertEqual(texts(sections(plugin({ no_toc = true }))),
        "View \"Part Two\" | View Section X-Rays (2) | Build Section X-Ray…",
        "with no contents a new one is picked by its pages, which are a range already (B956)")
    TestRunner:assertEqual(texts(sections(plugin({ no_toc = true, pages = 1 }))), "View \"Part Two\" | View Section X-Rays (2)",
        "one page has no parts")
    local rows, label = XrayRows.sectionRows({ plugin = plugin() })
    TestRunner:assertEqual(#rows, 0)
    TestRunner:assertEqual(label, "Section X-Rays…")
end)

print("")
print("  [the version at the reader's place]")

local function at(decimal)
    return { decimal = decimal, formatted = math.floor(decimal * 100 + 0.5) .. "%" }
end
local function versions(p, entry, place, extra)
    local ctx = { plugin = p, file = FILE, entry = entry, current_progress = place and at(place) or nil,
        pre = function() p.log[#p.log + 1] = "pre" end,
        list_opts = { file = FILE, book_title = "The Orchard" } }
    for k, v in pairs(extra or {}) do ctx[k] = v end
    return XrayRows.versionRows(ctx)
end

case("an X-Ray that reaches past the reader offers the nearest version behind them", function()
    store.ladder = { { progress_decimal = 0, intro = true }, { progress_decimal = 0.2 }, { progress_decimal = 0.4 } }
    store.ring = { { progress_decimal = 0.3 }, { progress_decimal = 0.6 } }
    local p = plugin()
    local out = versions(p, { progress_decimal = 0.6 }, 0.35)
    TestRunner:assertEqual(out.earlier[1].text, "View earlier version (30%)", "an archived one counts as a checkpoint does")
    out.earlier[1].callback()
    TestRunner:assertEqual(said(p), "pre, opens X-Ray Version (a version)", "to look at: nothing is installed")
    TestRunner:assertEqual(p.shown.data, store.ring[1])
    TestRunner:assertEqual(p.shown.book_title, "The Orchard")
    -- from a view of its own that view goes first
    versions(p, { progress_decimal = 0.6 }, 0.35,
        { retire = function() p.log[#p.log + 1] = "retire" end }).earlier[1].callback()
    TestRunner:assertEqual(said(p), "pre, retire, opens X-Ray Version (a version)")
    -- a whole-book X-Ray reaches past everybody
    TestRunner:assertEqual(versions(p, { full_document = true }, 0.35).earlier[1].text, "View earlier version (30%)")
    -- before the first of them only the introduction is behind the reader
    TestRunner:assertEqual(versions(p, { progress_decimal = 0.6 }, 0.1).earlier[1].text,
        "View earlier version (Introduction)")
end)

case("no such row beside an X-Ray at the reader's place, for a closed book, or with no version behind them", function()
    store.ladder = { { progress_decimal = 0.4 } }
    local p = plugin()
    TestRunner:assertEqual(versions(p, { progress_decimal = 0.4 }, 0.5).earlier, nil, "the X-Ray is behind them")
    TestRunner:assertEqual(versions(p, { progress_decimal = 0.505 }, 0.5).earlier, nil, "one percent is no difference")
    TestRunner:assertEqual(versions(p, { progress_decimal = 0.6 }, 0.2).earlier, nil, "every version is ahead too")
    TestRunner:assertEqual(versions(plugin({ open = OTHER }), { progress_decimal = 0.6 }, 0.5).earlier, nil,
        "another book's place says nothing about this one")
end)

print("")
print("  [where the reader is and what comes next]")

local function lines(p, entry, place)
    local rows = versions(p, entry, place)
    return table.concat(XrayRows.stateLines({ plugin = p, file = FILE, entry = entry,
        current_progress = place and at(place) or nil, rows = rows }), " | ")
end

case("a checkpoint ready, one built ahead, and none", function()
    local p = plugin()
    TestRunner:assertEqual(lines(p, { progress_decimal = 0.2 }, 0.35), "You're at 35%.")
    store.ladder = { { progress_decimal = 0.2 }, { progress_decimal = 0.3 }, { progress_decimal = 0.4 } }
    TestRunner:assertEqual(lines(p, { progress_decimal = 0.2 }, 0.35),
        "You're at 35%. The checkpoint at 30% is built: you can switch to it now, free.")
    TestRunner:assertEqual(lines(p, { progress_decimal = 0.3 }, 0.35),
        "You're at 35%. The next checkpoint (40%) is built. The X-Ray switches to it when you reach it.")
    -- protection off: it is on its way, and never waits for the reader
    TestRunner:assertEqual(lines(plugin({ posture = "full" }), { progress_decimal = 0.4 }, 0.35), "You're at 35%.")
    store.ladder[4] = { progress_decimal = 0.5 }
    TestRunner:assertEqual(XrayRows.stateLines({ plugin = p, file = FILE, entry = { progress_decimal = 0.4 },
        current_progress = at(0.35), rows = { next_ahead = 0.5, follows = false } })[1],
        "You're at 35%. The next checkpoint (50%) is built. The X-Ray switches to it on the next page turn.")
    -- nothing protected, and it waits all the same: the line says why (B1078)
    for _idx, held in ipairs({ "position", "installed" }) do
        TestRunner:assertEqual(XrayRows.stateLines({ plugin = p, file = FILE, entry = { progress_decimal = 0.4 },
            current_progress = at(0.35), rows = { next_ahead = 0.5, follows = true, held = held } })[1],
            "You're at 35%. The next checkpoint (50%) is built. The X-Ray switches to it when you reach it, because it follows your position.")
    end
end)

case("a checkpoint still being built, and what is left out of that (B362)", function()
    local p = plugin()
    XrayAuto.beginLadderBuild(FILE, { 0.4, 0.5 })
    TestRunner:assertEqual(lines(p, { progress_decimal = 0.3 }, 0.35),
        "You're at 35%. The next checkpoint (40%) is being built. The X-Ray switches to it when you reach it.")
    TestRunner:assertEqual(lines(p, { progress_decimal = 0.3 }, 0.45), "You're at 45%.",
        "one behind the reader installs at once: not named")
    TestRunner:assertEqual(lines(plugin({ posture = "full" }), { progress_decimal = 0.3 }, 0.35), "You're at 35%.",
        "protection off: it installs when it is built")
    -- an older version installed by hand: what the reader builds shows at once, what builds itself waits
    local function building(held, silent)
        XrayAuto.beginLadderBuild(FILE, { 0.4, 0.5 }, nil, { silent = silent })
        return XrayRows.stateLines({ plugin = p, file = FILE, entry = { progress_decimal = 0.3 },
            current_progress = at(0.35), rows = { follows = true, held = held } })[1]
    end
    local waits = "You're at 35%. The next checkpoint (40%) is being built. The X-Ray switches to it when you reach it."
    TestRunner:assertEqual(building("installed"), "You're at 35%.")
    TestRunner:assertEqual(building("installed", true), waits)
    TestRunner:assertEqual(building("position"), waits, "their own pick holds a build of theirs too")
    XrayAuto.beginLadderBuild(FILE, { 0.4, 0.5 })
    XrayAuto.setAwaitingNetwork(true)
    TestRunner:assertEqual(lines(p, { progress_decimal = 0.3 }, 0.35), "You're at 35%.", "a build that waits builds nothing")
    XrayAuto.endLadderBuild()
    XrayAuto.beginLadderBuild(FILE, { 0.4 }, nil, { one_shot = true })
    TestRunner:assertEqual(lines(p, { progress_decimal = 0.3 }, 0.35), "You're at 35%.",
        "a one-request build installs when it is done")
end)

case("an X-Ray that covers the book, and a book that is not open, have no place line", function()
    TestRunner:assertEqual(lines(plugin(), { progress_decimal = 1.0, full_document = true }, 0.35), "")
    TestRunner:assertEqual(lines(plugin(), { progress_decimal = 0.997 }, 0.35), "")
    TestRunner:assertEqual(lines(plugin({ closed = true }), { progress_decimal = 0.3 }, nil), "")
    TestRunner:assertEqual(lines(plugin({ open = OTHER }), { progress_decimal = 0.3 }, 0.35), "")
end)

case("the last background update that failed is said once, with its reason where there is one", function()
    local p = plugin()
    XrayAuto.recordFailure(FILE, "Cannot connect: host or service not provided")
    local out = lines(p, { progress_decimal = 1.0, full_document = true }, 0.35)
    TestRunner:assertTrue(out:find("^The last automatic update failed") ~= nil, out)
    p._xrayStopReasonLabel = function() return nil end
    TestRunner:assertEqual(lines(p, { progress_decimal = 1.0, full_document = true }, 0.35), "The last automatic update failed")
end)

print("")
print("  [one builder, every place]")

print("")
print("  [one version, one row; what a delete takes (B987)]")

case("the finished whole-book version has one row, and a checkpoint before it has its own", function()
    local p = plugin()
    function p:_installAheadXrayRung() self.log[#self.log + 1] = "installs the next one" end
    local function ahead(...)
        store.ladder = {}
        for i, at in ipairs({ ... }) do store.ladder[i] = { progress_decimal = at, timestamp = i, result = "{}" } end
        local rows = XrayRows.versionRows({ plugin = p, file = FILE, entry = { progress_decimal = 0.3, result = "{}" },
            current_progress = { decimal = 0.3, formatted = "30%" } })
        local out = {}
        for _idx, name in ipairs({ "switch_complete", "install_ahead" }) do
            if rows[name] then out[#out + 1] = rows[name][1].text end
        end
        TestRunner:assertEqual(rows.next_ahead, ({ ... })[2], "what waits is said as before")
        return table.concat(out, " | ")
    end
    TestRunner:assertEqual(ahead(0.3, 1), "Switch to complete version (100%), instant")
    TestRunner:assertEqual(ahead(0.3, 0.6, 1),
        "Switch to complete version (100%), instant | Switch to version at 60% (ahead), instant")
    TestRunner:assertEqual(ahead(0.3, 0.6), "Switch to version at 60% (ahead), instant")
end)

case("the question before a delete: one reads as one, and the installed version is no checkpoint of its own", function()
    local function kept(n) store.ring = {} for i = 1, n do store.ring[i] = { timestamp = 100 + i } end end
    local function prepared(n)
        store.ladder = {}
        for i = 1, n do store.ladder[i] = { progress_decimal = i / 10, timestamp = i } end
    end
    local function said_of(what) return (what.title:gsub("%s+", " ")) end
    store.live = { progress_decimal = 0.1, timestamp = 1, result = "{}" }
    -- built in one request: the one version kept for a build that goes on is it
    prepared(1)
    TestRunner:assertTrue(XrayRows.deleteChoice(FILE) == nil, "nothing else goes with it: the plain question")
    prepared(2)
    TestRunner:assertEqual(said_of(XrayRows.deleteChoice(FILE)),
        "Delete this X-Ray? Its checkpoint is deleted with it. This cannot be undone.")
    prepared(4)
    TestRunner:assertEqual(said_of(XrayRows.deleteChoice(FILE)),
        "Delete this X-Ray? Its 3 checkpoints are deleted with it. This cannot be undone.")
    -- an X-Ray that is none of them (a story guide, an older one put back)
    store.live = { progress_decimal = 0.1, timestamp = 77, result = "{}" }
    TestRunner:assertEqual(XrayRows.deleteChoice(FILE).n_prep, 4)
    store.live = { progress_decimal = 0.1, timestamp = 1, result = "{}" }
    kept(1) prepared(1)
    local choice = XrayRows.deleteChoice(FILE)
    TestRunner:assertEqual(said_of(choice), "Archive or delete this X-Ray? Archiving removes the live X-Ray but keeps its "
        .. "earlier version reachable under \"Archived X-Ray Versions\" in View Artifacts.")
    TestRunner:assertEqual(choice.keep_text .. " | " .. choice.drop_text,
        "Archive X-Ray (keep 1 version) | Delete X-Ray and 1 version")
    kept(2) prepared(2)
    choice = XrayRows.deleteChoice(FILE)
    TestRunner:assertTrue(choice.title:find("keeps its 2 earlier versions reachable", 1, true) ~= nil
        and choice.title:find("\nIts checkpoint is deleted either way.", 1, true) ~= nil, choice.title)
    TestRunner:assertEqual(choice.keep_text .. " | " .. choice.drop_text,
        "Archive X-Ray (keep 2 versions) | Delete X-Ray and 2 versions")
    prepared(4)
    TestRunner:assertTrue(XrayRows.deleteChoice(FILE).title:find("\nIts 3 checkpoints are deleted either way.", 1, true) ~= nil)
end)

local function source(name)
    local f = assert(io.open(plugin_dir .. "/" .. name, "r"))
    local s = f:read("*a")
    f:close()
    return s
end
local function count(hay, needle)
    local n, pos = 0, 1
    while true do
        local _s, e = hay:find(needle, pos, true)
        if not e then return n end
        n, pos = n + 1, e + 1
    end
end

TestRunner:test("the popup and the browser's menu place these rows and spell none of them", function()
    local calls = {
        ["main.lua"] = { ["sectionRows({"] = 2, ["stateLines({"] = 1, ["versionRows({"] = 1, ["vr.earlier"] = 2 },
        ["koassistant/xray/xray_browser.lua"] = { ["sectionRows({"] = 1, ["stateLines({"] = 1, ["versionRows({"] = 1,
            ["vr.earlier"] = 2 },
    }
    for name, wanted in pairs(calls) do
        local src = source(name)
        for call, n in pairs(wanted) do
            TestRunner:assertEqual(count(src, call), n, name .. ": " .. call)
        end
        for _idx, label in ipairs({ "Build Section X-Ray…", "Build for several sections…",
            "View earlier version", "You're at %1", "AI merge section X-Rays (%1)…" }) do
            TestRunner:assertEqual(count(src, "_(\"" .. label), 0, name .. " spells " .. label)
        end
    end
end)

-- ------------------------------------------------------------------ cleanup
for name, fn in pairs(patched) do ActionCache[name] = fn end
for name in pairs(package.loaded) do
    if not loaded_before[name] and (name:find("^koassistant%.") or name == "docsettings") then package.loaded[name] = nil end
end

return TestRunner:summary()
