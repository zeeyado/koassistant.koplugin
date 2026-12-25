-- An API key from a text file (koassistant/ui/key_file.lua, B1103): which key
-- a file holds, whatever a computer saved it with; which files the picker
-- shows; and the way from the picker back to the box, with a key or without.
-- The button in the box: test_flow_setup_wizard. The whole way with a finger:
-- the real app.
--
-- Run: lua tests/unit/test_key_file.lua  (or lua tests/run_tests.lua --unit)

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua", tests_dir .. "/?.lua", tests_dir .. "/lib/?.lua", package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")
local TestRunner = require("test_runner"):new()
local Recorder = require("ui_recorder")
local KeyFile = require("koassistant.ui.key_file")

print("Running: test_key_file")
print("")

-- (made up, and shaped like no provider's)
local ONE, TWO = "not-a-real-key-0123456789", "other-made-up_key.987654321"

--- The keys of a text as one line: "[name] key || key", or "none"
local function found(text)
    local out = {}
    for _i, k in ipairs(KeyFile.keysIn(text)) do out[#out + 1] = (k.label and "[" .. k.label .. "] " or "") .. k.key end
    return #out > 0 and table.concat(out, " || ") or "none"
end

TestRunner:test("a file that holds the key alone, whatever program saved it", function()
    TestRunner:assertEqual(found(ONE), ONE)
    TestRunner:assertEqual(found("  \r\n  " .. ONE .. "  \r\n\r\n"), ONE, "spaces and Windows line ends")
    TestRunner:assertEqual(found("\239\187\191" .. ONE), ONE, "UTF-8 with its mark (Notepad)")
    TestRunner:assertEqual(found("\255\254" .. (ONE .. "\r\n"):gsub(".", "%0\0")), ONE, "Notepad's Unicode")
    TestRunner:assertEqual(found("\254\255" .. ONE:gsub(".", "\0%0")), ONE, "the other byte order")
    -- (alone in its file, a key may be short, or look like a word)
    TestRunner:assertEqual(found("lm-studio\n"), "lm-studio", "a local server's")
    TestRunner:assertEqual(found("abcdefghijklmnopqrstuvwxyz"), "abcdefghijklmnopqrstuvwxyz")
end)

TestRunner:test("a note with several keys: each once, with the name in front of it", function()
    local both = "[Anthropic] " .. ONE .. " || [OpenAI] " .. TWO
    TestRunner:assertEqual(found("Anthropic: " .. ONE .. "\nOpenAI: " .. TWO .. "\n"), both)
    TestRunner:assertEqual(found("Anthropic " .. ONE .. " / OpenAI " .. TWO), both, "on one line")
    TestRunner:assertEqual(found("- **Anthropic**: `" .. ONE .. "`\n- **OpenAI**: `" .. TWO .. "`"), both, "Markdown")
    TestRunner:assertEqual(found('{"Anthropic":"' .. ONE .. '","OpenAI":"' .. TWO .. '"}'), both, "JSON on one line")
    TestRunner:assertEqual(found("Anthropic=" .. ONE .. "\nOpenAI=\"" .. TWO .. "\"\n"), both, "NAME=key")
    TestRunner:assertEqual(found("Anthropic:" .. ONE .. "\nAnthropic again: " .. ONE), "[Anthropic] " .. ONE, "the same key twice")
    TestRunner:assertEqual(found("My key is " .. ONE .. "."), "[My key is] " .. ONE, "in a sentence, its full stop left out")
    TestRunner:assertEqual(found("This is the key I made for the reader in the living room: " .. ONE), ONE,
        "a long text in front of it is no name")
    TestRunner:assertEqual(found("Schlüssel: " .. ONE), "[Schlüssel] " .. ONE)
    TestRunner:assertEqual(found("Schl\252ssel: " .. ONE), ONE, "nor is one whose letters are an old Windows encoding's")
end)

TestRunner:test("the signs keys are made of stay whole", function()
    local base64 = "MADEUPkeyBase64+abc/def0123456789=="
    TestRunner:assertEqual(found("bedrock=" .. base64), "[bedrock] " .. base64)
    TestRunner:assertEqual(found("Z.AI 0123456789abcdef.MadeUpSecret1"), "[Z.AI] 0123456789abcdef.MadeUpSecret1")
    TestRunner:assertEqual(found("Mistral: madeUpKeyWithoutAnyDigitInIt"), "[Mistral] madeUpKeyWithoutAnyDigitInIt", "no digit in it")
end)

TestRunner:test("rich text, as TextEdit on a Mac and Word save it", function()
    local mac = "{\\rtf1\\ansi\\ansicpg1252\\cocoartf2908\n\\cocoatextscaling0\\cocoaplatform0{\\fonttbl\\f0\\fswiss\\fcharset0 HelveticaNeue-BoldItalic;}\n"
        .. "{\\colortbl;\\red255\\green255\\blue255;}\n{\\*\\expandedcolortbl;;}\n\\pard\\tx560\\tx1120\\pardirnatural\\partightenfactor0\n\n\\f0\\fs24 \\cf0 "
    TestRunner:assertEqual(found(mac .. ONE .. "\\\n}"), ONE, "the font's long name is no key")
    TestRunner:assertEqual(found(mac .. "Anthropic: " .. ONE .. "\\\nOpenAI: " .. TWO .. "\\\n\\\nThe end.\\\n}"),
        "[Anthropic] " .. ONE .. " || [OpenAI] " .. TWO)
    local word = "{\\rtf1\\ansi{\\fonttbl{\\f0\\froman\\fcharset0{\\*\\panose 02020603050405020304}Times New Roman;}}"
        .. "{\\*\\themedata 504b030414000600080000002100e9de0fbfff0000001c0200}{\\stylesheet{\\ql \\snext0 ALongStyleName2026;}}"
        .. "{\\info{\\author SomebodysName2026abc}}\\pard\\plain {\\rtlch\\fcs1 \\af0 \\insrsid123456 Anthropic: " .. ONE .. "}{\\rtlch \\par }}"
    TestRunner:assertEqual(found(word), "[Anthropic] " .. ONE)
end)

TestRunner:test("what is no key: an address, the sample file's own words, a sentence, nothing at all", function()
    TestRunner:assertEqual(found("https://console.example.com/settings/keys/2026\n" .. ONE), ONE)
    TestRunner:assertEqual(found("https://console.example.com/settings/keys/2026\n"), "none")
    TestRunner:assertEqual(found('return {\n    a2agent = "YOUR_A2AGENT_API_KEY",\n    anthropic = "' .. ONE .. '",  -- mine\n}\n'), "[anthropic] " .. ONE)
    TestRunner:assertEqual(found("YOUR_GEMINI_API_KEY\n"), "none")
    TestRunner:assertEqual(found("Internationalization is a long word.\nTwelve apples, bought on 2026-12-26."), "none")
    TestRunner:assertEqual(found(""), "none")
    TestRunner:assertEqual(found(nil), "none")
    TestRunner:assertEqual(found("\137PNG\r\n\26\n\0\0\0\rIHDR\0\0\4\0"), "none")
    -- every key of the plugin's own sample file is a placeholder: none is one
    local sample = assert(io.open((debug.getinfo(1, "S").source:match("@?(.*)/tests/unit/") or ".") .. "/apikeys.lua.sample", "r"))
    local text = sample:read("*a")
    sample:close()
    TestRunner:assertEqual(found(text), "none", "apikeys.lua.sample")
end)

TestRunner:test("the picker shows text files, and those with no ending", function()
    for _i, name in ipairs({ "key.txt", "KEY.TXT", "keys", ".env", "a.rtf", "note.md", "apikeys.lua" }) do
        TestRunner:assertTrue(KeyFile.shows(name), name)
    end
    for _i, name in ipairs({ "book.epub", "photo.jpg", "scan.pdf", "note.docx" }) do
        TestRunner:assertFalse(KeyFile.shows(name), name)
    end
end)

-- ── from the picker back to the box ─────────────────────────────────────────

--- KeyFile.pick over a file that holds `text` (nil = one that is not there):
--- fn(ui, picker, path, told), told = what came back
local function picking(text, fn)
    local ui = Recorder.install()
    local UIManager = require("ui/uimanager")
    local chooser_before, tick_before, settings_before = package.loaded["ui/widget/pathchooser"], UIManager.nextTick, G_reader_settings
    package.loaded["ui/widget/pathchooser"] = { new = function(_cls, o) return o end }
    UIManager.nextTick = function(_um, run) run() end
    G_reader_settings = { readSetting = function(_s, key) return key == "home_dir" and "/where/the/books/are" or nil end }  -- luacheck: ignore
    local path = os.tmpname()
    if text then
        local file = assert(io.open(path, "wb"))
        file:write(text)
        file:close()
    else
        os.remove(path)
    end
    local told = {}
    KeyFile.pick{
        mask = function(key) return key:sub(1, 3) .. "..." .. key:sub(-4) end,
        on_key = function(key) told[#told + 1] = key end,
        on_cancel = function() told[#told + 1] = "back to the box" end,
    }
    local ok, err = pcall(fn, ui, ui:top(), path, told)
    os.remove(path)
    package.loaded["ui/widget/pathchooser"], UIManager.nextTick, G_reader_settings = chooser_before, tick_before, settings_before  -- luacheck: ignore
    ui:restore()
    if not ok then error(err, 0) end
end

TestRunner:test("a file with one key: it goes back at once", function()
    picking(ONE .. "\n", function(ui, picker, path, told)
        TestRunner:assertEqual(picker.title, "Long-press the text file with your key")
        TestRunner:assertEqual(picker.path, "/where/the/books/are")
        TestRunner:assertTrue(picker.select_file and not picker.select_directory and picker.file_filter == KeyFile.shows, "files alone, text files alone")
        picker.onConfirm(path)
        ui.UIManager:close(picker)  -- (KOReader's picker closes itself after onConfirm)
        TestRunner:assertEqual(table.concat(told, " | "), ONE)
        TestRunner:assertEqual(ui:top(), nil, "no window in between")
    end)
end)

TestRunner:test("a file with several: which one, by the names, the keys masked", function()
    local text = "Anthropic: " .. ONE .. "\nOpenAI: " .. TWO .. "\n"
    picking(text, function(ui, picker, path, told)
        picker.onConfirm(path)
        TestRunner:assertEqual(ui:top().title, "Which key?")
        TestRunner:assertEqual(table.concat(ui:texts(), " | "), "Anthropic  not...6789 | OpenAI  oth...4321 | Cancel")
        ui:tap("OpenAI  oth...4321")
        TestRunner:assertEqual(table.concat(told, " | "), TWO)
        TestRunner:assertTrue(ui:top() == picker, "the question is gone")
    end)
    for _i, way in ipairs({ "Cancel", "outside" }) do
        picking(text, function(ui, picker, path, told)
            picker.onConfirm(path)
            if way == "Cancel" then ui:tap("Cancel") else ui:tapOutside() end
            TestRunner:assertEqual(table.concat(told, " | "), "back to the box", way)
        end)
    end
end)

TestRunner:test("no key in it, or no such file: it says so, and the box comes back", function()
    for _i, text in ipairs({ "Bread, milk and a new lamp.", false }) do
        picking(text or nil, function(ui, picker, path, told)
            picker.onConfirm(path)
            TestRunner:assertTrue(ui:top().text:find("No key found in ", 1, true) == 1, tostring(ui:top().text))
            TestRunner:assertEqual(#told, 0, "while it stands")
            ui:top().dismiss_callback()
            TestRunner:assertEqual(table.concat(told, " | "), "back to the box")
        end)
    end
end)

TestRunner:test("the picker closed without a pick: the box comes back, and only then", function()
    picking(ONE, function(_ui, picker, _path, told)
        picker.close_callback()
        TestRunner:assertEqual(table.concat(told, " | "), "back to the box")
    end)
    picking(ONE, function(_ui, picker, path, told)
        picker.onConfirm(path)
        picker.close_callback()
        TestRunner:assertEqual(table.concat(told, " | "), ONE, "a pick is no cancel, whatever the picker calls at its close")
    end)
end)

return TestRunner:summary()
