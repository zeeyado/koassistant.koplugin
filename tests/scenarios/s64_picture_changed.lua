-- Changing a picture that is there (B1082) and drawing it again with other
-- settings (B1084), on KOReader's own windows and keyboard with a reader's
-- taps. A long press in the gallery shows how a picture was made and what can
-- be done with it; the full-screen view has the same on its row. Change
-- picture… is a box for the reader's words: every button of it stands above
-- the keyboard, upright and sideways, its lists open over the keyboard and
-- come back to the words. Change sends the words and the picture's own bytes
-- through a child process, as on a device (what answers is a stand-in: no
-- network), and the new picture opens beside the old one, which is still
-- there. Regenerate… is one window at how the picture was made: it does not
-- scroll, its Prompt button says what becomes of the prompt, and nothing
-- picked in it is a setting. A picture drawn again keeps what it was made from
-- on its record (B1083). The pictures are planted through the plugin's own
-- save.
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
-- KOReader's on-screen keyboard on a device with a real one too (a computer
-- shows none unless its reader asked for it)
_G.G_reader_settings:saveSetting("virtual_keyboard_enabled", true)
local SETTINGS = {
    image_gen_provider = "gemini", image_gen_style = "ink", image_gen_shape = "landscape", image_gen_detail = "draft",
    api_keys = { openai = "sk-scenario-not-a-key", gemini = "scenario-not-a-key" },
    custom_providers = { { id = "custom_shed", name = "The Shed", base_url = "http://127.0.0.1:9/v1/chat/completions",
        api_key_required = false, default_model = "shed-chat" } },
}
S.features(SETTINGS)

local ui = S.open("Mock Series 3")
local file = ui.document.file
local Blitbuffer = require("ffi/blitbuffer")
local Event = require("ui/event")
local lfs = require("libs/libkoreader-lfs")
local mime = require("mime")
local BaseHandler = require("koassistant.api.base")
local ImageGenerator = require("koassistant.images.image_generator")
local ModelLists = require("koassistant.request.model_lists")
local PromptWriter = require("koassistant.images.prompt_writer")
local UIManager, Screen = S.UIManager, S.Screen
local BOOK = { file = file, title = "Mock Series 3 - The Orchard" }
local MODEL = ModelLists._image_models.openai[1]
local WATERCOLOR = PromptWriter.styleText({ image_gen_style = "watercolor" })

-- ── Pictures, each with a gray of its own, saved as drawn ones are ──
local count = 0
local function png(gray, w, h)
    count = count + 1
    local bb = Blitbuffer.new(w or 600, h or 900, Blitbuffer.TYPE_BB8)
    bb:fill(Blitbuffer.Color8(gray))
    local path = S.RUN .. "/picture" .. count .. ".png"
    bb:writePNG(path)
    bb:free()
    local f = assert(io.open(path, "rb"))
    local bytes = f:read("*a")
    f:close()
    return bytes
end
local function plant(subject, gray, meta)
    local bytes = png(gray)
    local written = meta and meta.written
    local path, bb = ImageGenerator.saveImage(bytes, subject, BOOK,
        meta and meta.prompt or "Watercolor on rough paper: " .. subject .. ", a ladder against the oldest tree.",
        written and "Prompt written by scenario-writer from the passage." or nil, meta)
    if bb then bb:free() end
    lfs.touch(path, 1700000000 + count * 60)
    return path:match("([^/]+)$"), bytes
end
local MADE = { provider = "openai", model = MODEL, style = WATERCOLOR, shape = "portrait", detail = "standard",
    written = true, kinds = { "nearby_text" }, place = { share = 0.4 } }
local first, first_bytes = plant("The grower among the rows", 200, MADE)

-- ── The provider's stand-in, in the child process of a request ──
local SENT = S.RUN .. "/sent.txt"
local answer
BaseHandler.resolveForSubprocess = function() return nil end
BaseHandler.fetchInSubprocess = function(url, opts)
    local f = io.open(SENT, "wb")
    f:write(url, "\n", opts.body)
    f:close()
    return 200, '{"data":[{"b64_json":"' .. mime.b64(answer) .. '"}]}'
end
require("ui/network/manager").runWhenConnected = function(_self, fn) fn() end
S.allowForks()
local function sent()
    local f = io.open(SENT, "rb")
    if not f then return nil end
    local url, body = f:read("*l"), f:read("*a")
    f:close()
    os.remove(SENT)
    return url, require("json").decode(body)
end

-- ── Windows ──
local function stack()
    local out = {}
    for _idx, w in ipairs(UIManager._window_stack) do out[#out + 1] = w.widget end
    return out
end
local function keyboard()
    for _idx, w in ipairs(stack()) do
        if w.name == "VirtualKeyboard" then return w end
    end
end
local function named(title)
    local all = stack()
    for i = #all, 1, -1 do
        if all[i].title == title then return all[i] end
    end
end
local function box() return named("Change the picture") end
local function texts(w) return table.concat(S.texts(w), " | ") end
local function view()
    local w = S.top()
    return w and w.items and w.turn and w or nil
end
local function words() return box():getInputText() end
local function setting(name) return (S.plugin.settings:readSetting("features") or {})[name] end
local function unchanged()
    return setting("image_gen_provider") == SETTINGS.image_gen_provider and setting("image_gen_style") == SETTINGS.image_gen_style
        and setting("image_gen_shape") == SETTINGS.image_gen_shape and setting("image_gen_detail") == SETTINGS.image_gen_detail
end

-- Every button of the box is on the screen, above the keyboard, its words whole
local function boxStands(what, b)
    UIManager:forceRePaint()
    b = b or box()
    local keys = keyboard()
    if not S.check(b ~= nil and keys ~= nil, what .. ": the box and its keyboard") then return end
    local top = Screen:getHeight() - keys.dimen.h
    local low, cut, small = 0, {}, {}
    for _idx, one in ipairs(S.buttons(b)) do
        local d = one.button.dimen
        low = math.max(low, d.y + d.h)
        if one.button.label_widget:isTruncated() then cut[#cut + 1] = one.text end
        if one.button.did_truncation_tweaks then small[#small + 1] = one.text end
    end
    S.note(what .. ": the box from", b.dialog_frame.dimen.y, "to", b.dialog_frame.dimen.y + b.dialog_frame.dimen.h,
        "its last button ends at", low, "the keyboard starts at", top)
    S.check(b.dialog_frame.dimen.y >= 0 and low <= top, what .. ": every button stands above the keyboard")
    if #small > 0 then S.note(what .. ": in a smaller font:", table.concat(small, ", ")) end
    S.check(#cut == 0, what .. ": no button's words are cut" .. (#cut > 0 and " (" .. table.concat(cut, ", ") .. ")" or ""))
end
-- A window of rows stands whole on the screen
local function windowStands(what)
    UIManager:forceRePaint()
    local w = S.top()
    S.note(what .. ":", texts(w), "; height", w._frame.dimen.h, "of", Screen:getHeight())
    S.check(w._scroll == nil and w._frame.dimen.h <= Screen:getHeight(), what .. ": it fits the screen without scrolling")
end

-- The grey lines under a window's rows, by their words
local OLD_STYLE = "⚠ The new style is not in the prompt. Tap for more."
local WITHOUT_CHANGES = "⚠ Your changes are not drawn again. Tap for more."
local function lines()
    local out, seen = {}, {}
    local function walk(node)
        if type(node) ~= "table" or seen[node] then return end
        seen[node] = true
        if node.onTapLine then out[node[1].text] = node end
        for i = 1, #node do walk(node[i]) end
    end
    walk(S.top()._frame)
    return out
end

-- ── 1. A long press in the gallery ──
S.plugin:showImageBrowser()
S.settle()
local grid = S.top()
S.check(grid.items and #grid.items == 1, "the gallery, with the one picture")
local function hold(name)
    for _idx, item in ipairs(grid.items) do
        if item.name == name then grid.on_hold(item) end
    end
    S.settle()
    UIManager:forceRePaint()
    return S.top()
end
local tv = hold(first)
S.check(texts(tv):find("Change picture… | Regenerate… | Edit prompt… | Delete image… |", 1, true) == 1,
    "a long press: what can be done with it: " .. texts(tv))
S.check(tostring(tv.text):find("Drawn by OpenAI / " .. MODEL .. ".", 1, true) == 1, "over how it was made")
S.check(tv.title == "The grower among the rows", "its title is what the picture is of: " .. tostring(tv.title))
S.shot("hold")

-- ── 2. The box ──
S.tap("Change picture…")
S.check(texts(box()) == "Provider: OpenAI ▾ | Model: " .. MODEL .. " ▾ | Cancel | Detail: Standard ▾ | Change",
    "who drew it changes it, with the same model and Detail: " .. texts(box()))
boxStands("upright")
S.shot("box")
S.tap("Change")
S.check(box() ~= nil and lfs.attributes(SENT, "mode") == nil, "without words nothing is sent, and the box stays")
S.settle(6)
box():setInputText("at night, with a lantern in the tree")
-- a list opens over the keyboard, and comes back to the words
S.tap({ "^Provider: " })
S.check(keyboard() == nil and S.find("✓ OpenAI") == S.top(), "Provider's list lies over no keyboard: " .. texts())
S.shot("box_providers")
S.tap("Gemini")
S.check(box() ~= nil and S.find("Provider: Gemini ▾") ~= nil and words() == "at night, with a lantern in the tree",
    "a pick, and the box is back with the words: " .. texts(box()))
boxStands("another provider")
S.tap({ "^Detail: " })
S.tap("Best")
S.check(S.find("Detail: Best ▾") ~= nil and unchanged(), "a Detail for this change alone: no setting is touched")
-- a server of the reader's own: nobody knows what its model does with a picture
S.tap({ "^Provider: " })
S.tap("Another provider…")
S.tap("The Shed")
S.check(S.find("Provider: The Shed ▾") ~= nil and S.find("Model: Server default ▾") ~= nil
    and tostring(box().description):find("⚠ It is not known whether this model can change a picture.", 1, true) ~= nil,
    "a server of the reader's own: the box says what nobody knows")
boxStands("the longest text")
S.shot("box_unknown")
S.tap("Cancel", box())
S.check(box() == nil and S.top() == tv, "Cancel leads back to the picture")
S.tap("Change picture…")
S.check(words() == "at night, with a lantern in the tree" and S.find("Provider: The Shed ▾") ~= nil, "and the box opens again as it was left")
S.tap({ "^Provider: " })
S.tap("OpenAI")
S.check(S.find("Model: " .. MODEL .. " ▾") ~= nil, "back to who drew it, and its model")

-- ── 3. Change ──
answer = png(60)
S.tap("Change")
S.check(S.waitFor(view, 15), "the answer comes through the child process, and the new picture is on the whole screen")
UIManager:forceRePaint()
local url, body = sent()
S.check(url == "https://api.openai.com/v1/images/edits", "it was asked at the address that changes pictures: " .. tostring(url))
S.check(body and body.prompt == "at night, with a lantern in the tree" and body.model == MODEL, "with the words as they were typed")
S.check(body and mime.unb64((body.images[1].image_url:gsub("^data:image/png;base64,", ""))) == first_bytes,
    "and the picture itself, byte for byte (" .. #first_bytes .. ")")
S.check(not UIManager:isWidgetShown(tv), "the window it was asked for in is gone")
local v = view()
local second = v:item().name
S.note("the line under its title:", v.title_bar.subtitle)
S.check(v:item().name ~= first and v.title_bar.title == "The grower among the rows"
    and v.title_bar.subtitle == "Version 2 of 2 · changed: at night, with a lantern in the tree · 40%",
    "the changed picture opens beside the one it was made from (B1083), and its line says what was changed")
S.shot("changed")
local index = ImageGenerator.readIndex()
S.check(index[second].from == first and index[second].stack == first and #index[second].changes == 1
    and index[first] ~= nil and lfs.attributes(ImageGenerator.getImagesDir() .. "/" .. first, "mode") == "file",
    "its record says what it came from, and that picture is still there")
S.check(unchanged(), "no setting is touched")

-- ── 4. The full-screen view's row ──
do
    local ids, id_of, off = {}, {}, {}
    for id, b in pairs(v.button_table.button_by_id) do id_of[b] = id end
    for _idx, b in ipairs(v.button_table.buttons_layout[1]) do
        ids[#ids + 1] = tostring(id_of[b])
        if b.dimen.x < 0 or b.dimen.x + b.dimen.w > Screen:getWidth() or b.dimen.w < Screen:scaleBySize(24) then
            off[#off + 1] = tostring(id_of[b])
        end
    end
    S.check(table.concat(ids, " ") == "image_change image_regenerate image_size image_rotate image_info delete_image prev_image next_image close",
        "the row: " .. table.concat(ids, " "))
    S.check(#off == 0, "every button of it on the screen, none too narrow for a finger" .. (#off > 0 and ": " .. table.concat(off, " ") or ""))
end
v.button_table:getButtonById("image_change").callback()
S.settle()
S.check(box() ~= nil and words() == "", "Change… opens the box over it, for a new change")
S.tap("Cancel", box())
S.check(S.top() == v, "and Cancel is back at the picture")

-- ── 5. Regenerate… on a changed picture: the change once more, over the picture before it ──
v.button_table:getButtonById("image_regenerate").callback()
S.settle()
S.check(box() ~= nil and words() == "at night, with a lantern in the tree"
    and tostring(box().description):find("The picture before this one is changed once more", 1, true) == 1,
    "Regenerate… on a changed picture: its words, over the picture before it")
boxStands("once more")
S.shot("box_once_more")
S.tap("Cancel", box())
v:onClose()
S.settle()
UIManager:forceRePaint()
S.check(S.top() == grid and #grid.items == 1 and grid.items[1].name == second and grid.items[1].count == 2,
    "the gallery has both as one, the new one on top")
S.shot("gallery")
S.check(texts(hold(second)):find("Change picture… | Regenerate… | Versions (2)… | Edit prompt… | Delete image… |", 1, true) == 1,
    "a long press leads to the pictures behind it: " .. texts())
S.tap("Versions (2)…")
local gallery = grid
grid = S.top()
S.check(#grid.items == 2 and grid.items[1].name == first and grid.items[2].label == "2. at night, with a lantern in the tree",
    "each of the two on their page, the changed one with what was changed: " .. grid.items[1].label .. " | " .. grid.items[2].label)
S.shot("versions")

-- ── 6. Regenerate…: one window, at how the picture was made ──
hold(first)
S.tap("Regenerate…")
local window = S.top()
S.check(texts():find("Prompt: As it is ▾ | Style: Watercolor ▾ | Layout: One scene ▾ | Shape: Portrait ▾ | Detail: Standard ▾ | "
    .. "Provider: OpenAI ▾ | Model: " .. MODEL .. " ▾", 1, true) == 1, "how it was made, not the settings: " .. texts())
windowStands("the window")
do
    local by = {}
    for _idx, b in ipairs(S.buttons()) do by[b.text] = b.button end
    local away, here = by["Regenerate in background"], by["Regenerate"]
    S.check(away and here and away.dimen.y == here.dimen.y and not away.did_truncation_tweaks and not here.did_truncation_tweaks,
        "Regenerate in background and Regenerate, side by side at one size")
end
S.shot("window")
S.tap("Style: Watercolor ▾")
S.shot("window_styles")
S.tap({ "Pencil sketch$" })
S.check(S.find("Style: Pencil sketch ▾") ~= nil and S.find("Prompt: Rewritten by AI ▾") ~= nil,
    "another style: the Prompt button says that AI will rewrite the prompt")
S.check(next(lines()) == nil, "and no line warns of anything")
windowStands("another style")
S.shot("window_rewritten")
S.tap("Prompt: Rewritten by AI ▾")
S.shot("window_prompt_list")
S.tap("As it is")
S.check(S.find("Prompt: As it is ▾") ~= nil and lines()[OLD_STYLE] ~= nil,
    "the reader keeps the prompt: one grey line says what that means")
windowStands("the prompt kept")
S.shot("window_kept")
lines()[OLD_STYLE]:onTapLine()
S.settle()
UIManager:forceRePaint()
S.shot("window_kept_why")
S.check(tostring(S.top().text):find("so the picture keeps its old style", 1, true) ~= nil, "a tap on it says it in full")
UIManager:close(S.top())
S.settle()
-- the prompt in an editor, and back
S.tap("Prompt: As it is ▾")
S.tap("Edit it…")
local editor = named("Edit prompt")
S.check(editor ~= nil and editor:getInputText():find("a ladder against the oldest tree", 1, true) ~= nil, "Edit it… opens the prompt")
boxStands("the prompt's editor", editor)
S.shot("editor")
editor:setInputText("Watercolor on rough paper: the grower among the rows, no ladder.")
S.tap("OK")
S.check(S.find("Prompt: Your edit ▾") ~= nil, "OK leads back to the window: " .. texts())
S.tap("Shape: Portrait ▾")
S.tap({ "Square$" })
S.check(S.find("Shape: Square ▾") ~= nil and unchanged(), "what is picked here is this picture's alone")
answer = png(120, 800, 800)
S.tap("Regenerate")
S.check(S.waitFor(view, 15), "and Regenerate draws")
url, body = sent()
S.check(url == "https://api.openai.com/v1/images/generations"
    and body.prompt == "Watercolor on rough paper: the grower among the rows, no ladder." and body.images == nil,
    "the reader's own text, word for word, and no picture with it")
S.check(not UIManager:isWidgetShown(window) and unchanged(), "the window is gone, and the settings are as they were")
v = view()
index = ImageGenerator.readIndex()
local third = v:item().name
S.check(index[third].from == first and index[third].stack == first and index[third].changes == nil
    and index[third].shape == "square" and index[third].place.share == 0.4, "its record: from which picture, in which shape, at the same place of the book")
S.check(#v.items == 3 and v.at == 3, "three pictures now, none of them overwritten")
v:onClose()
S.settle()
S.check(S.top() == grid and #grid.items == 3 and grid.items[3].name == third, "and all on their page, the new one last")

-- ── 7. A changed picture whose first one is gone, with a style picked: two lines, and still no scrolling ──
ImageGenerator.deleteImages({ first })
grid:onClose()
gallery:onClose()
S.settle()
-- (a picture's versions, from the gallery's tile)
local function versionsOf(name)
    hold(name)
    S.tap({ "^Versions %(" })
    grid = S.top()
end
S.plugin:showImageBrowser()
S.settle()
grid = S.top()
versionsOf(third)
hold(second)
S.check(tostring(S.top().text):find("Changed by OpenAI / " .. MODEL .. ".", 1, true) == 1, "a long press on a changed picture: who changed it")
S.shot("hold_changed")
S.tap("Regenerate…")
S.check(lines()[WITHOUT_CHANGES] ~= nil and lines()[OLD_STYLE] == nil, "with the picture before it gone, the first prompt is all there is, and a line says so")
S.tap("Style: Watercolor ▾")
S.tap({ "Pencil sketch$" })
S.tap("Prompt: Rewritten by AI ▾")
S.tap("As it is")
S.check(lines()[WITHOUT_CHANGES] ~= nil and lines()[OLD_STYLE] ~= nil, "both lines at once")
windowStands("both lines")
S.shot("window_two_lines")
S.closeAll()

-- ── 8. A picture nothing is on record of ──
do
    local store = require("luasettings"):open(ImageGenerator.getImagesDir() .. "/" .. ImageGenerator.getIndexFilename())
    local all = store:readSetting("images")
    all[third] = nil
    store:saveSetting("images", all)
    store:flush()
    S.plugin:showImageBrowser()
    S.settle()
    if S.top().item_table then
        S.tap("All images", S.top())
        S.settle()
    end
    grid = S.top()
    local menu = hold(third)
    S.check(texts(menu) == "Change picture… | Delete image…", "a picture nothing is known of: " .. texts(menu))
    S.shot("hold_unknown")
    S.tap("Change picture…")
    S.check(S.find("Provider: Gemini ▾") ~= nil, "who the settings draw with changes it: " .. texts(box()))
    S.tap("Cancel", box())
    S.closeAll()
end

-- ── 9. The screen turned ──
UIManager:sendEvent(Event:new("SetRotationMode", 1))
S.settle()
UIManager:forceRePaint()
S.plugin:showImageBrowser()
S.settle()
if S.top().item_table then
    S.tap("All images", S.top())
    S.settle()
end
grid = S.top()
hold(second)
S.shot("turned_hold")
S.tap("Change picture…")
boxStands("sideways")
S.shot("turned_box")
S.tap({ "^Provider: " })
S.shot("turned_box_providers")
S.tap("Another provider…")
S.tap("The Shed")
boxStands("sideways, with the warning")
S.shot("turned_box_unknown")
S.tap("Cancel", box())
S.tap("Edit prompt…")
boxStands("the prompt's editor, sideways", named("Edit prompt"))
S.shot("turned_editor")
S.tap("Cancel", named("Edit prompt"))
S.tap("Regenerate…")
UIManager:forceRePaint()
do
    local frame = S.top()._frame.dimen
    S.note("sideways: the window from", frame.y, "to", frame.y + frame.h, "of", Screen:getHeight(), "scrolls:", S.top()._scroll ~= nil)
    S.check(frame.y >= 0 and frame.y + frame.h <= Screen:getHeight(), "sideways: the window stands on the screen")
end
S.shot("turned_window")
S.closeAll()
UIManager:sendEvent(Event:new("SetRotationMode", 0))
S.settle()

S.finish()
