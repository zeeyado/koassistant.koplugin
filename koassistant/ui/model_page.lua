--[[--
The page of one model: what KOAssistant knows about it and goes by, a line under each value that
says where it is from (About This Model… on a model's long press). What Test Model found is shown
on this page too, with a word on top about how the test went.

The values and whom they are from are koassistant/request/model_about.lua's, which asks what a
request asks: nothing is worked out here. The words for them are ModelPage.rows and ModelPage.top,
which need no screen; a tap on a row shows its whole message.

@module koassistant.ui.model_page
]]

local UIManager = require("ui/uimanager")
local ModelAbout = require("koassistant.request.model_about")
local ReasoningPrefs = require("koassistant.request.reasoning_prefs")
local SettingsSchema = require("koassistant.ui.settings_schema")
local _ = require("koassistant.core.gettext")
local T = require("ffi/util").template

local ModelPage = {}

-- ── The words ───────────────────────────────────────────────────────────────

local NAMES = {
    context = _("Context Window"), max_output = _("Longest Answer"), reasoning = _("Reasoning"),
    search = _("Text Search"), pictures = _("Images"), temperature = _("Temperature"), web = _("Web Search"),
}

-- Whom a value is from (ModelAbout's `from`), where the provider's name is not in it
local FROM = {
    file = _("set in custom_models.lua"), refusal = _("learned from a refused request"), test = _("your test"),
    setting = _("your setting for Ollama"), seen = _("what Ollama gave it last"),
    tried = _("tested by KOAssistant"), ours = _("KOAssistant's own list"), assumed = _("assumed from similar models"),
}

local function onDay(words, at)
    return at and T(_("%1, %2"), words, os.date("%Y-%m-%d", at)) or words
end

-- @param said table  { from, at, value }: a row, or the word that it hides
local function source(id, said, provider_name)
    local words = FROM[said.from]
    if said.from == "list" or said.from == "server" then
        words = T(_("%1's model list"), provider_name)
    elseif said.from == "docs" then
        words = T(_("%1's documentation"), provider_name)
    elseif said.from == "assumed" and id == "temperature" and said.value.mode == "free" then
        words = _("assumed; a refusal is remembered")
    end
    words = onDay(words, said.at)
    if id == "reasoning" and (said.value.assumed_levels or said.value.assumed_off) then
        return T(_("%1; partly assumed"), words)
    end
    return words
end

local function levelNames(levels)
    local names = {}
    for i, level in ipairs(levels) do names[i] = ReasoningPrefs.effortLabel(level) end
    return names
end

-- A value in words. Nil: there is none to name
local VALUE = {
    context = function(tokens, from)
        -- (Ollama's own row counts its windows in steps of 1,024)
        if from == "setting" then return T(_("up to %1 tokens"), math.floor(tokens / 1024) .. "K") end
        if from == "seen" then return T(_("%1 tokens"), math.floor(tokens / 1024) .. "K") end
        return T(_("%1 tokens"), ModelAbout.tokens(tokens))
    end,
    max_output = function(tokens) return T(_("%1 tokens"), ModelAbout.tokens(tokens)) end,
    reasoning = function(it)
        if it.how == "none" then return _("none") end
        local how = it.how == "always" and _("always on") or it.how == "asked" and _("only when asked")
            or _("can be turned off")
        if not it.levels then return how end
        local names = levelNames(it.levels)
        local levels = #names <= 3 and table.concat(names, ", ") or T(_("%1 to %2"), names[1], names[#names])
        return it.how and T(_("%1; %2"), levels, how) or levels
    end,
    search = function(it)
        return it == "works" and _("works") or it == "before" and _("looks things up before the answer")
            or _("does not work")
    end,
    pictures = function(reads) return reads and _("reads them") or _("does not read them") end,
    temperature = function(it)
        if it.mode == "rejected" then return _("not accepted") end
        if it.mode == "forced" then return T(_("fixed at %1"), string.format("%.1f", it.value)) end
        if it.temp_1_when_reasoning then return _("accepted; 1.0 while it reasons") end
        return it.max and T(_("accepted, up to %1"), string.format("%.1f", it.max)) or _("accepted")
    end,
    web = function(searches) return searches and _("works") or _("does not work") end,
}

-- Where nobody names a value: the word in its place, and what KOAssistant does then
local NOTHING = {
    context = function(_row, about)
        return _("not known"), about.provider == "ollama" and _("your server decides it")
            or _("KOAssistant cannot warn before a text that is too long")
    end,
    max_output = function(row)
        return _("not known"), row.asks and T(_("KOAssistant asks for %1 tokens"), ModelAbout.tokens(row.asks))
            or _("KOAssistant asks for no length")
    end,
    reasoning = function(_row, about)
        return about.tried and _("nothing to set") or _("not known"), _("KOAssistant's requests say nothing about it")
    end,
    search = function(row, _about, provider_name)
        if row.from == "nowhere" then return _("not available"), T(_("KOAssistant has no Text Search at %1"), provider_name) end
        if row.from == "unproven" then
            return _("not available"), _("KOAssistant has not seen it work reliably with this model")
        end
        return _("not known"), _("KOAssistant leaves it off until a test finds that it works")
    end,
    pictures = function()
        return _("not known"), _("KOAssistant sends an image all the same; a refusal is remembered")
    end,
    web = function(row, _about, provider_name)
        return _("not available"), row.from == "nowhere" and T(_("KOAssistant has no web search at %1"), provider_name)
            or _("KOAssistant has not seen it work with this model")
    end,
}

-- What a row is about, in the message a tap on it opens. `add` takes a sentence, or nothing
-- where it does not hold here. Returned: whether that says already what NOTHING says under the row
local ABOUT = {
    context = function(add, row, about)
        add(_("How much the model takes in at once: the text it is sent, the chat so far and its answer."))
        if about.provider ~= "ollama" then
            add(row.value and _("KOAssistant warns before it sends a longer text."))
            return
        end
        add(T(_("Your server decides it, or you do in %1."), require("koassistant.api.ollama").windowSetting()))
        return true
    end,
    max_output = function(add, row)
        add(_("The longest answer the model can write at once, with what it thinks before it."))
        if not row.asks then return end
        add(T(_("KOAssistant asks for up to %1 tokens, unless an action asks for another number."),
            ModelAbout.exactTokens(row.asks)))
        return true
    end,
    reasoning = function(add, row)
        local it = row.value or {}
        add(_("Whether the model thinks before it answers, and the levels it has."))
        add(it.levels and #it.levels > 3 and T(_("Its levels: %1."), table.concat(levelNames(it.levels), ", ")))
        add(it.assumed_levels and _("Nobody names its levels: these are the usual ones."))
        add(it.assumed_off
            and _("Nobody says whether it can be turned off: KOAssistant tries when you set that, and remembers a refusal."))
        add((it.levels or it.how == "asked" or it.how == "can_stop")
            and T(_("What you want from it is set in %1."), SettingsSchema.pathOf("reasoning_per_model")))
    end,
    search = function(add, row)
        add(_("Whether the model can look things up in the open book."))
        add(row.value == "before" and _("This one looks things up first and then answers."))
    end,
    pictures = function(add)
        add(T(_("Whether the model reads images. %1 needs one that does."), require("koassistant.ui.page_picker").NAME))
    end,
    temperature = function(add)
        add(T(_("Lower keeps an answer focused, higher makes it more varied. It is set in %1, and some actions have their own."),
            SettingsSchema.pathOf("temperature")))
    end,
    web = function(add) add(_("Whether the model can search the web for an answer.")) end,
}

-- The parts of the test that a row stands for (`streaming` and `answers` have none)
local ROW_OF = { reasoning = "reasoning", search = "search", longest = "max_output", pictures = "pictures" }

--- The rows of the page in words.
--- @param about table  ModelAbout.of
--- @param provider_name string
--- @param report table|nil  what a test just found (ModelPage.tested)
--- @return table  an array of { id, name, value, source = the line under it, more = function: the
---   message that a tap on it opens }
function ModelPage.rows(about, provider_name, report)
    local tested = {}
    for _idx, line in ipairs(report and report.results or {}) do
        if ROW_OF[line.id] and not line.listed then tested[ROW_OF[line.id]] = line end
    end
    local rows = {}
    for i, row in ipairs(about.rows) do
        local id, said = row.id, tested[row.id]
        local value, from, exact
        if row.value == nil then
            value, from = NOTHING[id](row, about, provider_name)
        else
            value, from = VALUE[id](row.value, row.from), source(id, row, provider_name)
            if type(row.value) == "number" then exact = T(_("%1 (%2)"), value, ModelAbout.exactTokens(row.value)) end
            local other = row.hides
            local others = other and VALUE[id](other.value, other.from)
            -- (two sizes may read the same)
            if other and others ~= value then
                from = T(_("%1; %2: %3"), from, source(id, { from = other.from, value = other.value }, provider_name), others)
            end
            -- (a test of a model KOAssistant tried changes nothing here: it is named beside)
            if about.tried and said and said.ok ~= nil then
                from = T(_("%1; %2"), from, said.ok and onDay(FROM.test, os.time()) or _("your test just now failed"))
            end
        end
        rows[i] = { id = id, name = NAMES[id], value = value, source = from, more = function()
            local sentences = {}
            local told = ABOUT[id](function(sentence)
                if sentence then sentences[#sentences + 1] = sentence end
            end, row, about)
            local parts = { T(_("%1: %2"), NAMES[id], exact or value), table.concat(sentences, " ") }
            if row.value ~= nil then
                parts[3] = T(_("Source: %1"), from)
            elseif not told then
                parts[3] = from
            end
            if said and said.detail then parts[#parts + 1] = T(_("Your test just now: %1"), said.detail) end
            return table.concat(parts, "\n\n")
        end }
    end
    return rows
end

--- The words under the page's title.
--- @param report table|nil  as for ModelPage.rows
function ModelPage.top(about, report)
    local lines = {}
    local function add(words) lines[#lines + 1] = words end
    if about.named then
        add(T(_("%1 is no longer served, so requests go to %2."), about.named, about.model))
    end
    if not report then
        add((about.tried or about.tested_at)
            and _("What KOAssistant knows about this model and goes by. Tap a row for more.")
            or _("Not tested. What KOAssistant knows about this model and goes by. Test Model (☰) finds out more."))
        return table.concat(lines, "\n")
    end
    local search, untold, failed = nil, {}, false
    for _idx, line in ipairs(report.results) do if line.id == "search" then search = line.ok end end
    add(search and _("Tested just now: it answers, and Text Search works.")
        or search == false and _("Tested just now: it answers, but Text Search does not work.")
        or _("Tested just now: it answers."))
    for _idx, line in ipairs(report.results) do
        local row = ROW_OF[line.id]
        if row and line.ok == nil then
            untold[#untold + 1] = NAMES[row]
        elseif line.odd or line.fault or line.ok ~= true and (not row or about.tried) then
            -- (what no row says)
            add(T(_("%1: %2"), line.label, line.detail))
            failed = failed or line.ok == false
        end
    end
    if #untold > 0 then add(T(_("It could not tell: %1. Tap a row for more."), table.concat(untold, ", "))) end
    if report.stopped then add(_("You stopped it here: the rest was not tried.")) end
    if failed and about.tried then
        add(_("KOAssistant knows this model: its settings for it stay as they are."))
    elseif report.unsaved then
        add(_("It could not be saved: KOAssistant goes by it until you close KOReader."))
    end
    return table.concat(lines, "\n")
end

-- ── The page ────────────────────────────────────────────────────────────────

-- A long text stays on the screen until it is tapped
local function say(text)
    local Screen = require("device").screen
    UIManager:show(require("ui/widget/infomessage"):new{
        text = text, show_icon = false,
        width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9),
    })
end

-- Reads again what the provider says about the model
local function update(page)
    local plugin, provider, model, name = page.plugin, page.provider, page.model, page.provider_name
    local function told(kept, nothing)
        page.redraw()
        if not kept then return say(nothing) end
        UIManager:show(require("ui/widget/notification"):new{ text = T(_("Updated from %1's model list"), name) })
    end
    if provider == "ollama" then
        -- (asked while the screen waits: its server is close by)
        UIManager:show(require("ui/widget/notification"):new{ text = _("Checking the server..."), timeout = 1 })
        UIManager:scheduleIn(0.2, function()
            told(plugin:fetchDerivedModelCaps(provider, model),
                _("Ollama says nothing about this model. Is its server running?"))
        end)
        return
    end
    plugin:fetchModelListAsync(provider, function(ids, facts_or_err)
        if not ids then return say(T(_("Could not read %1's model list: %2"), name, facts_or_err or _("unknown error"))) end
        -- (the list is here: what it says of the reader's other models is kept too)
        plugin:keepStatedFacts(provider, facts_or_err, plugin:pickableModels(provider, true))
        told(plugin:keepStatedFacts(provider, facts_or_err, { model }),
            T(_("%1's model list says nothing about this model."), name))
    end)
end

--- Shows a model's page.
--- @param plugin table  the plugin's instance
--- @param opts table|nil { on_close = function: the reader closed it, report = ModelPage.tested's }
--- @return table  { redraw(report) = the page as things are now, menu = KOReader's list }
function ModelPage.show(plugin, provider, model, opts)
    opts = opts or {}
    local FullPage = require("koassistant.ui.full_page")
    local name = plugin:getProviderDisplayName(provider)
    local page = { plugin = plugin, provider = provider, provider_name = name }
    local about

    local function items(report)
        about = ModelAbout.of(provider, model, plugin.settings:readSetting("features") or {})
        page.model = about.model
        local out = {}
        for i, row in ipairs(ModelPage.rows(about, name, report)) do
            out[i] = { text = row.name, list_row = { beside = row.value, detail = row.source },
                callback = function() say(row.more()) end }
        end
        return out
    end
    function page.redraw(report)
        page.menu:switchItemTable(nil, items(report), -1)
        FullPage.describe(page.menu, ModelPage.top(about, report))
    end

    local rows = items(opts.report)
    page.menu = require("koassistant.ui.list_rows").page{
        title = about.model, subtitle = T(_("at %1"), name), items = rows, plugin = plugin,
        on_close = opts.on_close,
        on_hold = function(item) item.callback() end,
        rows = function()
            local menu = { {
                text = SettingsSchema.nameOf(SettingsSchema:getItemById("test_connection")),
                callback = function() plugin:testModel(provider, page.model, { page = page }) end,
            } }
            if not about.tried and (provider == "ollama"
                    or require("koassistant.request.model_facts").hasReader(provider)) then
                menu[2] = { text = T(_("Update from %1's Model List"), name), callback = function() update(page) end }
            end
            return menu
        end,
    }
    FullPage.describe(page.menu, ModelPage.top(about, opts.report))
    return page
end

--- A test of a model is over (AskGPT:testModel): its page with what was found, or, where the
--- model did not even answer, that and what can be done about it.
--- @param report table { results = ProviderProbe's lines, answered, key = whether a key was sent,
---   stopped = the reader ended it, unsaved = what was found could not be written }
--- @param opts table|nil  what the test was started with: { page = the page that is open already,
---   on_close = function: all of it is off the screen again }
function ModelPage.tested(plugin, provider, model, report, opts)
    opts = opts or {}
    if report.answered then
        if opts.page then return opts.page.redraw(report) end
        return ModelPage.show(plugin, provider, model, { report = report, on_close = opts.on_close })
    end
    local line, name = report.results[1], plugin:getProviderDisplayName(provider)
    local dialog
    local rows = {}
    local function add(text, run)
        rows[#rows + 1] = { { text = text, callback = function()
            UIManager:close(dialog)
            if run then run() end
        end } }
    end
    local function again() plugin:testModel(provider, model, opts) end
    -- (Ollama takes no key; the OpenAI Subscription is signed in to)
    if (report.key or line.key) and provider ~= "ollama" and provider ~= "openai_codex" then
        add(report.key and _("Change Key…") or _("Add Key…"), function()
            plugin:showApiKeyDialog(provider, name, not report.key, again, false,
                function() ModelPage.tested(plugin, provider, model, report, opts) end, true)
        end)
    end
    add(_("Try Again"), again)
    add(_("Cancel"), opts.on_close)
    dialog = require("ui/widget/buttondialog"):new{
        title = T(_("%1 at %2 did not answer:"), model, name) .. "\n" .. line.detail,
        title_align = "left", buttons = rows, tap_close_callback = opts.on_close,
    }
    UIManager:show(dialog)
end

return ModelPage
