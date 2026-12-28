-- Wiki shots for the Image Generation page (docs/assets/wiki_shotlist.txt)
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
-- An image provider with a (fake) key: the rows are live
S.features({ image_gen_provider = "openai", api_keys = { openai = W.FAKE.openai } })

local ui = S.open(S.shotsBook("standalone") or "Mock Series 3")
W.prose()

-- Settings → Images, Provider set to OpenAI
S.menuPath({ "KOAssistant", "Images" })
S.note("rows:", table.concat(S.menuRows(), " | "))
S.wiki("image-generation-settings.png")
S.wiki("image_gen_settings.png")
S.closeAll()

-- A tap of Generate Image on a passage: the picture popup
local text = W.select(2, 16).text
local Actions = require("koassistant.prompts.actions")
require("koassistant.ui.dialogs").executeDirectAction(ui, Actions.highlight.image_gen, text,
    S.plugin.configuration, S.plugin)
S.settle()
S.wiki("picture-popup.png")
S.closeAll()

-- A picture in the reader's own words: the general chat window with them
-- typed, then the popup a tap of its Generate Image opens
ui.highlight:clear()
S.plugin:onKOAssistantGeneralChat()
S.settle()
S.plugin.current_input_dialog:setInputText("a photo of an owl on a gate at dusk")
S.settle()
S.wiki("picture-own-words-window.png")
S.tap("Generate Image")
S.settle()
S.wiki("picture-own-words-popup.png")
S.closeAll()

-- The gallery, and one of its pictures on the whole screen (B881): with the
-- pictures of the folder KOA_PICS names, whose pictures.lua says what each is of
local pics = os.getenv("KOA_PICS")
if pics then
    local ImageGenerator = require("koassistant.images.image_generator")
    local lfs = require("libs/libkoreader-lfs")
    local set = dofile(pics .. "/pictures.lua")
    -- (who is in them: the page of people and things)
    require("koassistant.artifacts.action_cache").setXrayCache(ui.document.file, set.xray, 1,
        { model = "scenario", used_book_text = true })
    local saved = {}  -- each picture's name in the gallery, by its file there
    for i, pic in ipairs(set) do
        local f = assert(io.open(pics .. "/" .. pic.file, "rb"))
        local bytes = f:read("*a")
        f:close()
        -- (each made a minute after the one before it, by its record too)
        local time, made = os.time, 1700000000 + i * 60
        os.time = function() return made end  -- luacheck: ignore
        -- (from = the picture it was made from by Change…: the two are versions of one another)
        local from = pic.from and assert(saved[pic.from], pic.from)
        local path, bb = ImageGenerator.saveImage(bytes, pic.subject, { file = ui.document.file, title = set.book }, pic.prompt,
            nil, { provider = pic.provider, model = pic.model, style = pic.style, place = { share = pic.share },
                entries = pic.entries, changes = pic.changes, from = from,
                stack = from and ImageGenerator.stackOf(from, ImageGenerator.readIndex()[from]) })
        os.time = time  -- luacheck: ignore
        lfs.touch(path, made)
        if bb then bb:free() end
        saved[pic.file] = path:match("([^/]+)$")
    end
    S.plugin:showImageBrowser()
    S.settle()
    local grid = S.top()
    S.wiki("generated-images-gallery.png")
    local function open(file)
        for _idx, item in ipairs(grid.items) do
            if item.name == saved[file] then grid.on_tap(item) end
        end
        S.settle()
        S.note("on the whole screen:", S.top().title_bar.title, "|", S.top().title_bar.subtitle)
    end
    -- (the two layouts that are not one scene)
    for file, shot in pairs({ [set.board] = "picture-storyboard.png", [set.map] = "picture-map.png" }) do
        open(file)
        S.wiki(shot)
        S.top():onClose()
        S.settle()
    end
    open(set.view)
    S.wiki("generated-image-view.png")
    -- (the picture and the ones made from it, on their own page)
    S.top().button_table:getButtonById("image_versions").callback()
    S.settle()
    S.wiki("generated-image-versions.png")
    S.top():onClose()
    S.settle()
    grid.title_bar.left_button.callback()
    S.settle()
    S.tap("People and things…")
    S.settle()
    S.wiki("generated-images-people.png")
    S.closeAll()
end

S.finish()
