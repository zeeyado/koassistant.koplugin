-- Wiki shots for the Image Generation page (docs/assets/wiki_shotlist.txt)
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
-- An image provider with a (fake) key: the rows are live
S.features({ image_gen_provider = "openai", api_keys = { openai = W.FAKE.openai } })

local ui = S.open(S.shotsBook("standalone") or "Mock Series 3")
W.prose()

-- Settings → Advanced → Image Generation, Provider set to OpenAI
S.menuPath({ "KOAssistant", "Advanced", "Image Generation" })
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
    local shown
    for i, pic in ipairs(set) do
        local f = assert(io.open(pics .. "/" .. pic.file, "rb"))
        local bytes = f:read("*a")
        f:close()
        local path, bb = ImageGenerator.saveImage(bytes, pic.subject, { file = ui.document.file, title = set.book }, pic.prompt,
            nil, { provider = pic.provider, model = pic.model, style = pic.style, place = { share = pic.share } })
        lfs.touch(path, 1700000000 + i * 60)
        if bb then bb:free() end
        if pic.file == set.view then shown = path:match("([^/]+)$") end
    end
    S.plugin:showImageBrowser()
    S.settle()
    local grid = S.top()
    S.wiki("generated-images-gallery.png")
    for _idx, item in ipairs(grid.items) do
        if item.name == shown then grid.on_tap(item) end
    end
    S.settle()
    S.note("on the whole screen:", S.top().title_bar.title, "|", S.top().title_bar.subtitle)
    S.wiki("generated-image-view.png")
    S.closeAll()
end

S.finish()
