-- Wiki shots for the Chat Windows page (docs/assets/wiki_shotlist.txt): the
-- question that a result made in the background is ready, and the list of
-- background tasks. Nothing is sent: the list is told what three real runs
-- tell it (an answer saved with the book, a picture of a passage, a typed
-- question), and draws its own windows.
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic } })

local ui = S.open(S.shotsBook("standalone") or "Mock Series 3")
local page = W.prose()
-- a whole sentence of the page, as a reader selects one
local passage = ui.document:getTextFromXPointers(ui.document:getPageXPointer(page), ui.document:getPageXPointer(page + 1))
    :match("%.%s+(%u%l[%w%s,]+)[%.;:]") or W.select(2, 16).text
ui.highlight:clear()

local BackgroundTasks = require("koassistant.ui.background_tasks")
local function run(kind, title, name)
    return BackgroundTasks.add({ kind = kind, title = title, name = name, started = os.time() - 90,
        stop = function() end })
end
local recap = run("artifact", ui.doc_props.display_title, "Recap")
run("picture", passage)
run("chat", "Why is she not afraid?")
-- (the lines that say each was sent away)
S.closeAll()

recap:ready({ view = function() end, key = "wiki" })
S.settle()
S.note("the question:", table.concat(S.texts(), " | "))
S.wiki("background-ready.png")
S.tap("Later")
S.closeAll()

S.plugin:showBackgroundTasks()
S.settle()
S.note("the list:", table.concat(S.texts(), " | "))
S.wiki("background-tasks.png")
S.closeAll()

S.finish()
