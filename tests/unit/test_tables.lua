-- Tables in an answer (the viewer's table step, before the Markdown library):
-- an empty cell keeps its place. A comparison's first header cell is empty as
-- a rule ("| | One | Other |"), and with it left out the header stood one
-- column too far left; an empty cell of a row moved the rest of the row (B1187).
--
-- Run: lua tests/unit/test_tables.lua  (or lua tests/run_tests.lua --unit)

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
local tables = require("koassistant.ui.chatgptviewer")._tables

print("Running: test_tables")
print("")

-- The rows of a table's HTML as "a|b|c", the header's cells in brackets
local function rows(html)
    local out = {}
    for row in html:gmatch("<tr>(.-)</tr>") do
        local cells = {}
        for kind, cell in row:gmatch("<(t[hd])[^>]*>(.-)</t[hd]>") do
            cells[#cells + 1] = kind == "th" and "[" .. cell .. "]" or cell
        end
        out[#out + 1] = table.concat(cells, "|")
    end
    return table.concat(out, "\n")
end

TestRunner:test("a comparison: the header's empty first cell keeps the names over their columns", function()
    TestRunner:assertEqual(rows(tables("| | One | Other |\n|---|---|---|\n| **Purpose** | a | b |\n| Effort | c | d |")),
        "[]|[One]|[Other]\n**Purpose**|a|b\nEffort|c|d")
    TestRunner:assertEqual(rows(tables("|| One | Other |\n|---|:-:|---|\n| Purpose | a | b |")),
        "[]|[One]|[Other]\nPurpose|a|b", "nothing between the two pipes")
end)

TestRunner:test("an empty cell in a row keeps the cells after it in their columns", function()
    TestRunner:assertEqual(rows(tables("| Name | From | To |\n|---|---|---|\n| x |  | 3 |\n|  | 1 | |\n| y || 4 |")),
        "[Name]|[From]|[To]\nx||3\n|1|\ny||4")
end)

TestRunner:test("each column keeps its own alignment beside an empty header cell", function()
    local html = tables("| | One | Other |\n|:--|:-:|--:|\n| a | b | c |")
    TestRunner:assertTrue(html:find('<th style="text-align:left"></th>\n<th style="text-align:center">One</th>\n<th style="text-align:right">Other</th>', 1, true) ~= nil, html)
    TestRunner:assertTrue(html:find('<td style="text-align:center">b</td>', 1, true) ~= nil, html)
end)

TestRunner:test("a table written without pipes at its ends has the same cells", function()
    TestRunner:assertEqual(rows(tables("One | Other\n--- | ---\na | b\nc | d")), "[One]|[Other]\na|b\nc|d")
end)

TestRunner:test("a table with no word in its header shows no header row", function()
    TestRunner:assertEqual(rows(tables("| | |\n|---|---|\n| Born | 1058 |\n| Died | 1111 |")), "Born|1058\nDied|1111")
end)

TestRunner:test("too wide for a grid: a cell whose header is empty stands without a label, an empty one is left out", function()
    local html = tables("| | A | B | C |\n|---|---|---|---|\n| **Purpose** | 1 | | 3 |")
    TestRunner:assertTrue(not html:find("<table>", 1, true), "stacked")
    TestRunner:assertTrue(html:find('0.15em 0">**Purpose**</p>', 1, true) ~= nil, html)
    TestRunner:assertTrue(html:find("<b>A:</b> 1</p>", 1, true) ~= nil and html:find("<b>C:</b> 3</p>", 1, true) ~= nil, html)
    TestRunner:assertTrue(not html:find("<b>B:", 1, true) and not html:find("<b>:", 1, true), html)
end)

return TestRunner:summary()
