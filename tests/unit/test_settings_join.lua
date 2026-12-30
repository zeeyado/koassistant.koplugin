--[[
Unit tests: koassistant/storage/settings_join.lua, how the settings a backup holds
become this device's, and what the registry says of a key (Registry.kindOf, JOIN).
Pure tables. (Files, archives, the undo: test_backup_roundtrip.lua. Two whole devices:
tests/scenarios/s76.)

Run: lua tests/run_tests.lua --unit
]]

do
    local script_path = debug.getinfo(1, "S").source:match("@?(.*)")
    local tests_dir = (script_path:match("(.+)/[^/]+$") or "."):match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({ plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua",
        package.path }, ";")
end
require("mock_koreader")

local Registry = require("koassistant.storage.storage_registry")
local SettingsJoin = require("koassistant.storage.settings_join")

local TestRunner = require("test_runner"):new()
local function eq(a, b, msg) TestRunner:assertEqual(a, b, msg) end

-- A table as one line, keys in order
local function line(v)
    if type(v) ~= "table" then return tostring(v) end
    local keys, out = {}, {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
        if type(a) ~= type(b) then return type(a) == "number" end
        return a < b
    end)
    for _idx, k in ipairs(keys) do out[#out + 1] = (type(k) == "number" and "" or k .. "=") .. line(v[k]) end
    return "{" .. table.concat(out, " ") .. "}"
end

-- What a restore says of this device, unless a test says otherwise
local function take(mine, theirs, opts)
    local all = { kinds = { settings = true, actions = true, content = true, api_keys = true }, merge = false,
        same_device = false, exists = function() return false end, has_notebooks = false, has_key = function() return false end }
    for k, v in pairs(opts or {}) do all[k] = v end
    return SettingsJoin.take(mine, theirs, all)
end

print("")
print("  [what is in a backup: the registry]")

TestRunner:test("everything that goes into a backup is of a kind a reader can pick", function()
    local known = {}
    for _idx, kind in ipairs(Registry.KINDS) do known[kind] = 0 end
    for _idx, entry in ipairs(Registry.entries) do
        TestRunner:assertTrue(type(entry.backup) == "boolean" or entry.backup == nil, entry.id .. ": true or false")
        if entry.backup then
            TestRunner:assertTrue(known[entry.kind], entry.id .. " is of no kind: " .. tostring(entry.kind))
            known[entry.kind] = known[entry.kind] + 1
        else
            eq(entry.kind, nil, entry.id .. " is in no backup")
        end
    end
    for kind, n in pairs(known) do TestRunner:assertTrue(n > 0, "nothing is of the kind " .. kind) end
end)

TestRunner:test("what a key is: one nobody named is a setting, a mark of the plugin's own stays", function()
    for key, kind in pairs({
        a_new_switch = "settings", translation_language = "settings", panels = "actions", custom_domains = "content",
        api_keys = "api_keys", openai_codex_oauth = "api_keys", kimi_region = "region",
        notebook_save_location = "device", markdown_font_size = "device", library_scan_folders = "device",
        _privacy_decided = "answer", _wizard_version = "answer", _panels_migrated = "stays",
        _some_mark_of_a_run = "stays", _dismissed_session_chips = "settings", cloud_sync_auto = "stays",
        backup_to_cloud = "stays", auto_backup = "settings",
        custom_domain_next_id = "stays",
    }) do
        eq(Registry.kindOf(key, false), kind, key)
    end
    for key, kind in pairs({ provider = "settings", model = "settings", custom_actions = "actions",
        builtin_action_overrides = "actions", highlight_menu_actions = "actions",
        _dismissed_highlight_menu_actions = "actions", setup_wizard_completed = "answer" }) do
        eq(Registry.kindOf(key, true), kind, key .. " beside features")
    end
end)

print("  [another device's ids]")

TestRunner:test("one number for two things: the backup's gets a new id; one thing under two numbers: the one it has here", function()
    local mine = { { id = "custom_1", name = "History", context = "a" }, { id = "custom_2", name = "Law", context = "b" },
        { id = "custom_3", name = "Sea", context = "c" } }
    local theirs = { { id = "custom_1", name = "History", context = "changed there" }, { id = "custom_2", name = "Botany", context = "d" },
        { id = "custom_3", name = "Law", context = "b" }, { id = "custom_9", name = "Maps", context = "e" },
        { id = "custom_1766400000_123456", name = "Sea", context = "other" } }
    local map = SettingsJoin.names("domains", mine, theirs)
    eq(map.custom_1, nil, "the same domain keeps its number")
    TestRunner:assertTrue(map.custom_2:match("^custom_%d+_%d+$"), "Botany is a domain of its own: " .. tostring(map.custom_2))
    eq(map.custom_3, "custom_2", "Law has another number here")
    eq(map.custom_9, nil, "a number nothing has here is free")
    eq(map.custom_1766400000_123456, nil, "an id of today's stands for one thing everywhere")
end)

TestRunner:test("the names of what a backup leaves out: no more than tells whose number it is", function()
    local settings = { custom_actions = { { id = "ui_1", text = "Weigh", prompt = "p", context = "highlight" } },
        features = { custom_domains = { { id = "custom_1", name = "History", context = "a" }, { id = "custom_1766400000_123456", name = "Sea" } },
            custom_behaviors = { { id = "custom_1", name = "Terse", text = "t" } } } }
    local groups = { { id = "g1", name = "Ferry", books = { "/a/1" }, settings = { x = 1 } } }
    eq(line(SettingsJoin.namesIn(settings, groups, { books = true })), "{actions={{context=highlight id=ui_1 text=Weigh}} "
        .. "behaviors={{id=custom_1 name=Terse}} domains={{id=custom_1 name=History}} groups={}}", "an id of today's needs no name")
    eq(line(SettingsJoin.namesIn(settings, nil, { content = true, actions = true })), "{actions={} behaviors={} domains={} groups={}}")
    local map = SettingsJoin.names("domains", { { id = "custom_1", name = "Law" }, { id = "custom_4", name = "History" } },
        SettingsJoin.namesIn(settings, groups, {}).domains)
    eq(map.custom_1, "custom_4")
end)

TestRunner:test("own actions by their name or their prompt, groups by their name or their books", function()
    local map = SettingsJoin.names("actions",
        { { id = "ui_1", text = "Weigh", prompt = "p", context = "highlight" }, { id = "ui_2", text = "Same name", prompt = "q", context = "book" } },
        { { id = "ui_2", text = "Weigh it", prompt = "p", context = "highlight" }, { id = "ui_1", text = "Same name", prompt = "x", context = "highlight" } })
    eq(map.ui_2, "ui_1", "renamed there")
    TestRunner:assertTrue(map.ui_1 and map.ui_1 ~= "ui_2", "of another place in the book, so another action: " .. tostring(map.ui_1))
    map = SettingsJoin.names("groups",
        { { id = "g1", name = "Ferry books", books = { "/a/1", "/a/2" } }, { id = "g2", name = "Loose", books = { "/a/9" } } },
        { { id = "g4", name = "The Ferry", books = { "/a/1", "/a/2", "/a/3" } }, { id = "g2", name = "Other", books = { "/a/9" } } })
    eq(map.g4, "g1", "it holds every book of the one here")
    TestRunner:assertTrue(map.g2 and map.g2 ~= "g1", "one shared book is no sameness")
end)

TestRunner:test("an id changes wherever it is named, and nowhere else", function()
    local maps = { domains = { custom_2 = "custom_7" }, behaviors = { custom_2 = "custom_8" }, actions = { ui_3 = "ui_5" },
        groups = { g2 = "g6" } }
    local got = SettingsJoin.rename({
        selected_domain = "custom_2", selected_behavior = "custom_2", other = "custom_2",
        custom_actions = { { id = "ui_3", domain = "custom_2", behavior_variant = "custom_2", prompt = "about ui_3 and custom_2" } },
        disabled_actions = { ["highlight:ui_3"] = true, ["highlight:ui_33"] = true },
        panels = { { id = "quick_actions", tiles = { "action:ui_3", "web_search" } } },
        koassistant_book_source_ui_3 = "none", koassistant_book_domain = { follow_group = "g2" },
        group_launch = { id = "g2", name = "Ferry" }, folder = "/books/ui_3", list = { "ui_3" },
    }, maps)
    eq(line(got), "{custom_actions={{behavior_variant=custom_8 domain=custom_7 id=ui_5 prompt=about ui_3 and custom_2}} "
        .. "disabled_actions={highlight:ui_33=true highlight:ui_5=true} folder=/books/ui_3 group_launch={id=g6 name=Ferry} "
        .. "koassistant_book_domain={follow_group=g6} koassistant_book_source_ui_5=none list={ui_5} other=custom_2 "
        .. "panels={{id=quick_actions tiles={action:ui_5 web_search}}} selected_behavior=custom_8 selected_domain=custom_7}")
    eq(line(SettingsJoin.renameList({ { id = "g2", name = "a" }, { id = "g3" } }, maps.groups)), "{{id=g6 name=a} {id=g3}}")
end)

print("  [the settings]")

TestRunner:test("Replace: what was picked is as the backup has it, what was not stays", function()
    local mine = { provider = "mine", custom_actions = { { id = "ui_1", text = "Mine" } },
        features = { a = 1, only_mine = 1, custom_domains = { { id = "custom_1" } }, panels = { "mine" }, api_keys = { groq = "g" } } }
    local theirs = { provider = "theirs", features = { a = 2, custom_domains = {}, panels = { "theirs" }, api_keys = { gemini = "k" } } }
    eq(line(take(mine, theirs)), "{features={a=2 api_keys={gemini=k} custom_domains={} panels={theirs}} provider=theirs}")
    eq(line(take(mine, theirs, { kinds = { actions = true } })),
        "{features={a=1 api_keys={groq=g} custom_domains={{id=custom_1}} only_mine=1 panels={theirs}} provider=mine}")
    eq(line(mine.features.api_keys) .. line(theirs.features.api_keys), "{groq=g}{gemini=k}", "what was given is as it was")
end)

TestRunner:test("Merge: both sides' things, the backup's version where both have one", function()
    local mine = { custom_actions = { { id = "ui_1", v = 1 }, { id = "ui_2", v = 1 } }, builtin_action_overrides = { ["book:recap"] = 1, ["book:x"] = 1 },
        highlight_menu_actions = { "a", "b", "c" }, _dismissed_highlight_menu_actions = { "d" },
        features = { a = 1, only_mine = 1, api_keys = { groq = "g", gemini = "old" }, favorite_models = { { provider = "p", model = "m" } },
            custom_models = { p = { "x" } } } }
    local theirs = { custom_actions = { { id = "ui_2", v = 2 }, { id = "ui_3", v = 2 } }, builtin_action_overrides = { ["book:recap"] = 2 },
        highlight_menu_actions = { "d", "a" }, _dismissed_highlight_menu_actions = { "b" },
        features = { a = 2, api_keys = { gemini = "new" }, favorite_models = { { provider = "p", model = "n" } },
            custom_models = { p = { "y" }, q = { "z" } } } }
    local got = take(mine, theirs, { merge = true })
    eq(line(got.custom_actions), "{{id=ui_1 v=1} {id=ui_2 v=2} {id=ui_3 v=2}}")
    eq(line(got.builtin_action_overrides), "{book:recap=2 book:x=1}")
    eq(line(got.highlight_menu_actions), "{d a c}", "the backup's order, then this device's; b was taken out there")
    eq(line(got._dismissed_highlight_menu_actions), "{b}", "and d stands in the menu again")
    eq(line(got.features), "{a=2 api_keys={gemini={new old} groq=g} custom_models={p={y x} q={z}} "
        .. "favorite_models={{model=n provider=p} {model=m provider=p}} only_mine=1}")
end)

TestRunner:test("Merge: a panel both have holds both sides' tiles, not one that was taken off there", function()
    local got = take({ features = { panels = { { id = "a", tiles = { "x", "y", "z" }, seen = { "x", "y" } }, { id = "own", tiles = { "q" } } } } },
        { features = { panels = { { id = "a", tiles = { "w", "x" }, seen = { "w", "x", "y" } }, { id = "b", tiles = { "v" } } } } }, { merge = true })
    eq(line(got.features.panels), "{{id=a seen={w x y} tiles={w x z}} {id=own tiles={q}} {id=b tiles={v}}}")
end)

TestRunner:test("one device's own: its folders and text sizes come only where there are none, and a folder only when it is here", function()
    local theirs = { features = { markdown_font_size = 30, export_save_directory = "custom", export_custom_path = "/cards",
        library_scan_folders = { "/books", "/gone" } } }
    local here = function(path) return path == "/books" or path == "/cards" end
    eq(line(take({ features = {} }, theirs, { exists = here }).features),
        "{export_custom_path=/cards export_save_directory=custom library_scan_folders={/books} markdown_font_size=30}")
    eq(line(take({ features = {} }, theirs).features), "{markdown_font_size=30}", "none of the folders is here")
    local mine = { features = { markdown_font_size = 22, export_save_directory = "exports_folder" } }
    eq(line(take(mine, theirs, { exists = here }).features),
        "{export_save_directory=exports_folder library_scan_folders={/books} markdown_font_size=22}", "this device's stay")
    eq(line(take(mine, theirs, { same_device = true }).features), line(theirs.features), "the device's own backup brings them back")
    eq(line(take({ features = { markdown_font_size = 22 } }, { features = {} }, { same_device = true }).features), "{}")
    eq(line(take({ features = { markdown_font_size = 22 } }, { features = {} }).features), "{markdown_font_size=22}")
end)

TestRunner:test("where notebooks are kept never changes under notebooks that are here", function()
    local theirs = { features = { notebook_save_location = "central" } }
    for _idx, same in ipairs({ true, false }) do
        eq(line(take({ features = {} }, theirs, { has_notebooks = true, same_device = same }).features), "{}")
        eq(line(take({ features = {} }, theirs, { same_device = same }).features), "{notebook_save_location=central}")
    end
end)

TestRunner:test("a key's region goes with the key, and without it only where there is no key it could spoil", function()
    local mine, theirs = { features = { api_keys = { kimi = "a" }, kimi_region = "china" } }, { features = { api_keys = { kimi = "b" }, kimi_region = "global" } }
    eq(take(mine, theirs, { merge = true }).features.kimi_region, "global", "with the key")
    local keyless = { kinds = { settings = true }, has_key = function() return true end }
    eq(take(mine, theirs, keyless).features.kimi_region, "china", "this device's key stays, so does its region")
    keyless.has_key = nil
    eq(take({ features = {} }, theirs, keyless).features.kimi_region, "global")
    eq(take(mine, { features = {} }, { merge = true }).features.kimi_region, "china", "the backup has no key and no region")
end)

TestRunner:test("asked once: an answer comes only where there is none; the plugin's own marks never", function()
    local got = take({ features = { _wizard_version = "0.27.0", _panels_migrated = true, cloud_sync_auto = true } },
        { features = { _wizard_version = "0.20.0", _privacy_decided = true, _qs_layout_v2 = true, cloud_sync_auto = false } })
    eq(line(got.features), "{_panels_migrated=true _privacy_decided=true _wizard_version=0.27.0 cloud_sync_auto=true}")
end)

TestRunner:test("what a backup of some kinds holds of the settings", function()
    local all = { provider = "p", custom_actions = {}, features = { a = 1, custom_domains = {}, api_keys = {}, kimi_region = "china",
        markdown_font_size = 20, _privacy_decided = true, _panels_migrated = true } }
    eq(line(SettingsJoin.pick(all, { api_keys = true })), "{features={_panels_migrated=true api_keys={} kimi_region=china}}")
    eq(line(SettingsJoin.pick(all, { settings = true })), "{features={_panels_migrated=true _privacy_decided=true a=1 kimi_region=china "
        .. "markdown_font_size=20} provider=p}")
    eq(line(SettingsJoin.pick(all, { actions = true, content = true })), "{custom_actions={} features={_panels_migrated=true custom_domains={}}}")
end)

print("  [books, folders, groups]")

TestRunner:test("a book's own settings: what they say of files beside the book stays that book's", function()
    local mine = { koassistant_book_domain = "a", koassistant_doi = "x", koassistant_notebook_ref = { filename = "Mine.md" } }
    local theirs = { koassistant_book_domain = "b", koassistant_notebook_ref = { filename = "Theirs.md" } }
    eq(line(SettingsJoin.book(mine, theirs, true)), "{koassistant_book_domain=b koassistant_doi=x koassistant_notebook_ref={filename=Mine.md}}")
    eq(line(SettingsJoin.book(mine, theirs, false)), "{koassistant_book_domain=b koassistant_notebook_ref={filename=Mine.md}}")
end)

TestRunner:test("folders: another device's count where they are here too; this device's own backup is its state", function()
    local mine = { folders = { ["/a"] = { v = 1 }, ["/b"] = { v = 1, own = 1 } }, asked = {} }
    local theirs = { folders = { ["/b"] = { v = 2 }, ["/c"] = { v = 2 }, ["/d"] = { v = 2 } }, asked = {} }
    local opts = { merge = false, same_device = false, exists = function(path) return path ~= "/d" end }
    local got, missing = SettingsJoin.folders(mine, theirs, opts)
    eq(line(got.folders) .. missing, "{/a={v=1} /b={v=2} /c={v=2}}1")
    opts.same_device = true
    got, missing = SettingsJoin.folders(mine, theirs, opts)
    eq(line(got.folders) .. missing, "{/b={v=2} /c={v=2} /d={v=2}}0")
    opts.merge = true
    eq(line((SettingsJoin.folders(mine, theirs, opts)).folders), "{/a={v=1} /b={own=1 v=2} /c={v=2} /d={v=2}}",
        "a folder that has settings on both sides keeps the ones only this device has")
end)

TestRunner:test("groups: books by where they are here, both sides' books in Merge, a followed folder only where it is", function()
    local mine = { { id = "g1", name = "Ferry", books = { "/here/1", "/here/2" }, settings = { a = 1, b = 1 }, kept = true } }
    local theirs = { { id = "g1", name = "The Ferry", books = { "/there/1", "/there/3", "/there/gone" }, settings = { a = 2 } },
        { id = "g2", name = "New", books = { "/there/gone" },
            follow = { sources = { { kind = "folder", path = "/there" } }, new = { ["/there/1"] = true } } } }
    local opts = { merge = true, same_device = false, holds = function() return false end,
        place = function(path)
            if path ~= "/there/gone" then return (path:gsub("/there/", "/here/")) end
        end }
    eq(line(SettingsJoin.groups(mine, theirs, opts)), "{{books={/here/1 /here/3 /here/2} id=g1 kept=true name=The Ferry settings={a=2 b=1}} "
        .. "{books={/there/gone} id=g2 name=New}}", "a book that is not here joins no group that is, and stays in a new one")
    opts.merge, opts.holds = false, function() return true end
    eq(line(SettingsJoin.groups(mine, theirs, opts)), "{{books={/here/1 /here/3 /there/gone} id=g1 name=The Ferry settings={a=2}} "
        .. "{books={/there/gone} follow={new={/here/1=true} sources={{kind=folder path=/there}}} id=g2 name=New}}")
end)

TestRunner:test("groups: in Merge one keeps in sync with what it did on either side, as far as that is here", function()
    local coll = { kind = "collection", name = "Next" }
    local mine = { { id = "g1", name = "Sea", books = { "/a/1", "/x/mine", "/a/3" }, follow = {
            sources = { { kind = "folder", path = "/a", subfolders = true } },
            own = { ["/x/mine"] = true }, out = { ["/a/2"] = true, ["/a/9"] = true } } },
        { id = "g2", name = "By hand", books = { "/x/2" } } }
    local theirs = { { id = "g1", name = "Sea", books = { "/a/1", "/a/2", "/c/1" }, follow = {
            sources = { coll, { kind = "folder", path = "/gone" }, { kind = "folder", path = "/a" } },
            own = { ["/a/1"] = true }, out = { ["/a/3"] = true, ["/c/9"] = true }, settings = false } },
        { id = "g2", name = "By hand", books = { "/c/1" }, follow = { sources = { coll } } } }
    local opts = { merge = true, same_device = false, place = function(path) return path end,
        holds = function(source) return source.path ~= "/gone" end }
    local got = SettingsJoin.groups(mine, theirs, opts)
    eq(line(got[1].follow), "{out={/a/9=true /c/9=true} own={/a/1=true /x/mine=true} settings=false "
        .. "sources={{kind=collection name=Next} {kind=folder path=/a}}}",
        "the same folder is one, as the backup has it; a book that is in the group on one side is in it")
    eq(line(got[2].follow), "{own={/x/2=true} sources={{kind=collection name=Next}}}", "what was there was put in by hand")
    -- the backup's groups follow nothing that is here: what this device follows stays
    opts.holds = function() return false end
    got = SettingsJoin.groups(mine, theirs, opts)
    eq(line(got[1].follow.sources), "{{kind=folder path=/a subfolders=true}}"); eq(got[2].follow, nil)
    opts.merge = false
    eq(SettingsJoin.groups(mine, theirs, opts)[1].follow, nil)
end)

TestRunner:summary()
return TestRunner.failed == 0
