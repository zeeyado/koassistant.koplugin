--[[
A run on part of the book keeps what it was started with (B1003).

The Chat/Action window's chips, the words typed beside an action, its Send book information switch, and a
long press on the action ("Without book information", another model) belong to the run the tap starts. A
run on the whole book took them; one on part of it (the scope popup's "Up to current position",
which spoiler protection picks by itself, or a section) started from a clean copy and lost them
all: no web search, the typed words gone, the usual model, and the book named after the reader had
said not to name it. The popup's question before a run names the company of the model picked at a
long press, and the X-Ray's own Try again repeats the run as it was started. The window's switches
end with it, whatever was started from it, or nothing; an X-Ray built in checkpoints keeps its
window's Send book information for every step.

Every case is walked with the reader's taps, on the whole book first (the control) and then on a
part, and read off the request as it goes out: BookToolRunner.queryWith is the last function
before the wire.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local W = dofile(S.PLUGIN .. "/tests/scenarios/wiki_lib.lua")(S)
local UIManager = S.UIManager

S.features({ provider = "anthropic", api_keys = { anthropic = W.FAKE.anthropic, gemini = W.FAKE.gemini },
    enable_web_search = false, enable_book_tools = false, quick_answer_default = false,
    primary_language = "English",
    favorite_models = { { provider = "gemini", model = "gemini-picked-here" } } })
S.open("Mock Series 3")
-- (after the start, whose migrations clear an answer given before the privacy screen of today)
W.features({ interaction_languages = { "English", "German" }, enable_book_text_extraction = true })
W.prose(4)

-- The network counts as there, and a request ends at the last step before the wire
local NetworkMgr = require("ui/network/manager")
for _i, name in ipairs({ "runWhenConnected", "runWhenOnline" }) do
    NetworkMgr[name] = function(_self, fn) fn() end
end
for _i, name in ipairs({ "isConnected", "isOnline", "isWifiOn" }) do
    NetworkMgr[name] = function() return true end
end
local TYPED = "what about the ferry"
local sent, answer, waiting = {}, nil, nil
require("koassistant.tools.book_tool_runner").queryWith = function(_query, messages, cfg, callback)
    local text = {}
    for _i, m in ipairs(messages) do text[#text + 1] = tostring(m.content) end
    text = table.concat(text, "\n")
    local system = cfg.system or {}
    sent[#sent + 1] = {
        web = cfg.enable_web_search == true and "searches" or "no search",
        typed = text:find(TYPED, 1, true) and "typed words" or "no typed words",
        book = (text:find("Title: \"Mock", 1, true) or text:find("\"Mock Series 3", 1, true)
            or text:find("\"Mock Series 4", 1, true)) and "named" or "not named",
        model = tostring(cfg.provider) .. (cfg.model and ("/" .. cfg.model) or ""),
        note = text:find("the reader's own margin note", 1, true) and "note sent" or "no note",
        german = (tostring(system.text or "") .. text):find("respond in German", 1, true) ~= nil,
        picked_language = cfg.features and cfg.features._session_language,
    }
    waiting = callback
    if answer then
        local a = answer
        answer = nil
        callback(true, a)
    end
end

-- The Chat/Action window on screen (a chip or a gear row builds it anew)
local function inputWindow()
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if type(w.setInputText) == "function" then return w end
    end
end
local function openWindow()
    S.plugin:onKOAssistantBookChat()
    S.settle()
    return inputWindow()
end
-- The window's gear, then one of its rows
local function gear(row)
    inputWindow().title_bar_left_icon_tap_callback()
    S.settle()
    S.tap(row)
end
-- Send book information off for this window (left alone where an earlier window's was still off)
local function bookInfoOff()
    inputWindow().title_bar_left_icon_tap_callback()
    S.settle()
    if S.find("✓ Send book information") then S.tap("✓ Send book information") else UIManager:close(S.top()) end
end
-- What the next window's gear says of Send book information (a check mark: on)
local function nextWindowSwitch()
    openWindow()
    inputWindow().title_bar_left_icon_tap_callback()
    S.settle()
    local said
    for _i, t in ipairs(S.texts()) do if t:find("Send book information", 1, true) then said = t end end
    S.closeAll()
    return said
end
-- The table of contents a section is picked from sits inside a container
local function menuIn(w, depth)
    if type(w) ~= "table" or (depth or 0) > 6 then return nil end
    if w.item_table and w.onMenuSelect then return w end
    for i = 1, #w do
        local m = menuIn(w[i], (depth or 0) + 1)
        if m then return m end
    end
end

-- The one-time word about the privacy screen comes with the first window
openWindow()
S.closeAll()

-- The popup's scopes, as a reader picks them
local SCOPES = {
    { "the whole book", function() S.tap("Full document") end },
    { "up to the reader's place", function()
        local picked
        for _i, b in ipairs(S.buttons()) do
            if b.checked and b.text:find("^Up to current position") then picked = true end
        end
        S.check(picked, "(up to the reader's place is what the popup opens with)")
    end },
    { "a section", function()
        S.tap("Pick section…")
        local toc = menuIn(S.top())
        S.tap(toc.item_table[2].text, toc)
        S.tap("Confirm")
    end },
}
-- Run, past the confirm a scope with unread text asks for; the request it made
local function run()
    sent = {}
    S.tap("Run")
    S.settle()
    if not sent[1] and S.find("Continue") then S.tap("Continue") S.settle() end
    local r = sent[1]
    if not r then S.note("no request; on screen:", tostring(S.top() and S.top().title), table.concat(S.texts(), " | ")) end
    S.closeAll()
    return r or { web = "NO REQUEST" }
end
local function each(what, start, check)
    for _i, scope in ipairs(SCOPES) do
        start()
        scope[2]()
        check(run(), what .. ", " .. scope[1])
    end
end

-- 1. The window: Web on, words typed, Send book information off
each("Web on, words typed, Send book information off", function()
    openWindow()
    S.tap("🌐 OFF")
    bookInfoOff()
    inputWindow():setInputText(TYPED)
    S.tap({ "^Counterarguments" })
end, function(r, what)
    S.check(r.web == "searches" and r.typed == "typed words" and r.book == "not named",
        what .. ": " .. r.web .. ", " .. tostring(r.typed) .. ", the book " .. tostring(r.book))
    local row = nextWindowSwitch()
    S.check(row == "✓ Send book information", "and the next window starts with it on again: " .. tostring(row))
end)
-- (so it does when the popup is closed and nothing ran)
openWindow()
bookInfoOff()
S.tap({ "^Counterarguments" })
S.closeAll()
do
    local row = nextWindowSwitch()
    S.check(row == "✓ Send book information", "the popup closed with no run, the next window: " .. tostring(row))
end

-- 2. What an answer kept with the book never takes, on a part of it either: something attached,
--    a language picked for one chat
local Attachments = require("koassistant.request.attachments")
each("a note attached, German picked for this chat", function()
    openWindow()
    gear("AI response language: English")
    S.tap({ "Deutsch$" })
    Attachments.add(Attachments.makeNote("the reader's own margin note"))
    S.tap({ "^Counterarguments" })
end, function(r, what)
    S.check(r.note == "no note" and Attachments.count() == 0 and not r.picked_language and not r.german,
        what .. ": " .. tostring(r.note) .. ", " .. Attachments.count() .. " left attached, "
        .. (r.picked_language or "the book's language"))
end)

-- 3. A long press on the action in the window: one run without the book's name, one on another
--    company's model
each("long press, Without book information", function()
    openWindow()
    S.hold({ "^Counterarguments" })
    S.tap({ "Without book information$" })
end, function(r, what)
    S.check(r.book == "not named", what .. ": the book " .. tostring(r.book))
end)
each("long press, another model", function()
    openWindow()
    S.hold({ "^Counterarguments" })
    S.tap({ "gemini%-picked%-here" })
end, function(r, what)
    S.check(r.model == "gemini/gemini-picked-here", what .. ": " .. tostring(r.model))
end)

-- 4. The question before a run names the company the text goes to (the book's text on Ask again)
S.plugin.settings:readSetting("features").enable_book_text_extraction = nil
W.features({})
for _i, scope in ipairs(SCOPES) do
    openWindow()
    S.hold({ "^Counterarguments" })
    S.tap({ "gemini%-picked%-here" })
    scope[2]()
    sent = {}
    S.tap("Run")
    local asked = S.top() and tostring(S.top().title)
    S.check(asked:find("Gemini", 1, true) and not asked:find("Anthropic", 1, true),
        "another company's model, " .. scope[1] .. ", the question: " .. asked)
    S.tap("Allow once")
    S.settle()
    if not sent[1] and S.find("Continue") then S.tap("Continue") S.settle() end
    S.check(sent[1] and sent[1].model == "gemini/gemini-picked-here",
        "and the request goes there: " .. tostring(sent[1] and sent[1].model))
    S.closeAll()
end
W.features({ enable_book_text_extraction = true })

-- 5. The summary made on the way to an answer: the book stays out of that request too
openWindow()
S.hold({ "^Counterarguments" })
S.tap({ "Without book information$" })
S.tap("Pick section…")
do
    local toc = menuIn(S.top())
    S.tap(toc.item_table[3].text, toc)
    S.tap("Confirm")
end
S.tap({ "^Generate section summary" })
local first = run()
S.check(first.book == "not named", "a summary made on the way, Without book information: the book "
    .. tostring(first.book))

-- 6. Nothing of all this stays for the next run: one started from the panel, with no window
S.plugin:executeBookLevelAction("counterarguments")
S.settle()
SCOPES[2][2]()
local plain = run()
S.check(plain.web == "no search" and plain.typed == "no typed words" and plain.book == "named"
    and plain.model:find("^anthropic") ~= nil,
    "the next run from the panel: " .. plain.web .. ", " .. tostring(plain.typed) .. ", the book "
    .. tostring(plain.book) .. ", " .. tostring(plain.model))
S.close()

-- 7. An X-Ray of the whole book from the window, answered with something no X-Ray can be made of:
--    Try again sends the same run once more
S.open("Mock Series 4")
do
    openWindow()
    bookInfoOff()
    S.tap({ "^Show More Actions" })
    S.tap({ "^X%-Ray 📄" })
    S.tap({ "^Create X%-Ray" })
    S.tap("The whole book")
    S.tap("In one request now")
    sent, answer = {}, "I am sorry, that did not work out."
    S.tap("Create")
    if not sent[1] and S.find("Continue") then S.tap("Continue") end
    S.settle(4)
    S.check(#sent == 1 and sent[1].book == "not named",
        "an X-Ray with Send book information off: the book " .. tostring(sent[1] and sent[1].book))
    S.tap("Try again")
    S.settle(4)
    S.check(#sent == 2 and sent[2].book == "not named",
        "its Try again: the book " .. tostring(sent[2] and sent[2].book))
    S.closeAll()
end

-- 8. An X-Ray in checkpoints, started from a window with Send book information off: every step keeps it,
--    whatever window the reader opens and closes meanwhile, and so does its Resume; a build
--    started from the panel names the book
local XRAY = '{"type":"fiction","characters":[{"name":"Mara","role":"lead","description":"A person in '
    .. 'the story."}],"locations":[],"themes":[],"lexicon":[],"timeline":[{"event":"Start","chapter":"One",'
    .. '"significance":"It starts."}],"current_state":{"summary":"It goes on."}}'
local function build()
    S.tap({ "^Create X%-Ray" })
    S.tap("The whole book")
    S.tap({ "^In checkpoints, now" })
    S.tap("Create")
    S.tap("Build")
    S.settle(3)
end
do
    sent = {}
    openWindow()
    bookInfoOff()
    S.tap({ "^Show More Actions" })
    S.tap({ "^X%-Ray 📄" })
    build()
    S.check(#sent == 1 and sent[1].book == "not named",
        "in checkpoints with Send book information off, the first step: the book " .. tostring(sent[1] and sent[1].book))
    openWindow()
    inputWindow().onCloseDialog()
    waiting(true, XRAY, nil, nil, {})
    S.settle(4)
    S.check(#sent == 2 and sent[2].book == "not named",
        "the next step, a window opened and closed meanwhile: the book " .. tostring(sent[2] and sent[2].book))
    S.plugin:_cancelXrayLadderBuild()
    S.settle()
    S.plugin:_startXrayLadderBuild(require("koassistant.xray.xray_auto").resumeOpts(
        require("koassistant.xray.xray_auto").lastLadderStop(S.plugin.ui.document.file)))
    S.settle()
    S.tap(S.find("Resume") and "Resume" or "Build")
    S.settle(3)
    S.check(#sent == 3 and sent[3].book == "not named",
        "cancelled and resumed: the book " .. tostring(sent[3] and sent[3].book))
    S.plugin:_cancelXrayLadderBuild()
    S.closeAll()
end

S.finish()
