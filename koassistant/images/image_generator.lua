--[[--
KOAssistant Image Generator

Generates an image from a text description using the currently configured
AI provider's image-generation endpoint and shows the result on the whole
screen, in the gallery's view (koassistant/images/image_view.lua).

Currently supported providers and their image-generation endpoints:
  • openai     → https://api.openai.com/v1/images/generations   (gpt-image family)
  • xai        → https://api.x.ai/v1/images/generations         (grok-imagine-image)
  • gemini     → generateContent with IMAGE modality             (gemini-*-image)
  • openrouter → https://openrouter.ai/api/v1/images             (its Image API: many makers)
  • replicate  → https://api.replicate.com/v1/models/<owner>/<name>/predictions
    (an image provider only: one key for many makers' models; the fetch
    child follows the prediction to its end, followPrediction, and the
    picture is fetched from the https link it answers with, without the key)
  • a custom OpenAI-compatible provider the reader picks as Provider (B845,
    PR #130): <its chat address's root>/images/generations (customEndpoint),
    its own key or none, a typed model id or the server's default, and a
    field the server refuses left out of a second send (refusedField)
  • any other provider the reader has set up and picks under Another
    provider… (B851): the same request, at the images route beside its own
    chat address (builtinEndpoint; Ollama at its OpenAI-style root)

One rule (B851): a provider makes pictures when there is a way to ask it (a
request of its own above, or OpenAI's images format on its own server:
openEndpoint) AND the reader picked it. Nothing draws unpicked but OpenAI,
xAI, Gemini and OpenRouter under Follow main provider (Replicate is no chat
provider, so it is never the one followed).

Model inventory lives in koassistant/request/model_lists.lua (`_image_models`);
this file holds only wire/endpoint facts. Generated images are kept in
data_dir/koassistant_images (filename = date + prompt snippet); the
Generated Images browser (koassistant/images/image_browser.lua) manages them.

Public API:
  ImageGenerator.generate(word, configuration, settings, book_info)
      `word` = selected text / description; `configuration` = global config
      table (resolved by updateConfigFromSettings); `settings` = LuaSettings
      instance (for GUI-entered API keys); `book_info` = optional
      { file, title } — associates the saved image with a book in the
      images index (per-book gallery / artifact browser row).
  ImageGenerator.effectiveProvider(features, main_provider, settings)
      → provider|nil, reason — the dispatch's provider.
  ImageGenerator.providerFirst(plugin, on_ready) — at every tap that leads
      to a new picture: when nobody can draw as the settings stand, THE
      question who makes the images (askProvider; askChoices = who it lists,
      an image provider without a key among them where that is what is
      missing: its row opens the key's box; its last row, Another provider…,
      leads to the reader's other providers). The doors themselves always
      show (B1045).
  ImageGenerator.buildPrompt / buildRequest / parseResponse / errorMessage /
      imageExtension — pure: the framed prompt, the request as sent (Shape
      and Detail turned into each model's own parameters, with
      pictureFacts / shapeRatio), the answer read, the refusal worded, the
      file type from the bytes (unit-tested; tests/inspect.lua --image and
      the audit's image probe build and read with them).
  ImageGenerator.regenerate(spec, configuration, settings) — a recorded
      prompt (or the reader's edit of it) drawn again (S7) with the settings
      picked for that picture (picture_actions.lua's window, which starts at
      how it was made), the kinds it carries judged for the provider it goes
      to (promptKinds); madeBy says who drew it and can be asked again.
  A picture that is there, changed in the reader's words, is
      koassistant/images/picture_change.lua's (B1082): its run is _run too.
  ImageGenerator.getImagesDir()
  Index API: readIndex, recordImage, removeIndexEntries, booksWithImages,
  updateIndexForMove, getIndexFilename, promptKinds, subjectFromName.
  Files: saveImage (file, index entry, thumbnail from one decode),
  deleteImages, thumbnailPath / thumbnailSize / makeThumbnail,
  sweepThumbnails.
]]

local json   = require("json")
local ffi    = require("ffi")
local ffiutil = require("ffi/util")
local logger = require("koassistant.core.logger")
local mime   = require("mime")
local BaseHandler = require("koassistant.api.base")
local ModelLists = require("koassistant.request.model_lists")
local _ = require("koassistant.core.gettext")
local T = ffiutil.template

--- Where one of the settings is, for a text that sends the reader there.
local function settingPath(...) return require("koassistant.ui.settings_schema").pathOf(...) end

local ImageGenerator = {}

-- ---------------------------------------------------------------------------
-- Provider image-generation endpoint table
-- ---------------------------------------------------------------------------

--[[
 Provider entries (wire/endpoint facts ONLY — model inventory lives in
 koassistant/request/model_lists.lua `_image_models`, first entry = default):
   url        - base URL (OpenAI-style) or base URL for Gemini model interpolation
   key_header - HTTP header used for authentication
   is_gemini  - when true, use Gemini's generateContent protocol instead of OpenAI images API

 Gemini ("Nano Banana") note:
   The gemini-*-image models use the standard generateContent endpoint with
   responseModalities=["IMAGE","TEXT"] and return images as inlineData
   base64 parts in candidates[] -- not the OpenAI images response shape.
]]
local IMAGE_ENDPOINTS = {
    openai = {
        url        = "https://api.openai.com/v1/images/generations",
        key_header = "Authorization",  -- "Bearer <key>"
    },
    xai = {
        url        = "https://api.x.ai/v1/images/generations",
        key_header = "Authorization",
    },
    gemini = {
        -- Base URL; model is appended as: <base>/<model>:generateContent
        url        = "https://generativelanguage.googleapis.com/v1beta/models",
        key_header = "x-goog-api-key",
        is_gemini  = true,
    },
    openrouter = {
        -- OpenRouter's Image API (image round S3): the answer is
        -- data[].b64_json with its media_type; a generation that fails is a
        -- 502 and is not billed. The catalog lists every model with the
        -- parameters it takes (no key needed).
        url        = "https://openrouter.ai/api/v1/images",
        key_header = "Authorization",
        catalog    = "https://openrouter.ai/api/v1/images/models",
    },
    replicate = {
        -- Replicate's predictions API: <url>/<owner>/<name>/predictions
        -- starts one, `predictions`/<id> reads it as it stands. Its key draws
        -- pictures only (ModelLists.isImageOnly).
        url         = "https://api.replicate.com/v1/models",
        key_header  = "Authorization",
        predictions = "https://api.replicate.com/v1/predictions",
        is_replicate = true,
    },
}

-- How long Replicate holds the request that starts a prediction (Prefer:
-- wait, 60 at most); how long the fetch child waits for the picture in all,
-- from the first send, which is also the Cancel-After the prediction carries,
-- so one the reader no longer waits for (Stop, the reader asleep, KOReader
-- closed) is ended by Replicate at about the moment it would be given up
-- here; and the pause between two looks at a prediction still running
local REPLICATE_WAIT = 60
local REPLICATE_LIMIT = 180
local REPLICATE_POLL = 2

-- ---------------------------------------------------------------------------
-- Internal helpers
-- ---------------------------------------------------------------------------

-- A URL's origin, for deciding where a provider's key may be sent: the scheme
-- and the authority as written, and a key to compare two origins by
-- (lowercase, the scheme's own port dropped). nil for anything a URL parser
-- could read two ways: white space, a control character, a backslash, and an
-- authority that is not a plain host with an optional port. The authority is
-- taken up to the first slash and must hold nothing else (no "?", "#", "@" or
-- "%"): LuaSocket releases differ in where they end it, and
-- "https://server?@elsewhere/x" must never count as the server (PR #130; the
-- review of 2026-12-05).
local function httpOrigin(url)
    if type(url) ~= "string" or url:find("[%s%c\\]") then return nil end
    local scheme, authority = url:match("^(https?)://([^/]+)")
    if not authority then return nil end
    if not (authority:match("^[%w%._%-]+$") or authority:match("^[%w%._%-]+:%d+$")
            or authority:match("^%[[%x:%.]+%]$") or authority:match("^%[[%x:%.]+%]:%d+$")) then
        return nil
    end
    local default_port = scheme == "https" and ":443$" or ":80$"
    return scheme .. "://" .. authority, scheme .. "://" .. (authority:lower():gsub(default_port, ""))
end

--- A custom provider's image endpoint (B845, PR #130): the OpenAI-style
--- images route beside its chat route (ConfigHelper.serverChatUrl, from the
--- address the reader typed: ".../v1/chat/completions", ".../v1" and the bare
--- server give ".../v1/images/generations"), so the key is only ever sent to the
--- server it was entered for. nil for an id that is no custom provider, and for
--- an address that gives no such route (a query string, a chat address that ends
--- otherwise, one httpOrigin refuses). Pure.
--- @return table|nil { url, key_header, open = true, key_required, custom_provider (its settings entry),
---   origin, origin_key }
function ImageGenerator.customEndpoint(provider, features)
    -- never one of the image providers, whatever a settings file says
    if type(provider) ~= "string" or IMAGE_ENDPOINTS[provider] then return nil end
    for _idx, entry in ipairs(type(features) == "table" and type(features.custom_providers) == "table"
            and features.custom_providers or {}) do
        if type(entry) == "table" and entry.id == provider and type(entry.base_url) == "string" then
            local url = require("koassistant.core.config_helper").serverChatUrl(entry.base_url):gsub("/+$", "")
            local origin, origin_key = httpOrigin(url)
            local root, count = url:gsub("/chat/completions$", "")
            if origin and count > 0 and not url:find("[?#]") then
                return { url = root .. "/images/generations", key_header = "Authorization",
                    open = true, key_required = entry.api_key_required ~= false,
                    custom_provider = entry, origin = origin, origin_key = origin_key }
            end
        end
    end
end

-- A built-in provider whose own chat address is not OpenAI's format while its
-- server answers OpenAI's format at another root: what its chat path is
-- swapped for, and whether it works without a key. Docs-based (B851, the
-- maintainer 2026-12-07: "just make it docs based for now"): Ollama's OpenAI
-- compatibility lives at "<server>/v1", and its images route there was
-- documented as experimental (model, prompt, size and response_format; the
-- picture comes back as b64_json). Only Ollama 0.14.3 to 0.32.5 has that
-- route: 0.32.6 (2026-08-04) took image generation out, "temporarily" by its
-- release notes, and no version up to 0.40.21 has it again (B873; read from
-- Ollama's source by version). A newer Ollama has no such route, so the
-- reader is told the server has nothing at the images address. No picture
-- was drawn through an Ollama here.
local OPENAI_STYLE_ROOT = {
    ollama = { from = "/api/chat$", to = "/v1", keyless = true },
}

--- The image endpoint of a built-in provider that has no image request of
--- its own here (B851; the maintainer, 2026-12-07, of a custom provider being
--- the only other choice: "why only that?"): OpenAI's images route beside the
--- chat route its requests go to (".../chat/completions" gives
--- ".../images/generations"), or at the root its server answers OpenAI's
--- format on (OPENAI_STYLE_ROOT). The request is the one a custom provider
--- gets, with the provider's own key, to the server its chat requests go to
--- (ConfigHelper.chatUrl: the reader's own address for it, the region). nil
--- for the image providers themselves, for an id that is no built-in
--- provider, and for one whose address gives no such route (Anthropic,
--- Cohere, Perplexity, Bedrock, the OpenAI Subscription): there is no way to
--- ask it. Whether the server makes images nobody knows before it is tried.
--- @return table|nil { url, key_header, open = true, key_required, origin, origin_key }
function ImageGenerator.builtinEndpoint(provider, features)
    if type(provider) ~= "string" or IMAGE_ENDPOINTS[provider] then return nil end
    local shipped = require("koassistant.api.defaults").ProviderDefaults[provider]
    if type(shipped) ~= "table" or type(shipped.base_url) ~= "string" then return nil end
    local style = OPENAI_STYLE_ROOT[provider]
    local from = style and style.from or "/chat/completions$"
    -- the shipped address first: no setting is read for a provider that
    -- speaks another format
    if not shipped.base_url:find(from) then return nil end
    local url = require("koassistant.core.config_helper").chatUrl(provider, features)
    if type(url) ~= "string" then return nil end
    url = url:match("^%s*(.-)%s*$"):gsub("/+$", "")
    local origin, origin_key = httpOrigin(url)
    if not origin or url:find("[?#]") then return nil end
    local root, count = url:gsub(from, style and style.to or "")
    if count == 0 then return nil end
    return { url = root .. "/images/generations", key_header = "Authorization",
        open = true, key_required = not (style and style.keyless),
        origin = origin, origin_key = origin_key }
end

--- The image endpoint of a provider that is asked in OpenAI's images format
--- on its own server, at the reader's word (B851): a custom provider
--- (customEndpoint) or a built-in one outside the image providers
--- (builtinEndpoint). Its `open` says so: nothing here has tested that server
--- for pictures, its model is the ID the reader typed or the server's own, a
--- field it refuses is left out of a second send, its key follows no
--- redirect. Every place that treats such a provider apart asks this.
function ImageGenerator.openEndpoint(provider, features)
    return ImageGenerator.customEndpoint(provider, features)
        or ImageGenerator.builtinEndpoint(provider, features)
end

-- A provider's image endpoint: an image provider's own, or an open one
local function imageEndpoint(provider, features)
    return IMAGE_ENDPOINTS[provider] or ImageGenerator.openEndpoint(provider, features)
end

--- Resolve the API key for a provider (GUI keys > apikeys.lua, placeholder-
--- aware). Shared logic lives in koassistant/api/base.lua.
local function resolveApiKey(provider, settings)
    return BaseHandler.getApiKey(provider, settings)
end

--- Resolve which provider image generation should use.
--- Chain (maintainer decision 2026-07-16): explicit `image_gen_provider`
--- ("auto"/nil = follow the main provider) > main provider when image-capable.
--- No fallback hunting through other configured keys — never spend on a
--- provider the user didn't pick for the job. A custom provider, and any
--- other provider outside the image providers (B851), draws only as an
--- explicit pick (B845, the maintainer 2026-12-05): Follow main provider
--- follows the image providers alone (the four that are chat providers too;
--- Replicate never is one), since a chat server's address says nothing about
--- whether it can draw.
--- @param features table       resolved config features (image_gen_* keys)
--- @param main_provider string the active chat provider
--- @param settings table       LuaSettings instance (for GUI API keys)
--- @return string|nil provider, nil|"no_endpoint"|"no_key" reason
function ImageGenerator.effectiveProvider(features, main_provider, settings)
    local pick = features and features.image_gen_provider
    local endpoint
    local provider
    if type(pick) == "string" and pick ~= "" and pick ~= "auto" then
        provider = pick
        endpoint = imageEndpoint(provider, features)
    else
        provider = main_provider
        endpoint = provider and IMAGE_ENDPOINTS[provider]
    end
    if not provider or not endpoint then
        return nil, "no_endpoint"
    end
    if endpoint.key_required ~= false and not resolveApiKey(provider, settings) then
        return nil, "no_key"
    end
    return provider
end

-- The image providers in the order the settings list them, with their names
ImageGenerator.PROVIDERS = { "openai", "xai", "gemini", "openrouter", "replicate" }
local PROVIDER_NAMES = { openai = "OpenAI", xai = "xAI (Grok)", gemini = "Gemini", openrouter = "OpenRouter",
    replicate = "Replicate" }

--- A provider's name on the image surfaces: an image provider by its brand
--- (as the Provider row names it), a custom provider by the name the reader
--- gave it (read from `features` where the caller has no plugin), any other
--- by the plugin's display name.
function ImageGenerator.providerName(provider, plugin, features)
    if PROVIDER_NAMES[provider] then return PROVIDER_NAMES[provider] end
    if provider and plugin and plugin.getProviderDisplayName then
        local ok, name = pcall(plugin.getProviderDisplayName, plugin, provider)
        if ok and type(name) == "string" and name ~= "" then return name end
    end
    for _idx, entry in ipairs(type(features) == "table" and type(features.custom_providers) == "table"
            and features.custom_providers or {}) do
        if type(entry) == "table" and entry.id == provider and type(entry.name) == "string" and entry.name ~= "" then
            return entry.name
        end
    end
    return tostring(provider)
end

--- The image providers a refused picture can be sent to instead (B880): the
--- built-in ones the reader has a key for, in the order the settings list
--- them, minus those `tried` (a set) in the run. Never a custom server or
--- another chat provider: those draw only when picked as Provider.
function ImageGenerator.otherImageProviders(tried, settings)
    local out = {}
    for _idx, p in ipairs(ImageGenerator.PROVIDERS) do
        if not (tried and tried[p]) and resolveApiKey(p, settings) then out[#out + 1] = p end
    end
    return out
end

--- The Provider row's listed choices (the Images settings,
--- and the picture popup): Follow main provider, the image providers, then
--- each custom provider whose address gives an image route (B845), by the
--- name the reader gave it. Pure: { { value, text }, ... }. The list's last
--- row, Another provider…, is no value of its own: it leads to
--- otherProviders (ImageOptions.providerItems builds the whole list).
function ImageGenerator.providerOptions(features)
    local out = { { value = "auto", text = _("Follow main provider") } }
    for _idx, p in ipairs(ImageGenerator.PROVIDERS) do
        out[#out + 1] = { value = p, text = PROVIDER_NAMES[p] }
    end
    for _idx, entry in ipairs(type(features) == "table" and type(features.custom_providers) == "table"
            and features.custom_providers or {}) do
        if type(entry) == "table" and type(entry.id) == "string"
                and ImageGenerator.customEndpoint(entry.id, features) then
            out[#out + 1] = { value = entry.id, custom = true,
                text = (type(entry.name) == "string" and entry.name ~= "") and entry.name or entry.id }
        end
    end
    return out
end

--- A Provider value in words: its choice's text, a provider picked under
--- Another provider… by its name (B851; `plugin` names it as the app does),
--- or the value itself for one that is no longer a choice (a custom provider
--- that was removed).
function ImageGenerator.providerOptionText(features, value, plugin)
    if not (type(value) == "string" and value ~= "") then value = "auto" end
    for _idx, o in ipairs(ImageGenerator.providerOptions(features)) do
        if o.value == value then return o.text end
    end
    if ImageGenerator.builtinEndpoint(value, features) then
        return ImageGenerator.providerName(value, plugin, features)
    end
    return tostring(value)
end

--- The reader's other providers that can be asked for a picture (B851): every
--- built-in provider outside the image providers that is set up (its key, or
--- none needed) and whose address gives an images route (builtinEndpoint), by
--- name. The choices of the Provider list's Another provider…: none of them is
--- tested for pictures here, each is asked as a custom provider is, and none
--- draws unpicked. Read when that list opens, never for a gate.
--- @return table { { value, text }, ... } sorted by text
function ImageGenerator.otherProviders(features, settings, plugin)
    local out = {}
    for _idx, id in ipairs(ModelLists.getAllProviders()) do
        local endpoint = ImageGenerator.builtinEndpoint(id, features)
        if endpoint and (endpoint.key_required == false or resolveApiKey(id, settings)) then
            out[#out + 1] = { value = id, text = ImageGenerator.providerName(id, plugin, features) }
        end
    end
    table.sort(out, function(a, b) return a.text:lower() < b.text:lower() end)
    return out
end

-- Provider on Follow main provider (unset, empty or "auto")
local function followsMain(features)
    local pick = features and features.image_gen_provider
    return not (type(pick) == "string" and pick ~= "" and pick ~= "auto")
end

--- The image providers with an API key, in the settings' order.
function ImageGenerator.keyedProviders(settings)
    local out = {}
    for _idx, p in ipairs(ImageGenerator.PROVIDERS) do
        if resolveApiKey(p, settings) then out[#out + 1] = p end
    end
    return out
end

-- The provider the Provider setting names: the one picked, or the chat
-- provider it follows
local function namedProvider(features, main_provider)
    if followsMain(features) then return main_provider end
    return features.image_gen_provider
end

--- Who the question lists, in its order (S4; B845, the maintainer 2026-12-07:
--- "Offer their server there"; B1045): the provider in effect first when a
--- key is all it lacks; then who can draw now, the chat provider itself when
--- it is a custom server that could draw, the image providers with a key in
--- the settings' order, the reader's other custom servers that could draw;
--- then, when no image provider has a key, those without one. "Could draw":
--- its address gives an images route (customEndpoint) and it has its key or
--- needs none; whether it makes images nobody knows before it is tried, which
--- is why it draws only once picked, and a tap here is that pick.
--- @return table { { provider = id, no_key = true or nil }, ... }
function ImageGenerator.askChoices(features, main_provider, settings)
    local out, others = {}, {}
    local _drawing, reason = ImageGenerator.effectiveProvider(features, main_provider, settings)
    local lacks = reason == "no_key" and namedProvider(features, main_provider) or nil
    if lacks then out[1] = { provider = lacks, no_key = true } end
    for _idx, o in ipairs(ImageGenerator.providerOptions(features)) do
        local endpoint = o.custom and ImageGenerator.customEndpoint(o.value, features)
        if endpoint and (endpoint.key_required == false or resolveApiKey(o.value, settings)) then
            if o.value == main_provider then
                out[#out + 1] = { provider = o.value }
            else
                others[#others + 1] = { provider = o.value }
            end
        end
    end
    local keyed = ImageGenerator.keyedProviders(settings)
    for _idx, p in ipairs(keyed) do out[#out + 1] = { provider = p } end
    for _idx, c in ipairs(others) do out[#out + 1] = c end
    if #keyed == 0 then
        for _idx, p in ipairs(ImageGenerator.PROVIDERS) do
            if p ~= lacks then out[#out + 1] = { provider = p, no_key = true } end
        end
    end
    return out
end

--- THE question when nobody can draw as the settings stand (S4; B1045, the
--- maintainer 2026-12-24, of buttons that were not there without a key:
--- "just let it show"): who makes the images. One line on why it is asked
--- (opts.reason: the provider in effect has no key, the one picked can no
--- longer be asked, or the chat provider is not one of the image providers),
--- then ONE text whatever the provider is (the maintainer, 2026-12-07, of
--- three sentences, one for a provider there is no way to ask, one for a
--- provider that could be asked and one for a custom server, each with more
--- text after its colon: "why not have a catch all message ... and why not
--- link to adding a custom one? or another provider"). It says what the app
--- knows (the chat provider is not one of the image providers it knows; never
--- that it makes no images, which nobody knows of a LocalAI or an Ollama:
--- B845, B851), that the answer is saved and where, then the question with
--- its choices right under it. Every choice is listed, even a single one: the
--- answer decides who is billed. `choices` = askChoices' rows; one without a
--- key is worded as in every list of providers and opens the key's box first,
--- and a key saved there is the pick. The Provider list's last row follows
--- them, Another provider… (the reader's other providers and Your Own Server
--- or Service…: ImageOptions.pickOther; with a plugin to show it through).
--- That list, or the key's box, closed without a pick comes back here.
--- on_pick(provider) after a pick; Cancel and a tap outside save nothing, so
--- the next tap asks again (opts.on_cancel: what to go back to then).
function ImageGenerator.askProvider(main_provider, choices, plugin, on_pick, features, opts)
    opts = opts or {}
    local UIManager = require("ui/uimanager")
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local rows = {}
    local function again()
        ImageGenerator.askProvider(main_provider, choices, plugin, on_pick, features, opts)
    end
    for _idx, choice in ipairs(choices) do
        local provider, no_key = choice.provider, choice.no_key
        local name = ImageGenerator.providerName(provider, plugin, features)
        rows[#rows + 1] = { {
            text = no_key and T(_("%1 (no key)"), name) or name,
            callback = function()
                UIManager:close(dialog)
                if not no_key then
                    on_pick(provider)
                    return
                end
                plugin:showApiKeyDialog(provider, name, false, function()
                    if resolveApiKey(provider, plugin.settings) then on_pick(provider) else again() end
                end, nil, again)
            end,
        } }
    end
    if plugin and plugin.settings and plugin.showQuickSettingsPopup then
        rows[#rows + 1] = { {
            text = _("Another provider…"),
            callback = function()
                UIManager:close(dialog)
                require("koassistant.images.image_options").pickOther(plugin, on_pick, again)
            end,
        } }
    end
    rows[#rows + 1] = { {
        text = _("Cancel"),
        id = "close",
        callback = function()
            UIManager:close(dialog)
            if opts.on_cancel then opts.on_cancel() end
        end,
    } }
    local told = {}
    if opts.reason == "no_key" then
        told[1] = T(_("%1 is your image provider, but it has no API key yet."),
            ImageGenerator.providerName(namedProvider(features, main_provider), plugin, features))
    elseif not followsMain(features) then
        told[1] = _("The image provider you picked can no longer be asked for images.")
    elseif main_provider then
        told[1] = T(_("%1 is not one of the image providers KOAssistant knows."),
            ImageGenerator.providerName(main_provider, plugin, features))
    end
    for _idx, choice in ipairs(choices) do
        if choice.no_key then
            told[#told + 1] = _("A provider marked (no key) asks for its API key first.")
            break
        end
    end
    told[#told + 1] = T(_("Your answer is saved as the image provider (%1)."), settingPath("image_gen_provider"))
    dialog = ButtonDialog:new{
        title = table.concat(told, " ") .. "\n\n" .. _("Make images with:"),
        buttons = rows,
        tap_close_callback = opts.on_cancel,
    }
    UIManager:show(dialog)
    return dialog
end

-- The S4 question's answer, saved as Provider (the settings, the request's
-- features, the plugin's copy). A provider picked under Another provider…
-- brings the model ID typed for it along: the run that goes on reads it
-- from its own features.
local function saveAskedProvider(settings, features, plugin, picked)
    local stored
    if settings then
        local f = settings:readSetting("features") or {}
        f.image_gen_provider = picked
        stored = f["image_gen_model_" .. tostring(picked)]
        settings:saveSetting("features", f)
        settings:flush()
    end
    if features then
        features.image_gen_provider = picked
        if stored ~= nil then features["image_gen_model_" .. tostring(picked)] = stored end
    end
    if plugin and plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
    logger.info("KOAssistant: image provider set by the first-tap question:", picked)
end

-- Asks who makes the images when nobody can as these features stand, then
-- go_on() with the answer saved; a key added for the provider in effect is no
-- new answer and changes no setting. spec = { settings, plugin, run = the
-- run's own features (they take the answer along), on_cancel }. false =
-- nothing was asked: somebody draws, or there is no plugin to add a key or
-- pick through.
local function askWhoDraws(features, main_provider, spec, go_on)
    local provider, reason = ImageGenerator.effectiveProvider(features, main_provider, spec.settings)
    if provider then return false end
    local choices = {}
    for _idx, c in ipairs(ImageGenerator.askChoices(features, main_provider, spec.settings)) do
        if not c.no_key or (spec.plugin and spec.plugin.showApiKeyDialog) then choices[#choices + 1] = c end
    end
    if #choices == 0 then return false end
    local lacked = reason == "no_key" and namedProvider(features, main_provider) or nil
    ImageGenerator.askProvider(main_provider, choices, spec.plugin, function(picked)
        if picked ~= lacked then saveAskedProvider(spec.settings, spec.run, spec.plugin, picked) end
        go_on()
    end, features, { reason = reason, on_cancel = spec.on_cancel })
    return true
end

--- The question at the tap, before a picture's popup (B537, B1045): when
--- nobody can draw as the settings stand, ask who makes the images first (the
--- answer saved as Provider), then on_ready(); otherwise on_ready() at once.
--- The popup then shows the provider that draws and its model, and nothing
--- typed in it waits on the question. Cancel does nothing, so the next tap
--- asks again.
function ImageGenerator.providerFirst(plugin, on_ready)
    local settings = plugin and plugin.settings
    local features = settings and settings:readSetting("features") or {}
    local main_provider = require("koassistant.core.config_helper").mainProvider(features)
    if not askWhoDraws(features, main_provider, { settings = settings, plugin = plugin }, on_ready) then
        on_ready()
    end
end

--- The note for one picture (S5, D9; the picture popup's Add a note…, B537):
--- a box the size of the chat's, its example as the gray hint inside it.
--- on_ok(text), or on_ok(nil) when the note was left empty (the picture goes
--- without one); Cancel does nothing. opts.confirm_text names the button,
--- opts.title and opts.hint word the box for another text (what to draw,
--- ImageOptions.askWords).
function ImageGenerator.askNote(prefill, on_ok, opts)
    opts = opts or {}
    local UIManager = require("ui/uimanager")
    local InputDialog = require("ui/widget/inputdialog")
    local Screen = require("device").screen
    local dialog
    local buttons = { {
        {
            text = _("Cancel"),
            id = "close",
            callback = function() UIManager:close(dialog) end,
        },
        {
            text = opts.confirm_text or _("OK"),
            is_enter_default = true,
            callback = function()
                local text = dialog:getInputText()
                UIManager:close(dialog)
                on_ok((type(text) == "string" and text:match("%S")) and text or nil)
            end,
        },
    } }
    dialog = InputDialog:new{
        title = opts.title or _("Note for the picture"),
        input = prefill or "",
        input_hint = opts.hint
            or _("The setting or context, details for the picture (at night, close up, in the rain), what to include, or other instructions"),
        allow_newline = true,
        text_height = Screen:scaleBySize(96),
        buttons = buttons,
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

--- THE picker of X-Ray entries. For a picture's prompt (B535, B537: the
--- prompt writer reads them; B965: with the reader's own words as typed they
--- go along themselves): the reader's list, five at most. For a chat (the
--- Attach menu, B546): opts. The ones picked first
--- (at first those the passage and the note, or the words, name), then the
--- suggested ones, then every
--- other entry under its category, with a name search; a tap marks or clears
--- one, and the rows keep the places they opened in. Closing it (the X, Back)
--- hands the list back in the order picked: there is no Done to find.
--- @param tiers table PromptWriter.pickerTiers(...)
--- @param picks table names picked so far
--- @param on_done function(names)
--- @param opts table|nil { max, full = what a tap on one more says }
function ImageGenerator.pickEntries(tiers, picks, on_done, opts)
    local UIManager = require("ui/uimanager")
    local Menu = require("ui/widget/menu")
    local FullPage = require("koassistant.ui.full_page")
    local InfoMessage = require("ui/widget/infomessage")
    local max = opts and opts.max or require("koassistant.images.prompt_writer").ENTRIES_MAX
    local chosen, order = {}, {}
    for _idx, n in ipairs(picks or {}) do
        if type(n) == "string" and not chosen[n:lower()] then
            chosen[n:lower()] = true
            order[#order + 1] = n
        end
    end
    local filter, menu
    local function title()
        return T(_("Pick X-Ray entries (%1 of %2)"), #order, max)
    end
    local items
    local function toggle(row)
        local low = row.name:lower()
        if chosen[low] then
            chosen[low] = nil
            for i = #order, 1, -1 do
                if order[i]:lower() == low then table.remove(order, i) end
            end
        elseif #order >= max then
            UIManager:show(InfoMessage:new{
                text = opts and opts.full or T(_("A picture takes %1 entries at most."), max),
                timeout = 3,
            })
            return
        else
            chosen[low] = true
            order[#order + 1] = row.name
        end
        menu:switchItemTable(title(), items(), -1)
    end
    items = function()
        local out = {}
        local function add(label, rows)
            local shown = {}
            for _idx, row in ipairs(rows or {}) do
                if not filter or row.name:lower():find(filter, 1, true) then shown[#shown + 1] = row end
            end
            if #shown == 0 then return end
            if label then out[#out + 1] = { text = label, bold = true, callback = function() end } end
            for _idx, row in ipairs(shown) do
                local r = row
                -- a carried entry names its book, as the X-Ray's category
                -- pages do ("Innkeeper · Book 2")
                out[#out + 1] = {
                    text = (chosen[r.name:lower()] and "\u{2611} " or "\u{2610} ") .. r.name
                        .. (r.role and (" \u{00B7} " .. r.role) or "")
                        .. (r.from and (" \u{00B7} " .. r.from) or ""),
                    callback = function() toggle(r) end,
                }
            end
        end
        add(nil, tiers.picked)
        add(_("Suggested"), tiers.suggested)
        for _idx, g in ipairs(tiers.groups or {}) do add(g.label, g.rows) end
        return out
    end
    menu = Menu:new{
        title = title(),
        item_table = items(),
        is_borderless = true,
        is_popout = false,
        onScreenResize = FullPage.onScreenResize,
        title_bar_fm_style = true,
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        close_callback = function() on_done(order) end,
        search_callback = function(search_string)
            filter = (type(search_string) == "string" and search_string ~= "") and search_string:lower() or nil
            menu:switchItemTable(title(), items(), 1)
        end,
    }
    UIManager:show(menu)
    return menu
end

--- Resolve the image model: explicit per-provider setting (a retired id sent
--- as its replacement) > list default.
local function resolveImageModel(provider, features)
    return ModelLists.resolveImageModel(provider, features and features["image_gen_model_" .. provider])
end

--- Show a simple error / informational notice. `unasked`: it comes while the
--- reader is busy with the book (a picture made in the background), so the
--- taps already on their way are dropped instead of dismissing it unread.
local function showNotice(text, unasked)
    local UIManager  = require("ui/uimanager")
    local InfoMessage = require("ui/widget/infomessage")
    UIManager:show(InfoMessage:new{ text = text, flush_events_on_show = unasked or nil })
end

--- Return v only when it is a string, nil otherwise. KOReader's json.decode
--- maps JSON null to a truthy sentinel, so decoded fields must be
--- type-checked, never truthiness-checked.
local function str(v)
    return type(v) == "string" and v or nil
end

function ImageGenerator.getImagesDir()
    local DataStorage = require("datastorage")
    return DataStorage:getDataDir() .. "/koassistant_images"
end

--- The file extension an image's bytes call for: JPEG and WebP by their magic
--- bytes, PNG otherwise. Gemini and xAI answer JPEG; every image used to be
--- named .png. KOReader decodes by content either way.
function ImageGenerator.imageExtension(bytes)
    if type(bytes) == "string" then
        if bytes:sub(1, 3) == "\255\216\255" then return "jpg" end
        if bytes:sub(1, 4) == "RIFF" and bytes:sub(9, 12) == "WEBP" then return "webp" end
    end
    return "png"
end

-- What a refusal by an image provider's safety check carries (B844): OpenAI's
-- code, its older one, Azure's, and the words such a sentence uses whoever
-- words it (a custom server may pass another provider's refusal on, or word
-- its own)
local REFUSAL_CODES = { moderation_blocked = true, content_policy_violation = true, content_filter = true }
local REFUSAL_WORDS = { "safety system", "content policy", "content moderation", "content filter", "moderation" }
-- And the words of Replicate's models, which name what the check saw, so no
-- likeness of a character (B971): "The input or output was flagged as sensitive.
-- Please try again with different inputs. (E005)", "NSFW content detected. Try
-- running it again, or try a different prompt."
local CONTENT_WORDS = { "flagged as sensitive", "nsfw content" }
-- All that a prediction FLUX Schnell's checker refused can say (seen 2026-12-22).
-- An ordinary fault of the input has a sentence of its own there ("Input validation
-- error: ..."), and the prompt's length is none (2026-12-24)
local REPLICATE_REFUSED = "user input error"
-- Statuses that are never a refusal of the picture: the key, the balance,
-- the address, the rate
local NEVER_REFUSALS = { [401] = true, [402] = true, [404] = true, [429] = true }

local function saysOne(text, words)
    for _idx, word in ipairs(words) do
        if text:find(word, 1, true) then return true end
    end
    return false
end

--- Whether a refusal, in the words the reader is shown, says that the check
--- minded what the picture shows, as against one that gives no reason, which
--- is most often a likeness. Pure.
function ImageGenerator.refusedContent(message)
    local text = type(message) == "string" and message:lower() or ""
    return saysOne(text, CONTENT_WORDS)
        or ("\n" .. text .. "\n"):find("\n" .. REPLICATE_REFUSED .. "\n", 1, true) ~= nil
end

--- Whether a failed image request (status other than 200) is the provider's
--- safety check refusing (B844), as against a wrong request, a missing key or
--- a server's fault, and what it refused: "picture" = the picture it made, or
--- it did not say what (a plainer description can be tried); "prompt" = the
--- prompt itself, where the provider says so (OpenAI's input stage: the
--- passage's own words, which a plainer person does not change); nil = no
--- safety refusal. The sentence is read by BaseHandler.errorSentence. Pure.
--- A wrong request that names its field is never one, whatever its words:
--- the Content Filter's own field is called `moderation` (B879), and a
--- provider that will not take its value says so with that word (OpenAI: the
--- error's `param`, any but the prompt; Replicate: its list of the inputs it
--- will not take).
function ImageGenerator.safetyRefusal(code, body)
    if NEVER_REFUSALS[tonumber(code) or 0] then return nil end
    local okj, parsed = pcall(json.decode, type(body) == "string" and body or "")
    if not okj or type(parsed) ~= "table" then return nil end
    local sentence, err = BaseHandler.errorSentence(parsed)
    local coded = type(err) == "table" and (REFUSAL_CODES[str(err.code) or ""] or REFUSAL_CODES[str(err.type) or ""])
    if not coded then
        local param = type(err) == "table" and str(err.param) or nil
        if (param and param ~= "prompt") or type(parsed.invalid_fields) == "table" then return nil end
        local text = (sentence or ""):lower()
        if not (saysOne(text, REFUSAL_WORDS) or saysOne(text, CONTENT_WORDS)) then return nil end
    end
    local details = type(err) == "table" and type(err.moderation_details) == "table" and err.moderation_details
        or (type(parsed.moderation_details) == "table" and parsed.moderation_details) or {}
    return str(details.moderation_stage) == "input" and "prompt" or "picture"
end

-- The fields of a custom server's image request it may not take (B845)
local OPTIONAL_FIELDS = { "output_format", "quality", "size" }
local OPTIONAL_SET = { output_format = true, quality = true, size = true }
-- How a refusal speaks of the size without naming the field: a model that draws in
-- steps or proportions of its own ("resolution must be 1k, 1.5k or 2k.", "only supports
-- aspect ratios 1:1, 4:3, ...", "supports only 1K or 2K output."; six of the twenty
-- models tried at one gateway, 2026-12-24)
local SIZE_SAID = { "resolution", "aspect ratio", "%dk output" }

--- The optional field a custom server's refusal names (B845): a 400 or 422
--- that says it will not take `size`, `quality` or `output_format` while the
--- request carried it. Read where the answer SAYS it, never in the whole
--- body (a server may echo the request back): the error's `param`; a FastAPI
--- server's list of problems, each with its place in the body; Replicate's
--- list of the inputs it will not take ("input.safety_tolerance"); else the
--- error's own sentence, where the field named first, as a word, is the one
--- ("Argument not supported: size", "Unknown name \"output_format\": Cannot
--- find field."), the size also by what it is (SIZE_SAID). Never for a
--- refusal by the safety check: a refused prompt is not sent again. Pure.
--- @param sent table the request body as it was sent (for Replicate its
---   `input`, where a model's fields are)
--- @param fields table|nil the fields that may be left out, in the order
---   they are looked for; default: the three optional ones of a custom
---   server's request (the Content Filter's own: dropRefusedFilter)
--- @return string|nil the field
function ImageGenerator.refusedField(code, body, sent, fields)
    code = tonumber(code)
    if code ~= 400 and code ~= 422 then return nil end
    if type(sent) ~= "table" or type(body) ~= "string" then return nil end
    if ImageGenerator.safetyRefusal(code, body) then return nil end
    local optional = OPTIONAL_SET
    if fields then
        optional = {}
        for _idx, field in ipairs(fields) do optional[field] = true end
    else
        fields = OPTIONAL_FIELDS
    end
    local sentence
    local okj, parsed = pcall(json.decode, body)
    if okj and type(parsed) == "table" then
        local err
        sentence, err = BaseHandler.errorSentence(parsed)
        -- the field the error itself names: that one, or (another field's) none
        local param = type(err) == "table" and str(err.param) or nil
        if param then
            return (optional[param] and sent[param] ~= nil) and param or nil
        end
        if type(parsed.detail) == "table" then
            for _idx, problem in ipairs(parsed.detail) do
                local loc = type(problem) == "table" and type(problem.loc) == "table" and problem.loc or {}
                local name = loc[#loc]
                if type(name) == "string" and optional[name] and sent[name] ~= nil then return name end
            end
            return nil
        end
        if type(parsed.invalid_fields) == "table" then
            for _idx, problem in ipairs(parsed.invalid_fields) do
                local name = type(problem) == "table" and str(problem.field) or nil
                name = name and name:match("([^.]+)$")
                if name and optional[name] and sent[name] ~= nil then return name end
            end
            return nil
        end
    else
        -- a server that answers in plain words
        sentence = body:sub(1, 600)
    end
    local text = (sentence or ""):lower()
    local first, first_at
    for _idx, field in ipairs(fields) do
        if sent[field] ~= nil then
            local at = text:find("%f[%w_]" .. field .. "%f[^%w_]")
            if field == "size" then
                for _i, words in ipairs(SIZE_SAID) do at = at or text:find(words) end
            end
            if at and (not first_at or at < first_at) then first, first_at = field, at end
        end
    end
    return first
end

--- The request body to send again after a custom server refused it (B845):
--- the first refusal that names an optional field loses that field, a second
--- one every optional field still there (a server that takes none of them is
--- told so in two sends, not four). nil when the refusal names nothing that
--- was sent: the answer then stands. Changes `body` in place and returns it.
--- @param round number how many times the body was already sent again
function ImageGenerator.dropRefused(body, code, answer, round)
    local field = ImageGenerator.refusedField(code, answer, body)
    if not field then return nil end
    if (round or 0) >= 1 then
        for _idx, f in ipairs(OPTIONAL_FIELDS) do body[f] = nil end
    else
        body[field] = nil
    end
    return body
end

--- The request body to send again after a provider refused the Content
--- Filter's own field (B879): a 400 or 422 that names a field the setting
--- added (OpenAI's `moderation`, a listed Replicate model's input) loses
--- every such field, once, and the provider's own filter then judges the
--- picture. A model's inputs can change between two model rounds (a
--- tolerance range that ends lower, a value that left a list): without this
--- every picture of that model would fail until the list is corrected. nil
--- when the refusal names none of them (the answer then stands; Replicate
--- answers 201 to a request it takes, with the input in it), and never for a
--- refusal by the safety check. Changes the request's body in place and
--- returns it.
--- @param request table what buildRequest returned (its filter_fields)
--- @param round number how many times the body was already sent again
function ImageGenerator.dropRefusedFilter(request, code, answer, round)
    local fields = type(request) == "table" and request.filter_fields
    if type(fields) ~= "table" or type(request.body) ~= "table" or (round or 0) >= 1 then return nil end
    local body = request.body
    local holder = type(body.input) == "table" and body.input or body
    if not ImageGenerator.refusedField(code, answer, holder, fields) then return nil end
    for _idx, field in ipairs(fields) do holder[field] = nil end
    return body
end

--- What a refused or failed request (status other than 200) shows (B459): the
--- provider's own message where the body carries one, and OpenAI's moderation
--- refusal named as such, with the stage it refused at. Second value: what
--- the safety check refused (safetyRefusal's answer: "picture", for which a
--- plainer description can be tried; "prompt", which another provider may
--- still draw), nil for every other failure. Runs in the fetch child.
function ImageGenerator.errorMessage(code, body)
    local msg = type(body) == "string" and body or ""
    local refused = ImageGenerator.safetyRefusal(code, msg)
    local okj, parsed = pcall(json.decode, msg)
    local err = okj and type(parsed) == "table" and parsed.error or nil
    if type(err) == "table" then
        local text = str(err.message) or ""
        if str(err.code) == "moderation_blocked" then
            local details = type(err.moderation_details) == "table" and err.moderation_details
                or (type(parsed.moderation_details) == "table" and parsed.moderation_details) or {}
            local stage = str(details.moderation_stage)
            local head
            if stage == "input" then
                head = _("OpenAI's moderation refused the prompt, so nothing was drawn.")
            elseif stage == "output" then
                head = _("OpenAI's moderation refused the picture it made.")
            else
                head = _("OpenAI's moderation refused this request.")
            end
            if text ~= "" then head = head .. "\n\n" .. text:sub(1, 300) end
            return head, refused
        end
        if text ~= "" then msg = text end
    elseif type(err) == "string" and err ~= "" then
        msg = err
    elseif okj and type(parsed) == "table" and str(parsed.detail) then
        -- a FastAPI server's own shape ({"detail": "Not Found"})
        msg = parsed.detail
    end
    -- No status: the fetch's own sentence says why no answer came (B1031)
    if not tonumber(code) then return msg, refused end
    return "HTTP " .. tostring(code) .. ": " .. msg:sub(1, 300), refused
end

-- ---------------------------------------------------------------------------
-- The images index
-- Maps image filename → { book_file, book_title, prompt, provenance,
-- description, provider, model, shape, detail, screen, caps, kinds, from,
-- stack, changes, created } so the gallery can offer per-book views, draw a
-- prompt again as the picture was made where the record says how, and keep
-- the pictures made from one another together. Lives INSIDE the images dir
-- (already registry-tracked, so reset/backup flows cover it with no new
-- registry work), like the thumbnails folder. Images absent from the index
-- stay valid; a picture made outside a book has no book_file.
-- ---------------------------------------------------------------------------

local INDEX_FILENAME = "koassistant_index.lua"
local THUMB_DIRNAME = "thumbnails"

--- The index file's basename (the gallery excludes it from image listings).
function ImageGenerator.getIndexFilename()
    return INDEX_FILENAME
end

local function openIndex()
    local LuaSettings = require("luasettings")
    return LuaSettings:open(ImageGenerator.getImagesDir() .. "/" .. INDEX_FILENAME)
end

--- Read the whole index: { [filename] = { book_file, book_title, prompt, created, ... } }
function ImageGenerator.readIndex()
    local idx = openIndex():readSetting("images")
    return type(idx) == "table" and idx or {}
end

local function writeIndex(index)
    local store = openIndex()
    store:saveSetting("images", index)
    store:flush()
end

--- Record a saved image (called at save time): its book when it has one, the
--- prompt sent, the provenance line (who wrote the prompt, from what, nil
--- without it), and meta = { description (the picture's subject), provider,
--- model (who drew it), kinds (the kinds of the reader's data its prompt
--- carries, S7), style (the style as the prompt says it) and written (the
--- prompt writer wrote it), S9; shape, detail (the Shape and Detail it was
--- asked for; no detail for a model that takes none), screen ({ w, h }:
--- what Fit my screen fitted) and caps (catalogCaps: what an OpenRouter model
--- picked from the catalog takes), so that Regenerate can draw it as it was
--- made (B880); place (where in its book it belongs, placeOf); from (the
--- picture it was made from, by its file name), stack (what the pictures made
--- from one another have in common: the first one's file name, stackOf; B1083)
--- and changes (what the reader asked to have changed, oldest first: a picture
--- that was changed, B1082; its prompt and provenance are then the first
--- picture's), picked (a part of a page of the book it was changed from, by its
--- place there: PictureMenu.change) }.
function ImageGenerator.recordImage(filename, book_info, prompt, provenance, meta)
    meta = meta or {}
    local index = ImageGenerator.readIndex()
    local description = type(meta.description) == "string"
        and require("koassistant.request.scope_resolver").utf8Head(meta.description, 300) or nil
    local screen = type(meta.screen) == "table" and meta.screen or {}
    local screen_w, screen_h = tonumber(screen.w), tonumber(screen.h)
    -- (false is kept as false: promptWritten reads a record without it by the
    -- prompt's last line, which a plain prompt has too)
    local written
    if type(meta.written) == "boolean" then written = meta.written end
    local place = type(meta.place) == "table" and meta.place or {}
    local share = tonumber(place.share)
    index[filename] = {
        book_file = book_info and book_info.file or nil,
        book_title = book_info and book_info.file and book_info.title or nil,
        prompt = prompt,
        provenance = provenance,
        description = description,
        provider = meta.provider,
        -- a custom provider by the name it had when it drew (B845): its id
        -- says nothing, and the provider may be removed later
        provider_name = type(meta.provider_name) == "string" and meta.provider_name ~= "" and meta.provider_name or nil,
        model = meta.model,
        shape = type(meta.shape) == "string" and meta.shape or nil,
        detail = type(meta.detail) == "string" and meta.detail or nil,
        screen = screen_w and screen_h and screen_w > 0 and screen_h > 0 and { w = screen_w, h = screen_h } or nil,
        caps = type(meta.caps) == "table" and meta.caps or nil,
        kinds = meta.kinds,
        style = type(meta.style) == "string" and meta.style or nil,
        written = written,
        -- B486: the X-Ray entries the picture shows, by name (the entry drawn,
        -- or the ones the passage, the note and the reader's picks name)
        entries = type(meta.entries) == "table" and #meta.entries > 0 and meta.entries or nil,
        place = share and { share = share, page = tonumber(place.page),
            xpointer = type(place.xpointer) == "string" and place.xpointer ~= "" and place.xpointer or nil } or nil,
        from = type(meta.from) == "string" and meta.from or nil,
        stack = type(meta.stack) == "string" and meta.stack or nil,
        changes = type(meta.changes) == "table" and #meta.changes > 0 and meta.changes or nil,
        picked = type(meta.picked) == "string" and meta.picked or nil,
        created = os.time(),
    }
    writeIndex(index)
end

--- What the pictures made from one another have in common (B1083): the first
--- one's file name, which every later one's record keeps (`stack`), whether
--- that picture is still there or not. A picture nothing was made from is a
--- stack of its own.
--- @param name string the picture's file name
--- @param entry table|nil its index entry
function ImageGenerator.stackOf(name, entry)
    return type(entry) == "table" and type(entry.stack) == "string" and entry.stack or name
end

--- What a picture is of: its record's description, else what its file is
--- called.
function ImageGenerator.subjectOf(name, entry)
    local said = type(entry) == "table" and entry.description
    return type(said) == "string" and said:find("%S") and said or ImageGenerator.subjectFromName(name)
end

--- Where in its book a picture belongs (B881: the gallery's order, and the
--- line under a picture's title): where its passage begins, else the page the
--- reader is on when they ask for it. Of the open book alone.
--- @param ui table|nil KOReader's UI
--- @param file string|nil the picture's book
--- @param pos string|table|nil where the passage begins, as KOReader's
---   selection has it (a place in the text, or { page } in a PDF)
--- @return table|nil { share = how far into the book, 0 to 1; xpointer (a
---   reflowable book) or page (a book with pages of its own) }
function ImageGenerator.placeOf(ui, file, pos)
    local document = ui and ui.document
    if not (document and file and document.file == file) then return nil end
    local ContextExtractor = require("koassistant.request.context_extractor")
    local ok, place = pcall(function()
        local paged = document.info ~= nil and document.info.has_pages == true
        local xpointer, page
        if type(pos) == "string" and pos ~= "" and not paged then
            xpointer, page = pos, document:getPageFromXPointer(pos)
        elseif type(pos) == "table" then
            page = tonumber(pos.page)
        end
        page = page or ContextExtractor.currentPage(ui)
        if not page then return nil end
        return {
            share = math.floor(ContextExtractor.flowFraction(document, page) * 1e6 + 0.5) / 1e6,
            xpointer = not paged and (xpointer or ContextExtractor.pageXPointer(document, page)) or nil,
            page = paged and page or nil,
        }
    end)
    return ok and place or nil
end

-- What a picture's record says it is of, when that is a passage of its book, a
-- part of a page of it, or the reader's own words: the pictures with the same
-- one belong together. nil for an X-Ray entry's picture and for one that kept
-- no words
local function passageOf(rec)
    local text = rec.picked or rec.description
    if type(text) ~= "string" or text == "" then return nil end
    for _idx, name in ipairs(type(rec.entries) == "table" and rec.entries or {}) do
        if name == text then return nil end
    end
    return (rec.book_file or "") .. "\0" .. text
end

--- What the pictures of one stack have in common (B1083): the passage, or the
--- reader's own words, they were made from. For a picture that kept none, and
--- for an X-Ray entry's, the line it was made in: the file name of that line's
--- first picture (`stack` on the record), which for a picture made from no
--- other is its own. Pure.
--- @param name string the picture's file name
--- @param rec table|nil its record
function ImageGenerator.stackKey(name, rec)
    if type(rec) ~= "table" then return name end
    return passageOf(rec) or type(rec.stack) == "string" and rec.stack or name
end

--- How many tiles pictures are in the gallery: each stack once.
--- @param names table file names
--- @param index table|nil the images index (read when nil)
function ImageGenerator.stackCount(names, index)
    index = index or ImageGenerator.readIndex()
    local seen, count = {}, 0
    for _idx, name in ipairs(names) do
        local key = ImageGenerator.stackKey(name, index[name])
        if not seen[key] then seen[key], count = true, count + 1 end
    end
    return count
end

-- The pictures whose place was asked for this session (placeEarlier)
local place_asked = {}

--- Gives the pictures from before v0.27.0, which kept no place, one in their
--- book (B881): the page KOReader's reading statistics have the reader on when
--- the picture was made. The pictures of one passage all stand where the first
--- of them does: a later one may have been asked for from the gallery, with the
--- reader elsewhere. What is found is kept on the record; a picture the
--- statistics say nothing about is asked for once a session. Read on the
--- device alone, nothing is sent.
--- @param ui table|nil the reader's UI, when a book is open
--- @return table the images index
function ImageGenerator.placeEarlier(ui)
    local index = ImageGenerator.readIndex()
    local function hasPlace(rec) return type(rec.place) == "table" and tonumber(rec.place.share) ~= nil end
    local first, without = {}, {}
    for filename, rec in pairs(index) do
        if type(rec) == "table" and type(rec.book_file) == "string" and tonumber(rec.created) then
            local passage = passageOf(rec)
            if passage and (not first[passage] or tonumber(rec.created) < tonumber(first[passage].created)) then
                first[passage] = rec
            end
            if not hasPlace(rec) and not place_asked[filename] then
                place_asked[filename] = true
                without[#without + 1] = rec
            end
        end
    end
    if #without == 0 then return index end
    -- each one's place is the first of its passage's, else its own
    local asked = {}  -- [book] = { [record] = when it was made }
    for _idx, rec in ipairs(without) do
        local from = first[passageOf(rec) or false] or rec
        if not hasPlace(from) then
            asked[rec.book_file] = asked[rec.book_file] or {}
            asked[rec.book_file][from] = tonumber(from.created)
        end
    end
    local found = {}
    for file, times in pairs(asked) do
        local ok, shares = pcall(function()
            local ds = ImageGenerator.bookThere(file) and require("koassistant.storage.doc_settings").resolve(file, ui)
            return ds and require("koassistant.books.stats_reader").sharesAt(ds:readSetting("partial_md5_checksum"), times)
        end)
        for rec, share in pairs(ok and shares or {}) do
            found[rec] = { share = math.floor(share * 1e6 + 0.5) / 1e6 }
        end
    end
    local changed = 0
    for _idx, rec in ipairs(without) do
        local from = first[passageOf(rec) or false] or rec
        local place = hasPlace(from) and from.place or found[from]
        if place then
            rec.place = { share = place.share, page = place.page, xpointer = place.xpointer }
            changed = changed + 1
        end
    end
    logger.dbg("KOAssistant images: a place in the book for", changed, "of", #without, "earlier pictures")
    if changed > 0 then writeIndex(index) end
    return index
end

-- The frame around a passage or an X-Ray entry until v0.26.0, as recorded
-- prompts still have it: how it opens (restyleFramed), its label for the text
-- around the passage and its words for an entry (promptKinds: a prompt
-- recorded before S7 carries those kinds when it carries these)
local FRAME_OPENS = "Create an illustration of "
local FRAME_AROUND = "Surrounding text, for context only: "
local FRAME_ENTRY = " from a book, as described below."

-- What a picture was made from, in the words its record keeps: the passage
-- and the line that says what its prompt was written from (it names the X-Ray
-- entries the writer read). Before v0.24.0 the passage stands in the prompt
-- alone, between the frame's label and what follows it. Pure.
local PASSAGE_LABEL = "Passage to illustrate: "
local AFTER_PASSAGE = { "\n\nThe passage is from the book", "\n\n" .. FRAME_AROUND }

local function madeFrom(rec)
    local passage = rec.description
    if type(passage) ~= "string" then
        passage = type(rec.prompt) == "string" and rec.prompt or ""
        local _start, label_end = passage:find(PASSAGE_LABEL, 1, true)
        if label_end then passage = passage:sub(label_end + 1) end
        for _idx, follows in ipairs(AFTER_PASSAGE) do
            local at = passage:find(follows, 1, true)
            if at then passage = passage:sub(1, at - 1) end
        end
    end
    return passage .. "\n" .. (type(rec.provenance) == "string" and rec.provenance or "")
end

--- The pictures of one X-Ray entry (B486), newest first: the book's pictures
--- whose recorded entries name it. Matched by name, so a rename or a merge
--- (the old name stays among the entry's names) keeps them: the entry's own
--- name always, one of its other names only when no other entry is called
--- that. A picture with no entries on its record (made before v0.25.0, or
--- before the book's X-Ray knew who its passage names) counts when what it was
--- made from names the entry (`named`). Pictures gone from disk are left out.
--- @param book_file string
--- @param names table lowercased name -> true (the entry's name and aliases)
--- @param others table|nil lowercased name -> true (the other entries' names)
--- @param main string|nil the entry's own name, lowercased
--- @param index table|nil the images index (read when nil)
--- @param named function|nil (text) -> whether it names the entry (entryNames')
--- @return table { filename, ... }
function ImageGenerator.picturesOf(book_file, names, others, main, index, named)
    local out = {}
    if type(book_file) ~= "string" or type(names) ~= "table" then return out end
    index = index or ImageGenerator.readIndex()
    local lfs = require("libs/libkoreader-lfs")
    local dir = ImageGenerator.getImagesDir()
    local function shows(rec)
        if type(rec.entries) ~= "table" then return named ~= nil and named(madeFrom(rec)) end
        for _idx, n in ipairs(rec.entries) do
            local low = type(n) == "string" and n:lower()
            if low and names[low] and (low == main or not (others and others[low])) then return true end
        end
        return false
    end
    local hits = {}
    for filename, rec in pairs(index) do
        if type(rec) == "table" and rec.book_file == book_file and shows(rec)
                and lfs.attributes(dir .. "/" .. filename, "mode") == "file" then
            hits[#hits + 1] = { name = filename, created = tonumber(rec.created) or 0 }
        end
    end
    table.sort(hits, function(a, b) return ImageGenerator.madeBefore(b.name, b.created, a.name, a.created) end)
    for _idx, h in ipairs(hits) do out[#out + 1] = h.name end
    return out
end

--- What picturesOf takes for an entry of a parsed X-Ray: its own name and
--- other names, the other entries' names, its own name, and whether a text
--- names it (PromptWriter.namesEntry). Pure.
--- @return table names, table others, string|nil main, function named
function ImageGenerator.entryNames(data, item, category_key)
    local XrayParser = require("koassistant.xray.xray_parser")
    local names, others = {}, {}
    local main = XrayParser.getItemName(item, category_key)
    main = type(main) == "string" and main:lower() or nil
    if main then names[main] = true end
    for _idx, a in ipairs(XrayParser.otherNames(item)) do names[a:lower()] = true end
    for _idx, cat in ipairs(XrayParser.getCategories(data) or {}) do
        for _j, other in ipairs(cat.items or {}) do
            if other ~= item then
                local n = XrayParser.getItemName(other, cat.key)
                if type(n) == "string" and n ~= "" then others[n:lower()] = true end
            end
        end
    end
    return names, others, main, function(text)
        return require("koassistant.images.prompt_writer").namesEntry(text, data, item, category_key, others)
    end
end

--- Who and what a book's pictures show (B881: the gallery's People and
--- things): the entries of its X-Ray that have pictures, and each name on a
--- picture's record that no entry has (any more), which stands for itself.
--- People first, then the most pictures (count: as the gallery shows them, a
--- stack once). Each one's pictures are picturesOf's, so its set here is the
--- one behind its entry's own Pictures (N)….
--- @param book_file string
--- @param data table|nil the book's parsed X-Ray
--- @param index table|nil the images index (read when nil)
--- @return table { { name, person, files = { filename, ... newest first }, count,
---   entry = { book_file, names, others, main, named, title } }, ... }
---   (entry = what ImageBrowser.show opens a set with)
function ImageGenerator.shownIn(book_file, data, index)
    local PromptWriter = require("koassistant.images.prompt_writer")
    local rows, by = {}, {}
    local function row(name, item, category_key)
        local key = item or name:lower()
        if not by[key] then
            local entry = { book_file = book_file, title = name }
            if item then
                entry.title = require("koassistant.xray.xray_parser").getItemName(item, category_key)
                entry.names, entry.others, entry.main, entry.named = ImageGenerator.entryNames(data, item, category_key)
            else
                entry.names, entry.main = { [key] = true }, key
            end
            by[key] = { name = entry.title, person = item ~= nil and PromptWriter.isPerson(category_key), entry = entry }
            rows[#rows + 1] = by[key]
        end
        return by[key]
    end
    -- the book's records with the names each counts under: its own (whose each
    -- is, is looked up once), or, where it has none, the entries that what it
    -- was made from names (found once a picture, not once for each entry)
    local records, known = {}, {}
    index = index or ImageGenerator.readIndex()
    for filename, rec in pairs(index) do
        if type(rec) == "table" and rec.book_file == book_file then
            local names = {}
            if type(rec.entries) == "table" then
                for _idx, name in ipairs(rec.entries) do
                    if type(name) == "string" and name ~= "" then
                        if not known[name] then
                            known[name] = true
                            row(name, ImageGenerator.entryNamed(data, name))
                        end
                        names[#names + 1] = name
                    end
                end
            elseif data then
                local text = madeFrom(rec)
                for _idx, hit in ipairs(PromptWriter.namedIn(text, data)) do
                    local of = row(nil, hit.item, hit.key)
                    if of.entry.named(text) then names[#names + 1] = of.name end
                end
            end
            records[filename] = { book_file = book_file, created = rec.created, entries = names }
        end
    end
    local out = {}
    for _idx, of in ipairs(rows) do
        of.files = ImageGenerator.picturesOf(book_file, of.entry.names, of.entry.others, of.entry.main, records)
        of.count = ImageGenerator.stackCount(of.files, index)
        if of.count > 0 then out[#out + 1] = of end
    end
    table.sort(out, function(a, b)
        if a.person ~= b.person then return a.person end
        if a.count ~= b.count then return a.count > b.count end
        return a.name:lower() < b.name:lower()
    end)
    return out
end

-- ---------------------------------------------------------------------------
-- Kept looks (B883): how a person of a book's X-Ray looks in pictures, in the
-- reader's own words, put word for word into every prompt that draws that
-- person. Per book, in the book's own settings file (LOOKS_KEY): { [the
-- entry's name in lower case] = { name, text, at, time } }, `at` = how far
-- the book's X-Ray reached when the look was kept. Empty until the reader
-- keeps one; an X-Ray's update, rebuild, checkpoint or delete never touches
-- it. Read and written here alone.
-- ---------------------------------------------------------------------------

ImageGenerator.LOOKS_KEY = "koassistant_picture_looks"

local function looksSettings(file, ui)
    -- a book that is gone has no looks, and nothing is written beside a file
    -- that is not there (bookStyle's rule)
    if not ImageGenerator.bookThere(file) then return nil end
    return require("koassistant.storage.doc_settings").resolve(file, ui)
end

--- A book's kept looks, by the entry's name in lower case. A table of the
--- caller's own (its looks are the store's: read, never changed); empty when
--- the book has none.
function ImageGenerator.readLooks(file, ui)
    local out = {}
    -- (a picture is never lost to a book's settings that cannot be read:
    -- bookStyle's rule)
    local ok, all = pcall(function()
        local ds = looksSettings(file, ui)
        return ds and ds:readSetting(ImageGenerator.LOOKS_KEY)
    end)
    if not ok then
        logger.warn("KOAssistant: the book's kept looks could not be read:", all)
        return out
    end
    if type(all) ~= "table" then return out end
    local cleanLook = require("koassistant.images.prompt_writer").cleanLook
    for key, look in pairs(all) do
        if type(key) == "string" and type(look) == "table" and cleanLook(look.text) then out[key] = look end
    end
    return out
end

--- One entry's look among a book's looks, found by the entry's names as its
--- pictures are (picturesOf: a rename or a merge keeps it): under its own
--- name first, under one of its other names only when no other entry is
--- called that. Pure.
--- @param looks table readLooks' answer
--- @param names table lowercased name -> true (the entry's name and aliases)
--- @param others table|nil lowercased name -> true (the other entries' names)
--- @param main string|nil the entry's own name, lowercased
--- @return table|nil look, string|nil the name it is kept under
function ImageGenerator.findLook(looks, names, others, main)
    if type(looks) ~= "table" or type(names) ~= "table" then return nil end
    if main and looks[main] then return looks[main], main end
    local keys = {}
    for low in pairs(names) do
        if low ~= main and looks[low] and not (others and others[low]) then keys[#keys + 1] = low end
    end
    table.sort(keys)
    if keys[1] then return looks[keys[1]], keys[1] end
    return nil
end

--- The kept look of an entry of a parsed X-Ray ({ name, text, at, time }), nil
--- when it has none or is no person.
function ImageGenerator.lookOf(file, ui, data, item, category_key)
    if not require("koassistant.images.prompt_writer").isPerson(category_key) then return nil end
    local names, others, main = ImageGenerator.entryNames(data, item, category_key)
    return (ImageGenerator.findLook(ImageGenerator.readLooks(file, ui), names, others, main))
end

--- Keep a look for an entry, or remove the one it has (text nil or blank).
--- The look it had under one of its other names goes either way: a kept look
--- follows its entry's rename. at = how far the book's X-Ray reached (0 to 1).
--- @return boolean whether the book's settings were written
function ImageGenerator.keepLook(file, ui, data, item, category_key, text, at)
    local PromptWriter = require("koassistant.images.prompt_writer")
    local ds = looksSettings(file, ui)
    if not ds or not PromptWriter.isPerson(category_key) then return false end
    local names, others, main = ImageGenerator.entryNames(data, item, category_key)
    if not main then return false end
    local all = ImageGenerator.readLooks(file, ui)
    local _look, old = ImageGenerator.findLook(all, names, others, main)
    if old then all[old] = nil end
    text = PromptWriter.cleanLook(text)
    if text then
        at = tonumber(at)
        all[main] = {
            name = require("koassistant.xray.xray_parser").getItemName(item, category_key),
            text = text,
            at = at and at >= 0 and at <= 1 and at or nil,
            time = os.time(),
        }
    end
    if next(all) then
        ds:saveSetting(ImageGenerator.LOOKS_KEY, all)
    else
        ds:delSetting(ImageGenerator.LOOKS_KEY)
    end
    if ds.flush then ds:flush() end
    return true
end

--- An X-Ray's own entry by a name (never a carried row: that one is another
--- book's): the item and its category, nil when there is none. The entry
--- called that; where two are (a person and a place), the person. Failing
--- that, the one entry that has it among its other names (a picture recorded
--- under a name its entry has since changed). Pure.
function ImageGenerator.entryNamed(data, name)
    local low = type(name) == "string" and name ~= "" and name:lower() or nil
    if not low or type(data) ~= "table" then return nil end
    local XrayParser = require("koassistant.xray.xray_parser")
    local isPerson = require("koassistant.images.prompt_writer").isPerson
    local found, found_key, by_alias, alias_key, alias_hits = nil, nil, nil, nil, 0
    for _idx, cat in ipairs(XrayParser.getCategories(data) or {}) do
        for _j, item in ipairs(cat.items or {}) do
            if type(item) == "table" and not item._carried then
                local n = XrayParser.getItemName(item, cat.key)
                if type(n) == "string" and n:lower() == low then
                    if isPerson(cat.key) then return item, cat.key end
                    if not found then found, found_key = item, cat.key end
                else
                    for _k, a in ipairs(XrayParser.otherNames(item)) do
                        if a:lower() == low then
                            alias_hits = alias_hits + 1
                            by_alias, alias_key = item, cat.key
                            break
                        end
                    end
                end
            end
        end
    end
    if found then return found, found_key end
    if alias_hits == 1 then return by_alias, alias_key end
    return nil
end

--- The kept looks a run's material carries: of the entry to draw and of the
--- entries the prompt writer reads, for the people among them that are this
--- book's own entries (a carried entry is another book's). Each once, in the
--- order given. Pure but for reading the book's looks.
--- @param data table the X-Ray the entries come from (pictureXray's)
--- @param entry table|nil the entry to draw (PromptWriter.entryMaterial)
--- @param entries table|nil the entries the writer reads
--- @return table { { name, text }, ... }
function ImageGenerator.looksFor(file, ui, data, entry, entries)
    local out = {}
    local list = {}
    if type(entry) == "table" then list[#list + 1] = entry end
    for _idx, e in ipairs(type(entries) == "table" and entries or {}) do list[#list + 1] = e end
    if #list == 0 or type(data) ~= "table" then return out end
    local looks
    local seen = {}
    for _idx, e in ipairs(list) do
        if type(e) == "table" and e.type == "person" and not e.carried and type(e.name) == "string"
                and not seen[e.name:lower()] then
            seen[e.name:lower()] = true
            local item, category_key = ImageGenerator.entryNamed(data, e.name)
            if item then
                looks = looks or ImageGenerator.readLooks(file, ui)
                if not next(looks) then return out end
                local names, others, main = ImageGenerator.entryNames(data, item, category_key)
                local look = ImageGenerator.findLook(looks, names, others, main)
                if look then out[#out + 1] = { name = e.name, text = look.text } end
            end
        end
    end
    return out
end

--- The kinds of the reader's data a recorded prompt carries (S7): what its
--- run recorded. Before S7: the frame's text around when the prompt has its
--- label (all a released version's prompt could carry), an X-Ray entry's
--- frame as book text, and a prompt the writer wrote (it has a provenance
--- line; builds between S5 and S7, never released) as both, whatever it
--- used: the record cannot tell. Pure.
function ImageGenerator.promptKinds(entry)
    if type(entry) ~= "table" then return {} end
    if type(entry.kinds) == "table" then
        local out = {}
        for _idx, kind in ipairs(entry.kinds) do
            if type(kind) == "string" then out[#out + 1] = kind end
        end
        return out
    end
    local prompt = type(entry.prompt) == "string" and entry.prompt or ""
    local written = type(entry.provenance) == "string" and entry.provenance ~= ""
    local out = {}
    if written or prompt:find(FRAME_AROUND, 1, true) then out[#out + 1] = "nearby_text" end
    if written or prompt:find(FRAME_ENTRY, 1, true) then out[#out + 1] = "book_text" end
    return out
end

--- The kinds of the reader's data a run's prompt carries, recorded with the
--- picture so drawing it again can judge them (S7): the text around when it
--- went (spec.around); the X-Ray's stamped kinds when a description went
--- (spec.stored = the X-Ray's cache entry, when allowed: the entry to draw
--- (spec.entry), or the passage's entries (spec.entries, a count) in a
--- written prompt (spec.written)); the book's text when what was looked up in
--- it went to the prompt writer (spec.found); and the kinds of what the reader attached
--- (spec.attached, attachments.lua's entries: only a written prompt has
--- anything of it), and what an X-Ray entry's text was made from where that
--- stood in the passage's place (spec.passage, a list). Pure.
function ImageGenerator.kindsSent(spec)
    local out, listed = {}, {}
    local function add(kind)
        if not listed[kind] then
            listed[kind] = true
            out[#out + 1] = kind
        end
    end
    if spec.around then add("nearby_text") end
    if spec.found then add("book_text") end
    for _idx, kind in ipairs(spec.passage or {}) do add(kind) end
    if spec.stored and (spec.entry or (spec.written and (spec.entries or 0) > 0)) then
        local stamped = require("koassistant.request.privacy_gates").stampedKinds(spec.stored)
        for _idx, kind in ipairs({ "book_text", "highlights", "annotations" }) do
            if stamped[kind] then add(kind) end
        end
    end
    if spec.attached then
        for _idx, kind in ipairs(require("koassistant.request.attachments").kindsOf(spec.attached)) do add(kind) end
    end
    return out
end

--- Whether one picture was made before another, for every list of them: by
--- its time, and within one second by its file name (which begins with the
--- date), where the second picture of a subject is the one saveImage numbered
--- (" (2)": letter by letter it would stand before the first). Pure.
--- @param name string a file name in the images folder
--- @param time number when that picture was made, in seconds
--- @param other_name string
--- @param other_time number
--- @return boolean
function ImageGenerator.madeBefore(name, time, other_name, other_time)
    if time ~= other_time then return time < other_time end
    local function parts(file)
        local base = file:gsub("%.%w+$", "")
        local first, number = base:match("^(.*) %((%d+)%)$")
        return first or base, tonumber(number) or 1
    end
    local base, number = parts(name)
    local other_base, other_number = parts(other_name)
    if base ~= other_base then return base < other_base end
    if number ~= other_number then return number < other_number end
    return name < other_name
end

--- A picture's subject from its file name (the text after the date, without
--- the extension and a " (2)" counter): the label under a thumbnail, and the
--- subject of a picture recorded before S7. Pure.
function ImageGenerator.subjectFromName(name)
    local s = (type(name) == "string" and name or ""):gsub("%.%w+$", "")
    s = s:gsub("^%d%d%d%d%-%d%d%-%d%d %d%d%.%d%d%.%d%d ?", ""):gsub(" %(%d+%)$", "")
    return s
end

-- ---------------------------------------------------------------------------
-- Thumbnails (S7, B062): one small JPEG per image in thumbnails/, cut once,
-- so the gallery's grid never decodes the full pictures
-- ---------------------------------------------------------------------------

--- An image's thumbnail file: the whole image name plus .jpg (two images that
--- differ only by extension never share one).
function ImageGenerator.thumbnailPath(name)
    return ImageGenerator.getImagesDir() .. "/" .. THUMB_DIRNAME .. "/" .. name .. ".jpg"
end

--- A thumbnail's size: the image fitted into a box a third of the screen's
--- shorter side wide and a third of its longer side high, never enlarged. Pure.
function ImageGenerator.thumbnailSize(img_w, img_h, screen_w, screen_h)
    local box_w = math.floor(math.min(screen_w, screen_h) / 3)
    local box_h = math.floor(math.max(screen_w, screen_h) / 3)
    local scale = math.min(box_w / img_w, box_h / img_h, 1)
    return math.max(1, math.floor(img_w * scale + 0.5)), math.max(1, math.floor(img_h * scale + 0.5))
end

--- Write an image's thumbnail: cut from bb when the caller has the picture
--- decoded (bb is kept), else decoded from the file. true when written.
function ImageGenerator.makeThumbnail(name, bb)
    local ok, written = pcall(function()
        local lfs = require("libs/libkoreader-lfs")
        local RenderImage = require("ui/renderimage")
        local Screen = require("device").screen
        local src = bb or RenderImage:renderImageFile(ImageGenerator.getImagesDir() .. "/" .. name, false)
        if not src then return false end
        local w, h = ImageGenerator.thumbnailSize(src:getWidth(), src:getHeight(), Screen:getWidth(), Screen:getHeight())
        -- scaleBlitBuffer scales to exactly w x h (the fit is ours) and hands
        -- back the source itself when it is that size already
        local thumb = RenderImage:scaleBlitBuffer(src, w, h, false)
        local dir = ImageGenerator.getImagesDir() .. "/" .. THUMB_DIRNAME
        if not lfs.attributes(dir, "mode") then lfs.mkdir(dir) end
        local path = ImageGenerator.thumbnailPath(name)
        local done
        if thumb.writeToFile then
            done = thumb:writeToFile(path, "jpg", 85)
        else
            -- an older frontend without writeToFile: a PNG under the same
            -- name (the decoders read the bytes, not the extension)
            done = pcall(thumb.writePNG, thumb, path)
        end
        if thumb ~= src then thumb:free() end
        if not bb then src:free() end
        -- the JPEG writer drops the encoder's own failure (a full disk, no
        -- folder): the file is the proof, and an empty one goes
        if done and (lfs.attributes(path, "size") or 0) > 0 then return true end
        os.remove(path)
        return false
    end)
    if not ok then
        logger.warn("KOAssistant: thumbnail failed:", written)
        return false
    end
    return written
end

--- Delete pictures with their thumbnails and index entries (one index write).
--- @param names table array of image file names
function ImageGenerator.deleteImages(names)
    local dir = ImageGenerator.getImagesDir()
    local BackgroundTasks = require("koassistant.ui.background_tasks")
    for _idx, name in ipairs(names) do
        os.remove(dir .. "/" .. name)
        os.remove(ImageGenerator.thumbnailPath(name))
        -- a picture made in the background and not opened yet is no longer
        -- waiting to be
        BackgroundTasks.opened("picture", name)
    end
    ImageGenerator.removeIndexEntries(names)
end

--- Remove the thumbnails whose picture is gone (deleted outside the gallery).
function ImageGenerator.sweepThumbnails()
    local lfs = require("libs/libkoreader-lfs")
    local dir = ImageGenerator.getImagesDir()
    local tdir = dir .. "/" .. THUMB_DIRNAME
    if lfs.attributes(tdir, "mode") ~= "directory" then return end
    local gone = {}
    for entry in lfs.dir(tdir) do
        local image = entry:match("^(.+)%.jpg$")
        if image and lfs.attributes(dir .. "/" .. image, "mode") ~= "file" then
            gone[#gone + 1] = tdir .. "/" .. entry
        end
    end
    for _idx, path in ipairs(gone) do os.remove(path) end
end

--- What an image's caption and the gallery's hold view show: what the reader
--- asked to have changed, for a picture that was changed (`changes`, oldest
--- first; what follows is then the first picture's); the provenance line
--- (D13; each round's words once, tidyProvenance); the prompt sent.
function ImageGenerator.promptShown(prompt, provenance, changes)
    local parts = {}
    if type(changes) == "table" and #changes > 0 then
        local lines = { #changes == 1 and _("What you asked to have changed:")
            or _("What you asked to have changed, one after another:") }
        for i, words in ipairs(changes) do
            lines[#lines + 1] = (#changes > 1 and (i .. ". ") or "") .. tostring(words)
        end
        parts[1] = table.concat(lines, "\n")
        if type(prompt) == "string" and prompt ~= "" then parts[2] = _("The first picture's prompt:") end
    end
    if type(provenance) == "string" and provenance ~= "" then
        parts[#parts + 1] = ImageGenerator.tidyProvenance(provenance)
    elseif #parts == 0 then
        return prompt
    end
    -- (a changed part of a page has no prompt before the reader's words)
    if type(prompt) == "string" and prompt ~= "" then parts[#parts + 1] = prompt end
    return table.concat(parts, "\n\n")
end

--- Drop index entries for deleted images.
--- @param filenames table array of image basenames
function ImageGenerator.removeIndexEntries(filenames)
    local index = ImageGenerator.readIndex()
    local changed = false
    for _idx, name in ipairs(filenames) do
        if index[name] ~= nil then
            index[name] = nil
            changed = true
        end
    end
    if changed then writeIndex(index) end
end

--- Map of book_file → { count, modified, book_title } for books with images.
--- Joins the index against the directory; stale entries (image file removed
--- outside the gallery) are pruned in passing. Pictures made outside a book
--- are kept and not counted.
function ImageGenerator.booksWithImages()
    local lfs = require("libs/libkoreader-lfs")
    local dir = ImageGenerator.getImagesDir()
    -- Cheap stat guard: this runs from every View Artifacts surface incl.
    -- file-browser long-press rows and the QS panel — skip the settings-file
    -- read while no index exists
    if not lfs.attributes(dir .. "/" .. INDEX_FILENAME, "mode") then
        return {}
    end
    local index = ImageGenerator.readIndex()
    local books, stacks = {}, {}
    local stale = false
    for filename, entry in pairs(index) do
        local valid = type(entry) == "table"
            and lfs.attributes(dir .. "/" .. filename, "mode") == "file"
        if valid and type(entry.book_file) == "string" then
            local b = books[entry.book_file]
            if not b then
                b = { count = 0, modified = 0 }
                books[entry.book_file], stacks[b] = b, {}
            end
            -- (as the gallery shows them: a stack is one)
            local key = ImageGenerator.stackKey(filename, entry)
            if not stacks[b][key] then stacks[b][key], b.count = true, b.count + 1 end
            if (entry.created or 0) > b.modified then b.modified = entry.created end
            if type(entry.book_title) == "string" and entry.book_title ~= "" then
                b.book_title = entry.book_title
            end
        elseif not valid then
            index[filename] = nil
            stale = true
        end
    end
    if stale then writeIndex(index) end
    return books
end

--- Keep book associations valid across file-manager operations (called from
--- the DocSettings.updateLocation patch in main.lua). Move rewrites
--- book_file; delete drops the association (images are kept, with their
--- prompts, as pictures without a book); copy leaves images with the
--- original book. `folder`: old_path and new_path are a folder's, moved or
--- renamed (B507), and every picture of a book inside it follows.
function ImageGenerator.updateIndexForMove(old_path, new_path, copy, folder)
    if copy then return end
    -- Cheap stat guard: this runs on EVERY file-manager move/delete
    local lfs = require("libs/libkoreader-lfs")
    if not lfs.attributes(ImageGenerator.getImagesDir() .. "/" .. INDEX_FILENAME, "mode") then
        return
    end
    local movedPath = folder and require("koassistant.storage.doc_settings").movedPath
    local index = ImageGenerator.readIndex()
    local changed = false
    for filename, entry in pairs(index) do
        if movedPath then
            local moved = type(entry) == "table" and movedPath(entry.book_file, old_path, new_path)
            if moved then
                entry.book_file = moved
                changed = true
            end
        elseif type(entry) == "table" and entry.book_file == old_path then
            if new_path then
                entry.book_file = new_path
            else
                entry.book_file = nil
                entry.book_title = nil
            end
            changed = true
        end
    end
    if changed then writeIndex(index) end
end

--- Filesystem-safe fragment from the prompt (FAT-safe: device storage).
local function sanitizeForFilename(s)
    s = s:gsub("[%c/\\:*?\"<>|%.]", " "):gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
    if #s > 40 then
        -- Byte-truncate, then drop a possibly split trailing UTF-8 sequence
        s = require("util").fixUtf8(s:sub(1, 40), ""):match("^%s*(.-)%s*$") or ""
    end
    return s
end

--- Save a picture beside the others: the file named by date and subject with
--- the extension its bytes call for, its index entry (recordImage: the book,
--- the prompt sent, the provenance, meta), and its thumbnail cut from one
--- decode. Images are KEPT (maintainer decision 2026-07-16); the gallery
--- handles deletion. Returns the path and the decoded picture (for the
--- viewer; nil when it did not decode), or nil when the file could not be
--- written.
function ImageGenerator.saveImage(image_data, description, book_info, full_prompt, provenance, meta)
    local lfs = require("libs/libkoreader-lfs")
    local dir = ImageGenerator.getImagesDir()
    if not lfs.attributes(dir, "mode") then
        lfs.mkdir(dir)
    end
    local snippet = description and sanitizeForFilename(description) or ""
    if snippet == "" then snippet = "image" end
    local base = string.format("%s/%s %s", dir, os.date("%Y-%m-%d %H.%M.%S"), snippet)
    local ext = ImageGenerator.imageExtension(image_data)
    local path = base .. "." .. ext
    local n = 1
    while lfs.attributes(path, "mode") do
        n = n + 1
        path = string.format("%s (%d).%s", base, n, ext)
    end
    local f = io.open(path, "wb")
    if not f then return nil end
    f:write(image_data)
    f:close()
    local name = path:match("([^/]+)$")
    meta = meta or {}
    meta.description = meta.description or description
    ImageGenerator.recordImage(name, book_info, full_prompt or description, provenance, meta)
    local okd, bb = pcall(function()
        return require("ui/renderimage"):renderImageData(image_data, #image_data, false)
    end)
    if not (okd and bb) then return path end
    ImageGenerator.makeThumbnail(name, bb)
    return path, bb
end

--- Save the generated image (saveImage) and show it on the whole screen, among
--- its versions or its book's others (ImageBrowser.showNew). `image_data` is the raw
--- PNG/JPEG/WebP binary string.
--- `book_info` = optional { file, title } → recorded in the images index.
--- full_prompt (optional): the exact prompt sent to the API (context-framed);
--- recorded in the index so the gallery's "Show full prompt" shows the truth.
--- `description` stays the raw selection — it drives filename + viewer title.
--- provenance = the prompt writer's line, recorded and shown before the prompt.
--- meta = { provider, model, kinds } for the index (S7).
--- task = the run's background task (koassistant/ui/background_tasks.lua)
--- when its window was sent away: the reader is in the book, so the picture
--- is saved and the task tells them (a question, or a notice), and it opens
--- when they ask for it.
local function showImage(image_data, description, on_close, book_info, full_prompt, provenance, meta, on_saved, task)
    local path, bb = ImageGenerator.saveImage(image_data, description, book_info, full_prompt, provenance, meta)
    if not path then
        local message = _("Failed to save generated image to disk.")
        if task then
            message = task:failureText(message)
            task:leave()
        end
        showNotice(message, task ~= nil)
        return
    end
    -- the new picture is on disk: what waited for that, never before (the
    -- words of a change are kept until then)
    if on_saved then
        local ok_s, err_s = pcall(on_saved, path)
        if not ok_s then logger.warn("KOAssistant: after saving an image:", err_s) end
    end

    -- the picture decoded once for its thumbnail is the one shown (the view
    -- frees it); its file when it did not decode here
    local name = path:match("([^/]+)$")
    local function view()
        require("koassistant.images.image_browser").showNew(name, on_close, bb)
    end
    if task then
        -- Nothing decoded is held while the picture waits to be opened (it
        -- may wait for as long as the reader reads on): the viewer opens the
        -- file
        if bb then bb:free() end
        bb = nil
        task:ready({
            key = name,
            view = function()
                -- a button's callback is outside the run's guard
                local ok_v, err_v = pcall(view)
                if not ok_v then
                    logger.err("KOAssistant: showing a generated image:", err_v)
                    showNotice(T(_("Image saved to:\n%1"), path))
                end
            end,
            -- not opened now: what follows a viewer's close follows this too
            -- (the gallery shows the new picture)
            kept = on_close,
        })
        return
    end
    view()
end

-- ---------------------------------------------------------------------------
-- Replicate: a prediction followed to its end, its picture's address
-- ---------------------------------------------------------------------------

local REPLICATE_FINAL = { succeeded = true, failed = true, canceled = true }

--- Whether a Replicate picture's link may be fetched: https and a plain
--- address (httpOrigin), on whatever host. The host cannot be named in
--- advance: on 2026-12-06 the same model answered from replicate.delivery
--- and minutes later from a presigned Cloudflare R2 link whose query is its
--- signature. The download never carries the key, as for any provider's
--- answered link. Pure.
function ImageGenerator.replicateOutputLink(url)
    local origin, origin_key = httpOrigin(url)
    return origin ~= nil and origin_key:sub(1, 8) == "https://"
end

--- Whether a model id can go into Replicate's address: owner/name, each a
--- run of letters, digits, dots, dashes and underscores that starts with a
--- letter or a digit (a typed id is sent only so). Pure.
function ImageGenerator.replicateModelId(id)
    return type(id) == "string" and id:match("^[%w][%w%._%-]*/[%w][%w%._%-]*$") ~= nil
end

--- Follow a Replicate prediction to its end, in the fetch child: the answer
--- that started it (code, body), then, while it is starting or processing, a
--- look at it (get(id) -> code, body) every few seconds until it succeeded,
--- failed or was canceled, or until REPLICATE_LIMIT seconds from `started`.
--- A look that fails for a lost connection, a throttle or a server's fault is
--- tried again; another refusal (the key, a prediction gone) ends it. Returns
--- 200 and the prediction as it last stood (parseResponse words a final one
--- and one that was not ready in time), or the refusal as it came: the
--- parent's flow is the same for every provider. opts = { started, now,
--- sleep } (the clock and the pause, so a test can run it).
function ImageGenerator.followPrediction(code, body, get, opts)
    code = tonumber(code)
    if not code or code < 200 or code >= 300 then return code, body end
    local failed_code, failed_body
    while true do
        local ok, p = pcall(json.decode, type(body) == "string" and body or "")
        local status = ok and type(p) == "table" and str(p.status) or nil
        local id = status and str(p.id)
        if REPLICATE_FINAL[status] or not (status == "starting" or status == "processing")
                or not (id and id:match("^[%w_%-]+$")) then
            return 200, body
        end
        if opts.now() - opts.started + REPLICATE_POLL > REPLICATE_LIMIT then
            -- the last look failed: that is what to say, not "not ready"
            if failed_code ~= nil or failed_body ~= nil then return failed_code, failed_body end
            return 200, body
        end
        opts.sleep(REPLICATE_POLL)
        local c, b = get(id)
        c = tonumber(c)
        if c and c >= 200 and c < 300 then
            body, failed_code, failed_body = b, nil, nil
        elseif c and c ~= 429 and c < 500 then
            return c, b
        else
            failed_code, failed_body = c, b
        end
    end
end

--- What a failed Replicate request most likely means, said under its own
--- sentence, for the statuses seen on 2026-12-06: the key (401), the
--- model's address (404), and Replicate's 500, which is also its answer to
--- a value a model does not take (an aspect_ratio outside the model's
--- list). "" for any other status. Pure.
function ImageGenerator.replicateHint(code)
    code = tonumber(code)
    local hint
    if code == 401 then
        hint = T(_("Replicate did not accept the API token. Check it in %1."),
            settingPath("api_keys", require("koassistant.request.model_lists").providerName("replicate")))
    elseif code == 404 then
        hint = _("Replicate has nothing at this model's address. Check the model ID (owner/name).")
    elseif code == 500 then
        hint = _("Replicate also answers 500 when a model does not take a value it was sent. For a model ID you typed, set Shape to Let the model choose: no aspect ratio is sent then.")
    end
    return hint and ("\n\n" .. hint) or ""
end

-- ---------------------------------------------------------------------------
-- Background subprocess fetches (transport shared with base.lua)
-- ---------------------------------------------------------------------------

--- Build a background function for ffiutil.runInSubProcess that runs `fetch`
--- (returning status_code, body) and writes "OK:<body>" / "ERR:<message>" to
--- the pipe; with mark_refusals (the image request), a refusal by the
--- provider's safety check is "REFUSED:<message>" (the picture it made, B844)
--- or "REFUSED_PROMPT:<message>" (the prompt itself, B880). Transport lives in
--- BaseHandler.fetchInSubprocess (macOS raw-SSL + standard paths); writes go
--- through the looped BaseHandler.writeAllToFD.
local function makePipeFetchFn(fetch, err_prefix, mark_refusals)
    return function(pid, child_write_fd)
        if not pid or not child_write_fd then return end
        local ok, err = pcall(function()
            local code, body = fetch()
            if code ~= 200 then
                -- a refusal arrives as JSON with error.message (an OpenAI
                -- moderation refusal is a 400): show the message, not the body (B459)
                local message, refused = ImageGenerator.errorMessage(code, body)
                local mark = "ERR:"
                if mark_refusals and refused then
                    mark = refused == "prompt" and "REFUSED_PROMPT:" or "REFUSED:"
                end
                BaseHandler.writeAllToFD(child_write_fd, mark .. message)
            else
                BaseHandler.writeAllToFD(child_write_fd, "OK:" .. (body or ""))
            end
        end)
        if not ok then
            BaseHandler.writeAllToFD(child_write_fd, "ERR:" .. err_prefix .. tostring(err))
        end
        ffi.C.close(child_write_fd)
        pcall(function() ffi.C._exit(0) end)
    end
end

--- POST the image-generation request; pipe carries "OK:<json>", "ERR:<msg>",
--- "REFUSED:<msg>" or "REFUSED_PROMPT:<msg>".
--- @param api_key string|nil: nil for a server that takes none
--- @param endpoint table: the provider's endpoint (key_header; open for a
---   server asked at the reader's word, whose key follows no redirect)
--- @param extra_headers table|nil: the request's own headers (buildRequest)
--- @param resend function|nil: resend(status, answer, round) -> the body to
---   send again as a string, or nil (a custom server that refused a field of
---   the request: B845); runs in the child, twice at most
--- @param fill function|nil: fill(body) -> the body that goes out, or nil and
---   why there is none (the picture a change is about: picture_change.lua);
---   runs in the child, so the app never holds the encoded picture
--- Replicate's answer is a prediction that may still be running: the child
--- follows it to its end (followPrediction) and pipes the final one.
local function makeBackgroundFn(url, api_key, request_body_str, endpoint, extra_headers, resend, fill)
    -- Pre-resolve DNS in parent (needed on macOS after fork)
    local resolved_ip = BaseHandler.resolveForSubprocess(url)

    local function headersFor(body_str)
        local headers = {
            ["Content-Type"]   = "application/json",
            ["Content-Length"] = tostring(#body_str),
        }
        if api_key then
            local name = (endpoint and endpoint.key_header) or "Authorization"
            headers[name] = (name == "Authorization") and ("Bearer " .. api_key) or api_key
        end
        for name, value in pairs(extra_headers or {}) do headers[name] = value end
        return headers
    end
    -- An open provider's key (a custom server, another provider of the
    -- reader's) and Replicate's token follow no redirect: on a GET
    -- (Replicate's looks below) LuaSocket would carry the header along
    local redirect
    if endpoint and (endpoint.open or endpoint.is_replicate) then redirect = false end

    return makePipeFetchFn(function()
        local body_str = request_body_str
        local code, body
        local started = os.time()
        for round = 0, 2 do
            local sent, no_body = body_str, nil
            if fill then sent, no_body = fill(body_str) end
            if not sent then return nil, no_body end
            code, body = BaseHandler.fetchInSubprocess(url, {
                method = "POST",
                headers = headersFor(sent),
                body = sent,
                resolved_ip = resolved_ip,
                redirect = redirect,
                -- OpenAI: "complex prompts may take up to 2 minutes"
                timeout = 180,
            })
            local again = resend and code and code ~= 200 and resend(code, body, round) or nil
            if not again then break end
            body_str = again
        end
        if endpoint and endpoint.is_replicate then
            -- The same host as the request, so the address resolved for it
            -- serves the looks too; they carry the key and nothing else
            code, body = ImageGenerator.followPrediction(code, body, function(id)
                return BaseHandler.fetchInSubprocess(endpoint.predictions .. "/" .. id, {
                    headers = { Authorization = "Bearer " .. tostring(api_key) },
                    resolved_ip = resolved_ip,
                    redirect = false,
                    timeout = 30,
                })
            end, { started = started, now = os.time, sleep = ffiutil.sleep })
        end
        return code, body
    end, "Subprocess error: ", true)
end

--- GET binary content from a URL; pipe carries "OK:<binary>" or "ERR:<msg>".
--- api_key: a custom server's own link is fetched with its key, and then
--- follows no redirect (PR #130).
local function makeDownloadFn(image_url, api_key)
    local resolved_ip = BaseHandler.resolveForSubprocess(image_url)
    local redirect
    if api_key then redirect = false end

    return makePipeFetchFn(function()
        return BaseHandler.fetchInSubprocess(image_url, {
            headers = api_key and { Authorization = "Bearer " .. api_key } or nil,
            redirect = redirect,
            resolved_ip = resolved_ip,
            timeout = 60,
        })
    end, "Download subprocess error: ")
end

-- ---------------------------------------------------------------------------
-- Poll helper: read subprocess pipe until EOF, then reap the child
-- ---------------------------------------------------------------------------

--- Non-blocking polling via ffiutil.getNonBlockingReadSize (portable — raw
--- O_NONBLOCK constants differ between Linux and macOS).
local function pollSubprocess(pid, parent_read_fd, on_done)
    local UIManager = require("ui/uimanager")
    local time = require("ui/time")
    local chunksize = 1024 * 64
    local buf = ffi.new("char[?]", chunksize)
    -- The reads below take the buffer itself: a pointer cast from it keeps
    -- nothing alive, and the poll runs long after this function returned,
    -- when the buffer's own variable is gone and LuaJIT may have freed it
    -- (the child's bytes then land in memory that is in use: B769)
    local response_parts = {}
    local poll_task
    local first_at -- when the answer started coming through the pipe

    local function finish()
        ffi.C.close(parent_read_fd)
        local size = 0
        for _idx, part in ipairs(response_parts) do size = size + #part end
        logger.dbg("KOAssistant: image subprocess answer:", size, "bytes, through the pipe in",
            first_at and time.to_ms(time.now() - first_at) or 0, "ms")
        -- Reap the child so it doesn't linger as a zombie (EOF can arrive a
        -- moment before the process is collectable)
        if not ffiutil.isSubProcessDone(pid) then
            local collect
            collect = function()
                if not ffiutil.isSubProcessDone(pid) then
                    UIManager:scheduleIn(1, collect)
                end
            end
            UIManager:scheduleIn(1, collect)
        end
        on_done(table.concat(response_parts))
    end

    poll_task = function()
        while true do
            local readsize = ffiutil.getNonBlockingReadSize(parent_read_fd) or 0
            if readsize > 0 then
                local bytes = tonumber(ffi.C.read(parent_read_fd, buf, chunksize))
                if bytes and bytes > 0 then
                    first_at = first_at or time.now()
                    table.insert(response_parts, ffi.string(buf, bytes))
                else
                    finish()  -- 0 = EOF, negative = read error
                    return
                end
            elseif ffiutil.isSubProcessDone(pid) then
                -- Child exited (and is now reaped); its pipe end is closed, so
                -- blocking reads drain the remainder and then return 0
                while true do
                    local bytes = tonumber(ffi.C.read(parent_read_fd, buf, chunksize))
                    if bytes and bytes > 0 then
                        table.insert(response_parts, ffi.string(buf, bytes))
                    else
                        break
                    end
                end
                finish()
                return
            else
                -- Once the answer is flowing, drain it quickly: the child
                -- holds it whole and waits on a full pipe (64 KB) until we
                -- read. A picture's answer runs to megabytes, and on a
                -- one-core reader each poll moved one pipe-full: half a
                -- minute for 10 MB.
                UIManager:scheduleIn(#response_parts > 0 and 0.01 or 0.15, poll_task)
                return
            end
        end
    end

    UIManager:scheduleIn(0.15, poll_task)
    return poll_task
end

-- ---------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------

-- A plain prompt, the one that goes when no prompt writer writes it, is a
-- description of the picture in paragraphs, never an instruction (B1007): the
-- style's sentence, the reader's note, what to draw, what belongs to it, the
-- book; under a passage and an X-Ray entry the no-text line, as a statement.
-- An image model that is no language model draws an instruction's words: on
-- such a model (2026-12-22, three pictures each) "Create an illustration of
-- the passage below ... do not render any text" lettered one in three, and a
-- style offered as a choice ("Only if they do not, make it ...") was drawn in
-- none. Every wording here was measured on that small model and on seven
-- larger ones: docs/research/2026-12-22/words_fix.
local function paragraphs(list)
    local out = {}
    for _idx, text in ipairs(list) do
        if type(text) == "string" and text:find("%S") then out[#out + 1] = text end
    end
    return table.concat(out, "\n\n")
end

--- The book a picture's request may name, by the Book info level (None sends
--- neither, Title the title alone, as in chat: data_access_picture.md P7) and
--- the identity's own switch. A file name standing in for a missing title is
--- no title: it says nothing of a time or a place, and a picture model draws
--- what it reads.
--- @return table|nil { title, author }
function ImageGenerator.namedBook(opts, features)
    local meta = (features.image_gen_frame_identity ~= false) and opts.book_metadata or nil
    if opts.book_info_level == "none" or not meta or meta.title_from_filename
            or type(meta.title) ~= "string" or meta.title == "" then
        return nil
    end
    local with_author = opts.book_info_level ~= "title" and type(meta.author) == "string" and meta.author ~= ""
    return { title = meta.title, author = with_author and meta.author or nil }
end

-- The book in a plain prompt. Without quotation marks: they ask an image model
-- for lettering.
local function bookLine(opts, features)
    local book = ImageGenerator.namedBook(opts, features)
    if not book then return "" end
    return "In the time and place of " .. book.title .. (book.author and " by " .. book.author or "") .. "."
end

-- The reader's note on one line, "" for none
local function noteLine(opts)
    if type(opts.note) ~= "string" then return "" end
    return (opts.note:gsub("%s+", " "):match("^%s*(.-)%s*$"))
end

local function styleLine(features, no_look)
    local PromptWriter = require("koassistant.images.prompt_writer")
    return PromptWriter.styleSentence((PromptWriter.styleText(features, no_look)))
end

-- The text around a passage, for who and what it speaks of. Under the bare
-- "Before this moment: ..." two or three large models of seven drew what it
-- tells; under this header none of three did
local AROUND_HEADER = "For context, not part of the picture:"

--- The prompt for a passage as it is (the prompt writer off, or its
--- fallback). Exported so the action's page and the settings screen
--- render the SAME template through the same code: no display copy to drift.
--- opts: { book_metadata = {title, author}, window = {prev, next},
---        after_limit = ScopeResolver.limitAfter's value (Context Direction and
---        the spoiler clamp, B461), book_info_level = "none"|"title"|"basic"|"full"
---        (nil = basic), note }.
--- features gates the parts: image_gen_frame_identity (the book) and
--- image_gen_frame_context (the text around), both on by default.
--- `description` stays the raw selection (filename + viewer title); English
--- around it on purpose: model-facing, like the quiz/nudge templates.
function ImageGenerator.buildPrompt(description, opts, features)
    opts, features = opts or {}, features or {}
    local ScopeResolver = require("koassistant.request.scope_resolver")
    local w = (features.image_gen_frame_context ~= false) and opts.window or nil
    local prev = w and type(w.prev) == "string" and w.prev or ""
    -- The text after the selection is cut as chat's context is: Context
    -- Direction "before" drops it, spoiler protection keeps the selection's
    -- own sentence or paragraph (B461)
    local next_ = ScopeResolver.limitAfter(w and type(w.next) == "string" and w.next or "", opts.after_limit)
    -- Image prompts reward brevity: about 400 characters a side
    if #prev > 400 then prev = "…" .. ScopeResolver.utf8Tail(prev, 400) end
    if #next_ > 400 then next_ = ScopeResolver.utf8Head(next_, 400) .. "…" end
    local around = {}
    if prev:find("%S") then around[#around + 1] = "Before this moment: " .. prev:match("^%s*(.-)%s*$") end
    if next_:find("%S") then around[#around + 1] = "After this moment: " .. next_:match("^%s*(.-)%s*$") end
    if #around > 0 then table.insert(around, 1, AROUND_HEADER) end
    -- (the no-text line: a large model wrote the lines spoken in a passage
    -- into a film still, as subtitles)
    return paragraphs({ styleLine(features), noteLine(opts), description, table.concat(around, "\n"),
        bookLine(opts, features), require("koassistant.images.prompt_writer").NO_TEXT })
end

--- The prompt for a picture from the reader's own words, as they typed them
--- (B965; also what goes when the prompt writer fails on them): the words
--- whole and unchanged; in a book then what the picture's list of X-Ray
--- entries says of the people and things in them (opts.entries, each by the
--- look the reader kept for that person, opts.looks, or else by its
--- description), and the book. The style first, unless the words say
--- themselves how the picture is made ("a photo of ...", WordsKind): then a
--- picked layout alone, or nothing; opts.style_over = the reader chose the
--- Style over their words, in the popup. No no-text line: the words may ask
--- for a title or a sign. Pure.
function ImageGenerator.buildWordsPrompt(words, opts, features)
    opts, features = opts or {}, features or {}
    local PromptWriter = require("koassistant.images.prompt_writer")
    local own_look = not opts.style_over and require("koassistant.images.words_kind").of(words) ~= nil
    local looks = {}
    for _idx, look in ipairs(opts.looks or {}) do looks[look.name] = PromptWriter.cleanLook(look.text) end
    local lines = {}
    for _idx, e in ipairs(opts.entries or {}) do
        local says = looks[e.name] or e.description
        if type(e.name) == "string" and e.name ~= "" and type(says) == "string" and says ~= "" then
            lines[#lines + 1] = e.name .. ": " .. says
        end
    end
    return paragraphs({ styleLine(features, own_look), words, table.concat(lines, "\n"), bookLine(opts, features) })
end

--- A recorded prompt in another style without a request (S9): the style's
--- sentence that opens it (was = the style on the picture's record) swapped
--- for the new one's, or put in front of a prompt that has none (the reader's
--- words said it themselves; a written prompt, with the writer off). A prompt
--- framed until v0.26.0 keeps its shape: the style is a line at its end, and
--- the default none (the frame's own word). Pure.
function ImageGenerator.restyleFramed(prompt, style_text, is_default, was)
    local PromptWriter = require("koassistant.images.prompt_writer")
    local body, notes = type(prompt) == "string" and prompt or "", {}
    -- until v0.26.0 a prompt closed with its style and the reader's note
    local last = body:match(".*()\n\n")
    if last then
        local closing, kept = true, {}
        for line in (body:sub(last + 2) .. "\n"):gmatch("(.-)\n") do
            if line:find("^The reader's note: ") then
                kept[#kept + 1] = line
            elseif line ~= "Style: " .. tostring(was) .. "." then
                closing = false
            end
        end
        if closing then body, notes = body:sub(1, last - 1), kept end
    end
    if body:sub(1, #FRAME_OPENS) == FRAME_OPENS then
        -- (None has no words: its line goes)
        if not is_default and style_text ~= "" then
            table.insert(notes, 1, "Style: " .. tostring(style_text) .. ".")
        end
        return paragraphs({ body, table.concat(notes, "\n") })
    end
    local first = PromptWriter.styleSentence(was)
    if first ~= "" and body:sub(1, #first + 2) == first .. "\n\n" then body = body:sub(#first + 3) end
    return paragraphs({ PromptWriter.styleSentence(style_text), body, table.concat(notes, "\n") })
end

--- A picture drawn again, in its provenance line (S7, S9): how it was drawn
--- (head), what happened to the prompt on the way (line: the restyle, or
--- nil), then its source's own line. Pure.
function ImageGenerator.regeneratedProvenance(head, line, source)
    local parts = { head }
    if line then parts[#parts + 1] = line end
    if source then parts[#parts + 1] = source end
    return table.concat(parts, " ")
end

-- The sentences a picture drawn again puts before its source's line (S7, S9):
-- how the round drew it (again, in another style, from the reader's edit) and
-- what the round did to the prompt (restyled; until v0.27.0 also the style
-- added as a line where the prompt writer had failed: read in old records).
-- Worded in ONE place: the rounds write them through redrawnSentence, and
-- tidyProvenance finds them again in a recorded line. Each is read at its use
-- (the reader's language can change).
local REDRAWN = {
    again = function() return _("Drawn again from an earlier picture's prompt.") end,
    style = function() return _("Drawn again in another style (%1) from an earlier picture's prompt.") end,
    edit = function() return _("Drawn from your edit of an earlier picture's prompt.") end,
    restyled = function() return _("Prompt restyled by %1.") end,
    failed = function() return _("The prompt writer failed (%1), so the style was added as a line.") end,
}
local REDRAWN_KINDS = { "again", "style", "edit", "restyled", "failed" }

--- One of those sentences: kind = "again" | "style" (value: the style's
--- name) | "edit" | "restyled" (value: the model) | "failed" (value: why).
function ImageGenerator.redrawnSentence(kind, value)
    local template = REDRAWN[kind]()
    if value == nil then return template end
    return T(template, value)
end

--- A picture's provenance with each round's words said once (B880). A picture
--- drawn again puts its own sentence before its source's whole line, so one
--- drawn again five times said so five times. Kept: the newest round's
--- sentence; of the older rounds only what still describes the prompt, once
--- each (that it was the reader's edit; what the restyle did to it); then the
--- line of the picture it all began with. An older round's "Drawn again"
--- says nothing of this picture and goes. A line said twice (sent to the same
--- other provider again) is said once. The sentences are found as the
--- reader's language words them now: a line written under another language
--- stays as it is. Every new picture's line passes here (_run's draw), and a
--- recorded line where it is shown (promptShown), so a picture that already
--- carries the pile reads the same. Pure.
function ImageGenerator.tidyProvenance(text)
    if type(text) ~= "string" or text == "" then return text end
    -- a sentence ends where the text does, or before a space or a line break
    -- (a model's id holds dots: "Prompt restyled by gpt-6.1." ends at its last)
    local function ends(e)
        local c = text:sub(e + 1, e + 1)
        return c == "" or c == " " or c == "\n"
    end
    -- where the sentence of `kind` that starts at `from` ends, or nil
    local function sentenceEnd(kind, from)
        local template = REDRAWN[kind]()
        local before, after = template:match("^(.-)%%1(.*)$")
        if not before then
            local e = from + #template - 1
            return text:sub(from, e) == template and ends(e) and e or nil
        end
        -- a translation that ends on its value cannot be told from what follows it
        if after == "" or text:sub(from, from + #before - 1) ~= before then return nil end
        local value_from = from + #before
        local init = value_from
        while true do
            local s, e = text:find(after, init, true)
            if not s then return nil end
            local value = text:sub(value_from, s - 1)
            -- a value stays on its line, and a model's id holds no space (so
            -- the line of the first picture is never read as a restyle's)
            if value:find("\n", 1, true) or (kind == "restyled" and value:find(" ", 1, true)) then return nil end
            if value ~= "" and ends(e) then return e end
            init = s + 1
        end
    end
    local kept, pos, rounds, has_edit, has_line = {}, 1, 0, false, false
    while true do
        local kind, stop
        for _idx, k in ipairs(REDRAWN_KINDS) do
            stop = sentenceEnd(k, pos)
            if stop then
                kind = k
                break
            end
        end
        if not kind then break end
        local is_line = kind == "restyled" or kind == "failed"
        if rounds == 0 or (kind == "edit" and not has_edit) or (is_line and not has_line) then
            kept[#kept + 1] = text:sub(pos, stop)
        end
        has_edit = has_edit or kind == "edit"
        has_line = has_line or is_line
        rounds = rounds + 1
        pos = stop + 1
        local _s, spaces = text:find("^ +", pos)
        if spaces then pos = spaces + 1 end
    end
    local out = text
    if rounds > 0 then
        local rest = text:sub(pos)
        out = table.concat(kept, " ")
        if rest ~= "" then out = out .. (rest:sub(1, 1) == "\n" and "" or " ") .. rest end
    end
    if out:find("\n", 1, true) then
        local lines, seen = {}, {}
        for line in (out .. "\n"):gmatch("(.-)\n") do
            if line == "" or not seen[line] then
                lines[#lines + 1] = line
                seen[line] = true
            end
        end
        out = table.concat(lines, "\n")
    end
    return out
end

--- Whether the prompt writer wrote a recorded prompt (S9): what the record
--- says, else the no-text line every written prompt ends with. Pure.
function ImageGenerator.promptWritten(entry)
    if type(entry) ~= "table" then return false end
    if type(entry.written) == "boolean" then return entry.written end
    local prompt = type(entry.prompt) == "string" and entry.prompt or ""
    local tail = require("koassistant.images.prompt_writer").NO_TEXT
    return prompt:sub(-#tail) == tail
end

--- The style in effect when a recorded picture was drawn, as the prompt says
--- it (S9), "" for None: its record, else the default (pictures from before
--- styles were drawn without one, which is the default's look). Pure.
function ImageGenerator.recordedStyle(entry)
    local s = type(entry) == "table" and entry.style
    if type(s) == "string" then return s end
    return (require("koassistant.images.prompt_writer").styleText({}))
end

-- What a picture of an X-Ray entry is, by the entry's kind: without it a name
-- and its description were drawn as a heading and its text (3 pictures of 3
-- of a term, on a small image model, 2026-12-22)
local ENTRY_LEADS = { person = "A portrait of ", place = "A view of " }
local ENTRY_LEAD = "A scene of "

--- The plain prompt for an X-Ray entry (Illustrate from X-Ray with the
--- writer off, or its fallback): the style, the note, the entry by its name
--- and what it says, a person by the look the reader kept for them
--- (opts.look, in the description's place: a description tells what somebody
--- did more often than how they look), and the book. Under a layout other than
--- One scene the layout says what kind of picture it is. Pure.
function ImageGenerator.buildEntryPrompt(entry, opts, features)
    entry, opts, features = entry or {}, opts or {}, features or {}
    local PromptWriter = require("koassistant.images.prompt_writer")
    local says = PromptWriter.cleanLook(opts.look)
        or (type(entry.description) == "string" and entry.description ~= "" and entry.description) or nil
    local lead = PromptWriter.layoutOf(features).prompt and "" or ENTRY_LEADS[entry.type] or ENTRY_LEAD
    local subject = lead .. (entry.name or "") .. (says and (": " .. says) or "")
    return paragraphs({ styleLine(features), noteLine(opts), subject, bookLine(opts, features), PromptWriter.NO_TEXT })
end

--- The prompt template as display text: the real builder run with placeholder
--- tokens, honoring the caller's current toggles, style and writer setting.
--- Tokens stay English: this shows the wire truth, and the prompt around them
--- is English. With the prompt writer on, its instructions and the material it
--- reads come first, then the plain prompt it falls back to.
function ImageGenerator.promptTemplateText(features)
    features = features or {}
    local plain = ImageGenerator.buildPrompt("{selected text}", {
        book_metadata = { title = "{book title}", author = "{book author}" },
        window = { prev = "{text before selection}", next = "{text after selection}" },
        note = "{your note, when you add one}",
    }, features)
    if features.image_gen_writer == false then return plain end
    local PromptWriter = require("koassistant.images.prompt_writer")
    local material = PromptWriter.material({
        passage = "{selected text}",
        note = "{your note, when you add one}",
        around = (features.image_gen_frame_context ~= false)
            and { before = "{text before selection}", after = "{text after selection}" } or nil,
        entries = { { name = "{a name in the passage}", type = "person",
            description = "{its description from the book's X-Ray}" } },
        book = (features.image_gen_frame_identity ~= false)
            and { title = "{book title}", author = "{book author}" } or nil,
        background = "{the book's Background}",
        style = (PromptWriter.styleText(features)),
        shape = PromptWriter.shapeLine(features.image_gen_shape or "fit", 3 / 4, true),
    })
    return T(_("Write the prompt with AI is on: the prompt writer (your chat model, or its fast model if Prompt writer says so) reads the material below and writes the prompt the image model receives (with \"The picture contains no text, letters, titles or captions.\" added). Its instructions:\n\n%1\n\nThe material (each block only when there is something for it):\n\n%2\n\nIf the writer fails, this prompt is sent instead:\n\n%3"),
        PromptWriter.systemText({ style_rule = PromptWriter.styleRule(features) }), material, plain)
end

--- The same for a picture in the reader's own words (B965): what the image
--- model gets with the words as typed, and with Write out your own words with
--- AI on the prompt writer's instructions and material first.
function ImageGenerator.wordsTemplateText(features)
    features = features or {}
    local PromptWriter = require("koassistant.images.prompt_writer")
    local entry = { name = "{a name in your words}", type = "person",
        description = "{the look you kept for them, or their description from the book's X-Ray}" }
    local plain = ImageGenerator.buildWordsPrompt("{your words}", {
        book_metadata = { title = "{book title}", author = "{book author}" },
        entries = { entry },
    }, features)
    if PromptWriter.styleText(features) ~= "" then
        plain = plain .. "\n\n" .. _("(The first line is the style. It is left out when your words say how the picture is made, such as \"a photo of …\".)")
    end
    local searched = "\n\n" .. _("With Search the text on in the picture's window, the AI looks up in the book what your words ask for, and writes the prompt from what it finds as well.")
    if not PromptWriter.writerOn(features, true) then return plain .. searched end
    local book = (features.image_gen_frame_identity ~= false)
        and { title = "{book title}", author = "{book author}" } or nil
    local material = PromptWriter.material({
        request = "{your words}",
        entries = { entry },
        book = book,
        background = "{the book's Background}",
        style = (PromptWriter.styleText(features)),
        shape = PromptWriter.shapeLine(features.image_gen_shape or "fit", 3 / 4, true),
    })
    return T(_("Write out your own words with AI is on: the prompt writer reads the material below and writes the prompt the image model receives. Its instructions:\n\n%1\n\nThe material (each block only when there is something for it):\n\n%2\n\nIf the writer fails, this prompt is sent instead:\n\n%3"),
        PromptWriter.wordsSystemText({ entries = true, book = book ~= nil, background = true,
            style_rule = PromptWriter.styleRule(features, true) }), material, plain) .. searched
end

--- What of a run's material may go (S5): a kind goes only when it is allowed
--- for every provider it reaches, the prompt writer's and the image
--- provider's (the text around the passage is "text around what you tap",
--- data_access_picture.md; X-Ray descriptions are stored material, judged by
--- the kinds the X-Ray was built from). spec = { features (the run's, with an
--- Allow once on it), recipients, book (the book's own values), path, window
--- (whether the text around is in the material), stored (the X-Ray's cache
--- entry), text (whether the book is searched for it) }. Pure.
--- @return table { around = boolean, stored = boolean, text = boolean }
function ImageGenerator.allowedMaterial(spec)
    local Gates = require("koassistant.request.privacy_gates")
    local function forAll(kind)
        for _idx, p in ipairs(spec.recipients or {}) do
            local ctx = { features = spec.features, provider = p, book = spec.book,
                once = Gates.onceFor(spec.features, spec.path) }
            if not Gates.allows(kind, ctx) then return false end
        end
        return true
    end
    local out = { around = (spec.window and forAll("nearby_text")) or false, stored = true,
        text = (spec.text and forAll("book_text")) or false }
    if spec.stored then
        for kind, used in pairs(Gates.stampedKinds(spec.stored)) do
            if used and not forAll(kind) then out.stored = false end
        end
    end
    return out
end

-- ---------------------------------------------------------------------------
-- Shape and Detail (image round S2): one pair of settings for every provider,
-- turned here into what each model takes (the providers' docs and probes,
-- 2026-10-14)
-- ---------------------------------------------------------------------------

-- The aspect ratios a model takes; a shape goes out as the nearest of them
-- (xAI's grok-imagine-image took 3:4 and 4:3 in a probe, 2026-10-14)
local XAI_V1_RATIOS = { "1:1", "4:3", "3:4", "3:2", "2:3", "16:9", "9:16" }
local XAI_V2_RATIOS = { "1:1", "4:3", "3:4", "3:2", "2:3", "16:9", "9:16", "2:1", "1:2",
    "19.5:9", "9:19.5", "20:9", "9:20", "21:9", "5:2" }
local GEMINI_RATIOS = { "1:1", "5:4", "4:5", "4:3", "3:4", "3:2", "2:3", "16:9", "9:16", "21:9" }
-- The Gemini image models that think before they draw and take the level
-- "minimal", which Draft sends (a probe, 2026-10-15: Nano Banana 2.1 drew in
-- about 9 s instead of 13 to 23 s, with no thinking tokens and pictures as
-- good; 2026-12-21: Nano Banana 3 in 7 to 9 s instead of 14 to 18 s, with a
-- quarter of the thinking tokens). Exact ids: a level a model refuses is a
-- 400, so a model that becomes the default is probed and added here in that
-- model round (test_image_gen fails on a default that is not listed). Flash
-- Lite does not think, so it gets nothing.
local GEMINI_THINKING_MINIMAL = { ["gemini-nano-banana-3"] = true, ["gemini-nano-banana-2.1"] = true,
    ["gemini-3-pro-image"] = true }
-- The three sizes every gpt-image model takes, with their ratios
local OPENAI_SIZES = { { "1024x1024", 1 }, { "1536x1024", 3 / 2 }, { "1024x1536", 2 / 3 } }

-- What OpenRouter's listed models take, as its catalog lists them
-- (GET /api/v1/images/models, 2026-10-14; read again 2026-12-08): aspect
-- ratios, resolutions, qualities, output formats, and whether it takes a
-- picture to change (its input_references; 2026-12-25). A model picked from the
-- live catalog (More models… in the settings) brings its own, stored
-- beside the pick (image_gen_openrouter_caps).
local OPENROUTER_FACTS = {
    ["openai/gpt-image-2.6-flare"] = {
        ratios = { "1:1", "3:2", "2:3", "4:3", "3:4", "16:9", "9:16", "21:9", "4:5", "5:4", "2:1", "1:2", "3:1",
            "1:3", "auto" },
        qualities = { "auto", "low", "medium", "high", "xhigh", "max" },
        formats = { "png", "jpeg", "webp", "gif" },
        references = true,
    },
    ["openai/gpt-image-2.5-flare"] = {
        ratios = { "1:1", "3:2", "2:3", "4:3", "3:4", "16:9", "9:16", "21:9", "4:5", "5:4", "2:1", "1:2", "3:1",
            "1:3", "auto" },
        qualities = { "auto", "low", "medium", "high", "xhigh", "max" },
        -- not in the catalog in 2026-10, but passed on to OpenAI: a probe answered
        -- JPEG (255 KB for the PNG's 3 MB, 2026-10-14); FLUX 3 refuses the key
        formats = { "png", "jpeg", "webp" },
        references = true,
    },
    ["google/gemini-nano-banana-3"] = {
        ratios = { "1:1", "1:4", "1:8", "2:3", "3:2", "3:4", "4:1", "4:3", "4:5", "5:4", "8:1", "9:16",
            "16:9", "21:9" },
        resolutions = { "1K", "2K", "4K" },
        references = true,
    },
    ["google/gemini-nano-banana-2.1"] = {
        ratios = { "1:1", "1:4", "1:8", "2:3", "3:2", "3:4", "4:1", "4:3", "4:5", "5:4", "8:1", "9:16",
            "16:9", "21:9" },
        resolutions = { "1K", "2K", "4K" },
        references = true,
    },
    ["black-forest-labs/flux-3-image"] = {
        ratios = { "21:9", "2:1", "16:9", "3:2", "7:5", "4:3", "5:4", "1:1", "4:5", "3:4", "5:7", "2:3",
            "9:16", "1:2", "9:21", "auto" },
        resolutions = { "768", "1K", "1.5K", "2K", "4K" },
        references = true,
    },
    ["black-forest-labs/flux-3-1-image"] = {
        ratios = { "21:9", "2:1", "16:9", "3:2", "7:5", "4:3", "5:4", "1:1", "4:5", "3:4", "5:7", "2:3",
            "9:16", "1:2", "9:21", "auto" },
        resolutions = { "1K", "1.5K", "2K", "2.5K", "3.5K", "4K" },
        qualities = { "low", "high" },
        formats = { "jpeg", "png" },
        references = true,
    },
    -- (the catalog, 2026-10-16: the same lists as FLUX 3 Image; output formats since)
    ["black-forest-labs/flux-3-image-klein"] = {
        ratios = { "21:9", "2:1", "16:9", "3:2", "7:5", "4:3", "5:4", "1:1", "4:5", "3:4", "5:7", "2:3",
            "9:16", "1:2", "9:21", "auto" },
        resolutions = { "768", "1K", "1.5K", "2K", "4K" },
        formats = { "jpeg", "png" },   -- new in the catalog 2026-12-08; drawn with jpeg the same day
        references = true,
    },
    ["bytedance-seed/seedream-5-0-flash"] = {
        ratios = { "1:1", "1:2", "2:1", "2:3", "3:2", "3:4", "4:3", "4:5", "5:4", "9:16", "16:9", "9:19.5",
            "19.5:9", "9:20", "20:9", "9:21", "21:9", "auto" },
        resolutions = { "1K", "1.5K", "2K" },
        formats = { "png", "jpeg" },
        references = true,
    },
    ["recraft/recraft-v4.1-flash-v2"] = {
        ratios = { "1:1", "2:1", "1:2", "3:2", "2:3", "4:3", "3:4", "5:4", "4:5", "16:9", "9:16", "auto" },
        references = false,
    },
    -- (a saved pick goes out as v2: _image_retired)
    ["recraft/recraft-v4.1-flash"] = {
        ratios = { "1:1", "2:1", "1:2", "3:2", "2:3", "4:3", "3:4", "5:4", "4:5", "16:9", "9:16", "auto" },
        references = false,
    },
}

-- Detail as an OpenRouter quality: the first of these the model lists
local OPENROUTER_QUALITY = {
    draft = { "low", "medium", "high" },
    standard = { "medium", "high", "low" },
    best = { "xhigh", "high", "medium" },
}

-- Replicate's listed models by id (koassistant/images/replicate_models.lua:
-- each one's ratios, fixed inputs and Detail), and the ratios a typed model
-- is offered: the seven in every aspect_ratio list of the 22 model schemas
-- read on 2026-12-06, since nothing is known of a model nobody listed
local REPLICATE_MODELS = {}
for _idx, m in ipairs(require("koassistant.images.replicate_models")) do REPLICATE_MODELS[m.id] = m end
local REPLICATE_TYPED_RATIOS = { "1:1", "3:4", "4:3", "2:3", "3:2", "9:16", "16:9" }

--- A listed Replicate model's entry (its id, name, ratios, fixed inputs and
--- Detail), nil for a model nobody listed. Pure.
function ImageGenerator.replicateModel(id)
    return REPLICATE_MODELS[id]
end

--- A model as a row or a button names it: a listed Replicate model by its
--- name (its owner/name ID wraps in the picture popup), any other model by
--- its ID. Pure.
function ImageGenerator.modelName(provider, id)
    local m = provider == "replicate" and REPLICATE_MODELS[id]
    return m and m.name or id
end

local SHAPES = { fit = true, portrait = true, landscape = true, square = true, auto = true }
local DETAILS = { draft = true, standard = true, best = true }

--- The Shape and the Detail a run asks with: image_gen_shape (Fit my screen
--- unless set) and image_gen_detail (Draft unless set). The request is built
--- from them and the picture's record keeps them (B880). Pure.
--- @return string shape, string detail
function ImageGenerator.shapeAndDetail(features)
    features = features or {}
    return SHAPES[features.image_gen_shape] and features.image_gen_shape or "fit",
        DETAILS[features.image_gen_detail] and features.image_gen_detail or "draft"
end

local function ratioValue(spec)
    local w, h = spec:match("^([%d%.]+):([%d%.]+)$")
    return tonumber(w) / tonumber(h)
end

-- The entry of `list` nearest to `ratio`, compared on a log scale so a
-- portrait and a landscape miss weigh alike; value_of reads an entry's ratio
local function nearest(list, ratio, value_of)
    local best, best_d
    for _idx, entry in ipairs(list) do
        local d = math.abs(math.log(value_of(entry) / ratio))
        if not best_d or d < best_d - 1e-9 then best, best_d = entry, d end
    end
    return best
end

-- The ratios of a list that are ratios ("auto" and the like left out)
local function ratioList(list)
    local out = {}
    for _idx, spec in ipairs(type(list) == "table" and list or {}) do
        if type(spec) == "string" and spec:match("^[%d%.]+:[%d%.]+$") and ratioValue(spec) > 0 then
            out[#out + 1] = spec
        end
    end
    return #out > 0 and out or nil
end

-- A resolution as a number of K: "768" = 0.75, "1.5K" = 1.5
local function resolutionK(spec)
    if type(spec) ~= "string" then return nil end
    local k = spec:upper():match("^([%d%.]+)K$")
    if k then return tonumber(k) end
    local px = tonumber(spec)
    return px and px / 1024 or nil
end

-- The first of `wanted` that `list` holds
local function firstListed(list, wanted)
    for _idx, w in ipairs(wanted) do
        for _j, v in ipairs(list) do
            if v == w then return w end
        end
    end
    return nil
end

--- What an OpenRouter catalog entry's supported_parameters say a model
--- takes: { ratios, resolutions, qualities, formats } (each a list of the
--- catalog's strings, or nil) and `references`, whether it takes a picture to
--- change. Pure; the catalog list and the stored pick use it.
function ImageGenerator.openRouterFacts(params)
    params = type(params) == "table" and params or {}
    local function enum(key)
        local p = type(params[key]) == "table" and params[key] or nil
        if not (p and type(p.values) == "table") then return nil end
        local list = {}
        for _idx, v in ipairs(p.values) do
            if type(v) == "string" then list[#list + 1] = v end
        end
        return #list > 0 and list or nil
    end
    return { ratios = enum("aspect_ratio"), resolutions = enum("resolution"),
             qualities = enum("quality"), formats = enum("output_format"),
             references = type(params.input_references) == "table" }
end

--- OpenRouter's image catalog answer as the More models… list: { { id, name,
--- facts }, ... } sorted by id, or nil when the answer is not a catalog. A
--- model that answers only in SVG (a vector maker) is left out: the image
--- viewer shows raster pictures. Pure.
function ImageGenerator.parseOpenRouterCatalog(body)
    local ok, resp = pcall(json.decode, body or "")
    if not ok or type(resp) ~= "table" or type(resp.data) ~= "table" then return nil end
    local out = {}
    for _idx, m in ipairs(resp.data) do
        if type(m) == "table" and str(m.id) and m.id ~= "" then
            local facts = ImageGenerator.openRouterFacts(m.supported_parameters)
            local raster = not facts.formats
                or firstListed(facts.formats, { "png", "jpeg", "webp" }) ~= nil
            if raster then
                out[#out + 1] = { id = m.id, name = str(m.name) or m.id, facts = facts }
            end
        end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

--- Fetch OpenRouter's image catalog in the background (no key needed):
--- on_done(models) with parseOpenRouterCatalog's list, or on_done(nil, message).
function ImageGenerator.fetchOpenRouterCatalog(on_done)
    BaseHandler.fetchAsync(IMAGE_ENDPOINTS.openrouter.catalog, { timeout = 20 }, function(code, body)
        if code ~= 200 then
            on_done(nil, code and ("HTTP " .. tostring(code)) or tostring(body))
            return
        end
        local models = ImageGenerator.parseOpenRouterCatalog(body)
        if not models or #models == 0 then
            on_done(nil, _("No models found in the response"))
            return
        end
        on_done(models)
    end)
end

--- What an image model takes for Shape and Detail: `ratios` (its aspect
--- ratios; OpenAI takes sizes instead), `custom_size` (any width and height in
--- steps of 16: OpenAI's 2.5 models), `best_quality` (the quality Best sends to
--- OpenAI), `detail` (false where the model has one quality and size: xAI's
--- grok-imagine-image, Gemini's Flash Lite), `thinking_minimal` (a Gemini
--- model that thinks first and takes "minimal", which Draft sends). OpenRouter's
--- models add `resolutions`, `qualities`, `formats` and `references` (whether
--- a picture can be sent to be changed; nil = not on record) from its catalog:
--- the listed models' own, or a More models… pick's, stored in
--- features.image_gen_openrouter_caps. Replicate's listed models bring their
--- entry's ratios, and Detail where the entry maps it, or `area` and `longest`
--- for a model that takes a width and a height and no ratio; a typed model the
--- conservative ratios and no Detail. Pure; the Detail row asks it too.
function ImageGenerator.pictureFacts(provider, model, features)
    model = type(model) == "string" and model or ""
    if provider == "replicate" then
        local listed = REPLICATE_MODELS[model]
        if listed and listed.area then
            return { area = listed.area, longest = listed.longest, detail = true }
        end
        return { ratios = ratioList(listed and listed.ratios) or REPLICATE_TYPED_RATIOS,
            detail = listed ~= nil and type(listed.detail) == "table" }
    end
    if provider == "openrouter" then
        local caps = features and features.image_gen_openrouter_caps
        local listed = OPENROUTER_FACTS[model]
            or (type(caps) == "table" and caps.model == model and caps) or {}
        local resolutions = {}
        for _idx, r in ipairs(type(listed.resolutions) == "table" and listed.resolutions or {}) do
            if resolutionK(r) then resolutions[#resolutions + 1] = r end
        end
        local qualities = type(listed.qualities) == "table" and listed.qualities or {}
        local graded = firstListed(qualities, { "low", "medium", "high", "xhigh" }) ~= nil
        return {
            ratios = ratioList(listed.ratios),
            resolutions = #resolutions > 0 and resolutions or nil,
            qualities = graded and qualities or nil,
            formats = type(listed.formats) == "table" and listed.formats or nil,
            references = listed.references,
            detail = graded or #resolutions > 1,
        }
    end
    if provider == "openai" then
        local v25 = model:find("^gpt%-image%-2%.5") ~= nil
        return { custom_size = v25, best_quality = v25 and "xhigh" or "high", detail = true }
    elseif ImageGenerator.openEndpoint(provider, features) then
        -- a server asked at the reader's word (B845, B851): the images API's
        -- three qualities and its three common sizes, whatever model it runs
        return { best_quality = "high", detail = true }
    elseif provider == "xai" then
        -- 2.0 and its point releases; a dated id (grok-imagine-image-2026-…) is 1.0
        if model:find("^grok%-imagine%-image%-%d+%.%d") then
            return { ratios = XAI_V2_RATIOS, detail = true }
        end
        return { ratios = XAI_V1_RATIOS, detail = false }
    elseif provider == "gemini" then
        return { ratios = GEMINI_RATIOS, detail = model:find("flash%-lite") == nil,
            thinking_minimal = GEMINI_THINKING_MINIMAL[model] or nil }
    end
    return { detail = false }
end

--- What an OpenRouter model picked from the live catalog takes, to keep with
--- a picture it drew (B880): the pick's stored lists, when they are that
--- model's and the model is none of the listed ones (whose lists are here).
--- They are kept for the picked model alone, so without them a picture could
--- not be drawn as it was made once the reader picks another model. nil for
--- every other model. Pure.
function ImageGenerator.catalogCaps(provider, model, features)
    if provider ~= "openrouter" or type(model) ~= "string" or OPENROUTER_FACTS[model] then return nil end
    local caps = features and features.image_gen_openrouter_caps
    if not (type(caps) == "table" and caps.model == model) then return nil end
    local out = { model = model }
    if type(caps.references) == "boolean" then out.references = caps.references end
    for _idx, key in ipairs({ "ratios", "resolutions", "qualities", "formats" }) do
        if type(caps[key]) == "table" then
            local list = {}
            for _i, v in ipairs(caps[key]) do
                if type(v) == "string" then list[#list + 1] = v end
            end
            out[key] = list
        end
    end
    return out
end

--- The nearest of a model's aspect ratios to a picture's width over height, nil
--- where the model has none or the picture's is not known. Pure.
function ImageGenerator.nearestRatio(provider, model, features, ratio)
    local ratios = ImageGenerator.pictureFacts(provider, model, features).ratios
    return ratio and ratios and nearest(ratios, ratio, ratioValue) or nil
end

--- The proportions a Shape asks for, width over height; nil = the model
--- chooses. Fit my screen is the screen as the reader holds it, 3:4 (an
--- e-reader held upright) when no screen is known.
function ImageGenerator.shapeRatio(shape, screen)
    if shape == "auto" then return nil end
    if shape == "portrait" then return 2 / 3 end
    if shape == "landscape" then return 3 / 2 end
    if shape == "square" then return 1 end
    local w = screen and tonumber(screen.w)
    local h = screen and tonumber(screen.h)
    if w and h and w > 0 and h > 0 then return w / h end
    return 3 / 4
end

-- OpenAI's size: Fit my screen on a model that takes any size is the
-- screen's own proportions (the long edge 1536, the short one in steps of 16,
-- the ratio held within 1:3 to 3:1: 1152x1536 on a 3:4 screen); every other
-- shape and model gets the nearest of the three common sizes
local function openaiSize(ratio, shape, custom)
    if custom and shape == "fit" then
        ratio = math.max(1 / 3, math.min(3, ratio))
        local short = math.floor(1536 * math.min(ratio, 1 / ratio) / 16 + 0.5) * 16
        if ratio < 1 then return string.format("%dx1536", short) end
        return string.format("1536x%d", short)
    end
    return nearest(OPENAI_SIZES, ratio, function(e) return e[2] end)[1]
end

-- The width and height of a picture of `ratio` that has at most `area` pixels
-- and no side over `longest`, each side in steps of 16 (what image models
-- work in; rounded down, so that a price by the pixel stays under its step)
local function pixelSize(ratio, area, longest)
    local function side(n) return math.floor(math.min(n, longest) / 16) * 16 end
    return side(math.sqrt(area * ratio)), side(math.sqrt(area / ratio))
end

--- The request one image costs (B064): the URL, the authentication header's
--- name and the body, exactly as sent. Shape and Detail come from features
--- (image_gen_shape, default Fit my screen; image_gen_detail, default Draft);
--- `screen` = { w, h } is the screen Fit my screen fits. Pure;
--- tests/inspect.lua --image and the audit's image probe build with it too.
--- @return table|nil { url, key_header, body, headers (extra, or nil),
---   filter_fields (the fields the Content Filter setting added, or nil: one
---   the provider refuses is left out of a second send, dropRefusedFilter) }
---   (nil for a provider with no image endpoint, and for a Replicate model id
---   that is not owner/name)
function ImageGenerator.buildRequest(provider, model, prompt, features, screen)
    features = features or {}
    local endpoint = imageEndpoint(provider, features)
    if not endpoint then return nil end
    local shape, detail = ImageGenerator.shapeAndDetail(features)
    local ratio = ImageGenerator.shapeRatio(shape, screen)
    local facts = ImageGenerator.pictureFacts(provider, model, features)
    -- The Content Filter setting (B879): a provider that lets a request
    -- loosen its filter is asked for the least strict one unless the reader
    -- chose Provider default. OpenAI's `moderation`, a listed Replicate
    -- model's own input and Gemini's filter categories are the ones there
    -- are; xAI and OpenRouter document none, and nothing is known of a
    -- server the reader named
    local least_strict = require("koassistant.core.constants").leastStrictFilter(features)
    if provider == "openrouter" then
        -- Each model takes what its catalog entry lists: the nearest ratio,
        -- Detail as a quality and a resolution (1K, Best 2K, else the nearest
        -- listed), JPEG where a model offers it; Let the model choose and a
        -- model that lists nothing send no parameter
        local body = { model = model, prompt = prompt }
        if ratio and facts.ratios then body.aspect_ratio = nearest(facts.ratios, ratio, ratioValue) end
        if facts.qualities then body.quality = firstListed(facts.qualities, OPENROUTER_QUALITY[detail]) end
        if facts.resolutions then
            body.resolution = nearest(facts.resolutions, (detail == "best") and 2 or 1, resolutionK)
        end
        if facts.formats and firstListed(facts.formats, { "jpeg" }) then body.output_format = "jpeg" end
        local github = require("koassistant.core.constants").GITHUB
        return {
            url = endpoint.url,
            key_header = endpoint.key_header,
            body = body,
            -- the app's attribution, as OpenRouter's chat requests send it
            headers = { ["HTTP-Referer"] = github and github.URL or nil, ["X-Title"] = "KOAssistant" },
        }
    end
    if endpoint.is_replicate then
        -- A listed model takes what its entry says: the nearest of its
        -- ratios, or a width and a height of the shape itself (a square, as
        -- such a model draws by itself, under Let the model choose), its
        -- fixed inputs (one PNG where it takes them), Detail as the entry
        -- maps it. A typed model gets the prompt and the nearest
        -- of the conservative ratios, nothing more: Replicate ignores a
        -- field a model does not know, but answers a value outside a
        -- model's enum with a 500 that says nothing (seen 2026-12-06). The
        -- id goes into the address, so one that is not owner/name builds
        -- nothing
        if not ImageGenerator.replicateModelId(model) then return nil end
        local listed = REPLICATE_MODELS[model]
        local input = {}
        for k, v in pairs(listed and type(listed.input) == "table" and listed.input or {}) do input[k] = v end
        input.prompt = prompt
        if facts.area then
            input.width, input.height = pixelSize(ratio or 1, facts.area[detail], facts.longest)
        elseif ratio and facts.ratios then
            input.aspect_ratio = nearest(facts.ratios, ratio, ratioValue)
        end
        local mapped = listed and type(listed.detail) == "table" and listed.detail[detail]
        for k, v in pairs(type(mapped) == "table" and mapped or {}) do input[k] = v end
        -- The Content Filter's inputs (the entry's `loosest`). A tolerance
        -- above a model's range and a value that is not in a model's list
        -- are refused with a 422 that names the input (seen 2026-12-22):
        -- the request then goes again without them (dropRefusedFilter)
        local loosest = least_strict and listed and listed.loosest
        local filter_fields
        for k, v in pairs(type(loosest) == "table" and loosest or {}) do
            input[k] = v
            filter_fields = filter_fields or {}
            filter_fields[#filter_fields + 1] = k
        end
        return {
            url = endpoint.url .. "/" .. model .. "/predictions",
            key_header = endpoint.key_header,
            body = { input = input },
            filter_fields = filter_fields,
            -- held open until the picture is ready or the wait runs out (the
            -- fetch child then follows it), and ended by Replicate once the
            -- child would have given up on it
            headers = { Prefer = "wait=" .. REPLICATE_WAIT, ["Cancel-After"] = REPLICATE_LIMIT .. "s" },
        }
    end
    if endpoint.is_gemini then
        -- generateContent with image output; model in the path. The Content
        -- Filter setting applies here as it does to chat (a book passage is
        -- refused by Google's default filter more often)
        local image_config = {}
        if ratio then image_config.aspectRatio = nearest(facts.ratios, ratio, ratioValue) end
        if facts.detail then image_config.imageSize = (detail == "best") and "2K" or "1K" end
        local generation = {
            responseModalities = { "IMAGE", "TEXT" },
            imageConfig = next(image_config) and image_config or nil,
        }
        -- Draft is the quick picture: a model that thinks first thinks as
        -- little as it can (Standard and Best leave it to the model)
        if detail == "draft" and facts.thinking_minimal then
            generation.thinkingConfig = { thinkingLevel = "minimal" }
        end
        return {
            url = endpoint.url .. "/" .. model .. ":generateContent",
            key_header = endpoint.key_header,
            body = {
                contents = { { role = "user", parts = { { text = prompt } } } },
                generationConfig = generation,
                safetySettings = require("koassistant.api.gemini").safetySettings(features),
            },
        }
    end
    -- OpenAI-style images/generations request. Parameter support diverges
    -- (verified live 2026-07-16): OpenAI's gpt-image models reject
    -- response_format (b64_json is their default output); xAI rejects
    -- size/quality/style but honors response_format.
    local body = { model = model, prompt = prompt, n = 1 }
    local filter_fields
    if endpoint.open then
        -- A server asked at the reader's word (a custom provider, B845 and
        -- PR #130; any other provider of theirs, B851): the images API's
        -- own fields, and no model when the reader named none (the server
        -- then draws with its own). Nothing says which of them this server
        -- takes, so one it refuses is left out of a second send (dropRefused);
        -- no response_format, since servers differ on it and both answers
        -- (the picture, or a link to it) are read
        if ratio then body.size = openaiSize(ratio, shape, false) end
        body.quality = (detail == "best") and facts.best_quality
            or (detail == "standard") and "medium" or "low"
        body.output_format = "jpeg"
    elseif provider == "openai" then
        if ratio then body.size = openaiSize(ratio, shape, facts.custom_size) end
        body.quality = (detail == "best") and facts.best_quality
            or (detail == "standard") and "medium" or "low"
        -- JPEG: faster to make (OpenAI) and to show, and a fraction of the
        -- PNG's size on the device; a grayscale screen gains nothing from PNG
        body.output_format = "jpeg"
        -- "low" = OpenAI's less restrictive filtering, "auto" its default
        -- (every GPT image model takes the field)
        if least_strict then
            body.moderation = "low"
            filter_fields = { "moderation" }
        end
    else
        body.response_format = "b64_json"
        if provider == "xai" then
            if ratio then body.aspect_ratio = nearest(facts.ratios, ratio, ratioValue) end
            if facts.detail then
                body.quality = (detail == "draft") and "low" or "medium"
                body.resolution = (detail == "best") and "2k" or "1k"
            end
        end
    end
    return { url = endpoint.url, key_header = endpoint.key_header, body = body, filter_fields = filter_fields }
end

-- A Gemini answer without a picture, worded with its reason (B459): the
-- prompt's blockReason, else the candidate's finishReason, then whatever the
-- model said in text.
-- Second value: what the safety check refused, as safetyRefusal names it:
-- "picture" = what the model made (B844); "prompt" = a prompt it blocked
-- outright, blockReason (the passage's own words, which a plainer description
-- of the people does not change, while another provider may draw them: B880);
-- nil = no refusal.
local GEMINI_REFUSALS = { SAFETY = true, IMAGE_SAFETY = true, PROHIBITED_CONTENT = true,
    IMAGE_PROHIBITED_CONTENT = true, BLOCKLIST = true, SPII = true, RECITATION = true, IMAGE_RECITATION = true }
local function geminiNoImageMessage(resp, candidate, texts)
    local feedback = type(resp.promptFeedback) == "table" and resp.promptFeedback or {}
    local block = str(feedback.blockReason)
    local finish = str(candidate.finishReason)
    local refused
    if block then
        refused = "prompt"
    elseif finish ~= nil and GEMINI_REFUSALS[finish] == true then
        refused = "picture"
    end
    local head
    if block then
        head = T(_("Gemini refused the prompt (%1)."), block)
    elseif finish == "IMAGE_SAFETY" or finish == "SAFETY" or finish == "IMAGE_PROHIBITED_CONTENT"
            or finish == "PROHIBITED_CONTENT" or finish == "BLOCKLIST" or finish == "SPII" then
        head = T(_("Google's safety filter refused the picture (%1)."), finish)
    elseif finish and finish ~= "STOP" then
        head = T(_("Gemini returned no picture (%1)."), finish)
    else
        head = _("Gemini answered without a picture.")
    end
    local said = table.concat(texts, " "):gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
    if said ~= "" then
        if #said > 300 then said = require("util").fixUtf8(said:sub(1, 300), "") .. "…" end
        head = head .. "\n\n" .. said
    end
    return head, refused
end

-- A Replicate prediction as the fetch child handed it on (followPrediction):
-- the first picture of a succeeded one, when its link is https; a
-- failed one's own sentence (the model's error: the input it may echo is the
-- prompt, which the caption shows anyway, and the key is never in it), and
-- whether it reads as the safety check's refusal (B844, in the words the
-- other providers' refusals use); a canceled one; one not ready in time.
-- Returns parseResponse's three values.
local function replicateAnswer(resp, body)
    local status = str(resp.status)
    local id = str(resp.id)
    if status == "succeeded" then
        local output = resp.output
        local url = str(output) or (type(output) == "table" and str(output[1])) or nil
        if not url or url == "" then
            return nil, _("Replicate's model finished without a picture.")
        end
        -- the link itself is never shown: its query is a signature
        if not ImageGenerator.replicateOutputLink(url) then
            return nil, _("Replicate answered with a picture link that is not a plain https address, so it was not fetched.")
        end
        return { url = url }
    end
    if status == "failed" then
        local said = str(resp.error)
        said = said and said:gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
        local head = _("Replicate's model did not draw the picture.")
        if said ~= "" then
            local cut = require("koassistant.request.scope_resolver").utf8Head(said, 300)
            if #cut < #said then said = cut .. "…" end
            head = head .. "\n\n" .. said
        end
        local refused = ImageGenerator.safetyRefusal(200, body)
        if said:lower() == REPLICATE_REFUSED then
            refused = "picture"
            head = head .. "\n\n" .. _("Replicate gives no other reason. Most often the model's own content check refused the picture.")
        end
        if id then head = head .. "\n\n" .. T(_("Prediction: %1"), id) end
        return nil, head, refused
    end
    if status == "canceled" then
        return nil, _("Replicate canceled the prediction before the picture was ready.")
    end
    if status == "starting" or status == "processing" then
        return nil, T(_("Replicate did not finish the picture within %1 minutes. Replicate ends the prediction at that time."),
            math.floor(REPLICATE_LIMIT / 60))
    end
    return nil, _("Replicate answered without a prediction.")
end

--- Read an image provider's answer (B064): { bytes = <binary> }, or
--- { url = <string> } when an OpenAI-style answer links the image, or nil and
--- the message to show. A Gemini answer without a picture names its reason.
--- Third value with no picture: what the provider's safety check refused, as
--- safetyRefusal names it. "picture" (B844: Gemini's reasons for what it
--- made, or an error body that says so): a plainer description can be tried.
--- "prompt" (B880: a prompt Gemini blocked outright, or an error body that
--- names the input stage): another provider may still draw it. nil = no
--- refusal.
function ImageGenerator.parseResponse(provider, body)
    local ok_parse, resp = pcall(json.decode, body or "")
    if not ok_parse or type(resp) ~= "table" then
        return nil, _("Failed to parse image generation response.")
    end
    -- before the error check below: every prediction carries `error`, null
    -- while nothing failed
    if provider == "replicate" then return replicateAnswer(resp, body) end
    -- API-level error ({ error = {...} } or { error = "..." }); type-checked
    -- so a JSON null (truthy sentinel) doesn't trip this on a success response
    if type(resp.error) == "table" or type(resp.error) == "string" then
        local err_msg = str(resp.error)
            or (type(resp.error) == "table" and str(resp.error.message))
            or _("Unknown API error")
        return nil, T(_("Image generation API error:\n\n%1"), err_msg), ImageGenerator.safetyRefusal(200, body)
    end
    local endpoint = IMAGE_ENDPOINTS[provider]
    if endpoint and endpoint.is_gemini then
        -- Images arrive as inlineData parts inside candidates[].content.parts
        local candidates = type(resp.candidates) == "table" and resp.candidates or {}
        local first = type(candidates[1]) == "table" and candidates[1] or {}
        local content = type(first.content) == "table" and first.content or {}
        local parts = type(content.parts) == "table" and content.parts or {}
        local texts = {}
        for _idx, part in ipairs(parts) do
            if type(part) == "table" and type(part.inlineData) == "table" then
                local mime_type = str(part.inlineData.mimeType)
                local data_b64 = str(part.inlineData.data)
                if mime_type and mime_type:sub(1, 6) == "image/" and data_b64 then
                    local bytes = mime.unb64(data_b64)
                    if not bytes or bytes == "" then
                        return nil, _("Failed to decode image data.")
                    end
                    return { bytes = bytes }
                end
            elseif type(part) == "table" and type(part.text) == "string" and part.thought ~= true then
                table.insert(texts, part.text)
            end
        end
        return nil, geminiNoImageMessage(resp, first, texts)
    end
    -- OpenAI-style answer: data[1].b64_json (preferred) or data[1].url
    local data_list = type(resp.data) == "table" and resp.data or nil
    local entry = data_list and type(data_list[1]) == "table" and data_list[1] or nil
    if not entry then
        return nil, _("No image data in response.")
    end
    local b64 = str(entry.b64_json)
    if b64 and b64 ~= "" then
        local bytes = mime.unb64(b64)
        if not bytes or bytes == "" then
            return nil, _("Failed to decode image data.")
        end
        return { bytes = bytes }
    end
    local image_url = str(entry.url)
    if image_url and image_url ~= "" then
        if image_url:sub(1, 5):lower() == "data:" then
            -- the picture inside the link itself (some servers answer so; PR #130)
            local header, encoded = image_url:match("^([^,]+),([%w+/=%s]+)$")
            local bytes = header and header:lower():match("^data:image/[%w.+-]+;base64$") and mime.unb64(encoded)
            if bytes and bytes ~= "" then return { bytes = bytes } end
            return nil, _("Failed to decode image data.")
        end
        return { url = image_url }
    end
    return nil, _("No image URL in response.")
end

--- Whether a picture's book is still on the device at its recorded path. A
--- gallery picture can outlive its book or follow a stale path (a book moved
--- outside KOReader): such a book has no style of its own, and no picker
--- that would write a sidecar beside a file that is gone.
function ImageGenerator.bookThere(path)
    return type(path) == "string" and path ~= ""
        and require("libs/libkoreader-lfs").attributes(path, "mode") == "file"
end

--- A book's own image style (Book Settings → Image style; its own, or its
--- group's): a listed style's value, or "custom" with the reader's words. nil
--- without a book on the device or a style. Resolved here, from the book's
--- path, so every way to a picture reads the same value: a passage, an X-Ray
--- entry, a gallery picture drawn again.
-- @return string|nil style, string|nil words
function ImageGenerator.bookStyle(path, ui)
    if not ImageGenerator.bookThere(path) then return nil end
    local ok, style, words = pcall(function()
        return require("koassistant.books.book_settings").imageStyleOf(
            require("koassistant.storage.doc_settings").resolve(path, ui))
    end)
    if not ok then
        logger.warn("KOAssistant: the book's image style could not be read:", style)
        return nil
    end
    return style, words
end

--- A book's own image layout (Book Settings → Image layout; its own, or its
--- group's): a listed layout's value, nil without a book on the device or a
--- layout. Resolved from the book's path, as its style is.
-- @return string|nil layout
function ImageGenerator.bookLayout(path, ui)
    if not ImageGenerator.bookThere(path) then return nil end
    local ok, layout = pcall(function()
        return require("koassistant.books.book_settings").getImageLayout(
            require("koassistant.storage.doc_settings").resolve(path, ui))
    end)
    if not ok then
        logger.warn("KOAssistant: the book's image layout could not be read:", layout)
        return nil
    end
    return layout
end

--- A run's own copy of the features (an Allow once lands there, never on the
--- shared config), with the book's own style and layout in the Style and
--- Layout settings' places: everything that reads a run's style (the
--- writer's material and its rule, the plain prompt's first line, the picture's
--- record) reads that copy.
function ImageGenerator.withBookStyle(features, path, ui)
    local run_features = {}
    for k, v in pairs(features or {}) do run_features[k] = v end
    run_features._data_once = nil
    local style, words = ImageGenerator.bookStyle(path, ui)
    if style then
        run_features.image_gen_style = style
        if words then run_features.image_gen_style_custom = words end
    end
    local layout = ImageGenerator.bookLayout(path, ui)
    if layout then run_features.image_gen_layout = layout end
    return run_features
end

--- Generate an image from `word` using the currently selected agent/provider.
---
--- @param word         string  The selected text (place / person description)
--- @param config_table table   The global `configuration` table from main.lua
--- @param settings     table   LuaSettings instance (for GUI API keys)
--- @param book_info    table|nil { file, title } for the images index
function ImageGenerator.generate(word, config_table, settings, book_info, opts)
    local ok, err = pcall(function()
        ImageGenerator._generateImpl(word, config_table, settings, book_info, opts)
    end)
    if not ok then
        logger.err("KOAssistant: image generation error:", err)
        showNotice(T(_("Image generation error:\n\n%1"), tostring(err)))
    end
end

--- Internal implementation — called via pcall from generate() for error catching.
--- opts (optional): { book_metadata = {title, author}, window = {prev, next},
--- after_limit, book_info_level, book_privacy, plugin } — context the prompt is
--- framed with (2026-08-13). book_metadata carries the per-book AI-identity
--- overrides already applied; window is the pre-extracted surrounding-context
--- selection window (hard-capped upstream; sent only where privacy_gates allows
--- the "nearby_text" kind for the image provider); book_privacy is the book's
--- own privacy values (PrivacyGates.overridesOf); plugin names the chat
--- provider in the questions and refreshes the settings after an answer.
--- The provider that draws, then run_fn(provider). Effective provider
--- (maintainer decision 2026-07-16): explicit image_gen_provider >
--- image-capable main provider; never fall back to a merely-keyed provider.
--- When the chat provider cannot draw, the S4 question first (its answer
--- saved as Provider, then retry()); without one, a notice.
local function withImageProvider(config_table, settings, opts, retry, run_fn)
    local features = (config_table and config_table.features) or {}
    local main_provider = config_table and config_table.provider
    local provider, unavailable = ImageGenerator.effectiveProvider(features, main_provider, settings)
    if not provider then
        -- Nobody can draw (S4, ruling R4; B1045: a provider without its key
        -- too, picked in the popup itself): ask once who makes the images. A
        -- Cancel brings the picture's popup back, as the run's other
        -- questions do
        opts = opts or {}
        if askWhoDraws(features, main_provider, { settings = settings, plugin = opts.plugin,
                run = features, on_cancel = opts.back }, retry) then
            return
        end
        if unavailable == "no_key" then
            showNotice(_("No API key found for the image generation provider.\n\nPlease add your key in KOAssistant settings."))
        else
            showNotice(T(_("Image generation is not available for the current provider.\n\nPick who makes the images under %1: OpenAI, xAI (Grok), Gemini, OpenRouter, Replicate, or another provider of yours whose server makes images."),
                settingPath("image_gen_provider")))
        end
        return
    end
    run_fn(provider)
end

function ImageGenerator._generateImpl(word, config_table, settings, book_info, opts)
    withImageProvider(config_table, settings, opts, function()
        ImageGenerator.generate(word, config_table, settings, book_info, opts)
    end, function(provider)
        -- The subject: the selection, or (Illustrate from X-Ray, S8) an entry
        -- of the book's X-Ray
        opts = opts or {}
        local description
        if opts.entry then
            description = type(opts.entry.name) == "string" and opts.entry.name or ""
        else
            description = (word or ""):match("^%s*(.-)%s*$") or ""
        end
        if description == "" then
            showNotice(_("No description selected."))
            return
        end
        ImageGenerator._askAndRun(provider, description, config_table, settings, book_info, opts)
    end)
end

--- What a finished prompt carries, in the data question's words: a recorded
--- prompt drawn again, and a refused picture's prompt sent to another provider
--- (B880).
function ImageGenerator.promptAmounts()
    return {
        nearby_text = _("text from the book's pages, in this picture's prompt"),
        book_text = _("what X-Ray descriptions or saved results made from the book's text gave this picture's prompt"),
        highlights = _("what X-Ray descriptions or saved results made with your highlights gave this picture's prompt"),
        annotations = _("what X-Ray descriptions or saved results made with your notes gave this picture's prompt"),
        notebook = _("what your notebook gave this picture's prompt"),
    }
end

--- Who drew a recorded picture, when that provider can be asked again as the
--- picture was made (B880): one of the image providers while it has a key; a
--- server asked at the reader's word (a custom provider, one picked under
--- Another provider…) only while it is still the reader's Provider pick (the
--- one rule: such a server never draws unpicked, and an id on record says
--- nothing about the server behind it today). nil with the reason otherwise:
--- "no_key", or "no_endpoint" for a provider that is not on record, is gone
--- or is no longer picked.
--- @return string|nil provider, nil|"no_endpoint"|"no_key" reason
function ImageGenerator.madeBy(entry, features, settings)
    local provider = type(entry) == "table" and entry.provider
    if type(provider) ~= "string" or provider == "" then return nil, "no_endpoint" end
    local endpoint = IMAGE_ENDPOINTS[provider]
    if not endpoint then
        if not (features and features.image_gen_provider == provider) then return nil, "no_endpoint" end
        endpoint = ImageGenerator.openEndpoint(provider, features)
        if not endpoint then return nil, "no_endpoint" end
    end
    if endpoint.key_required ~= false and not resolveApiKey(provider, settings) then return nil, "no_key" end
    return provider
end

--- _run for a caller whose callback stands outside generate's own guard: a
--- fault is said, never raised.
function ImageGenerator.runGuarded(st)
    local ok, err = pcall(ImageGenerator._run, st)
    if not ok then
        logger.err("KOAssistant: image generation error:", err)
        showNotice(T(_("Image generation error:\n\n%1"), tostring(err)))
    end
end

--- Draw a recorded prompt again (S7), or the reader's edit of it, with what
--- they picked for this picture (B1084: picture_actions.lua's window, whose
--- buttons start at how the picture was made: who drew it, the model, the
--- Shape, the Detail, the Style and the Layout). Nothing is saved as a
--- setting, and no prompt is written anew but where the reader sees that it
--- will be: `restyle` = "ai", the prompt writer changes the look of the prompt
--- and nothing else (one request), "swap", the style's sentence is changed for
--- the new one's (a plain prompt, no request: restyleFramed), nil, the prompt
--- as it stands, whatever the Style says.
--- The new picture is saved beside the old one. The prompt is stored material:
--- the kinds it carries (promptKinds) are judged for every provider it goes
--- to, required (a written prompt cannot go without what is in it), so Ask
--- asks and Never refuses. spec = { name (the source's file name), entry (its
--- index entry), prompt (the text to draw), edited (it is the reader's edit),
--- restyle, features (the settings with the window's picks over them),
--- start_away (behind the page from its start), back (the window again: a
--- Cancel of the question), plugin, ui, on_viewer_close }.
function ImageGenerator.regenerate(spec, config_table, settings)
    local ok, err = pcall(ImageGenerator._regenerateImpl, spec, config_table, settings)
    if not ok then
        logger.err("KOAssistant: image regeneration error:", err)
        showNotice(T(_("Image generation error:\n\n%1"), tostring(err)))
    end
end

function ImageGenerator._regenerateImpl(spec, config_table, settings)
    local prompt = type(spec.prompt) == "string" and spec.prompt:match("^%s*(.-)%s*$") or ""
    if prompt == "" then
        showNotice(_("The prompt is empty."))
        return
    end
    local PromptWriter = require("koassistant.images.prompt_writer")
    local entry = type(spec.entry) == "table" and spec.entry or {}
    local path = type(entry.book_file) == "string" and entry.book_file or nil
    -- the reader's UI reads the open book's values; a picture without a book
    -- must not borrow them
    local opts = { plugin = spec.plugin, ui = path and spec.ui or nil, on_viewer_close = spec.on_viewer_close,
        start_away = spec.start_away, back = spec.back }
    local features = {}
    for k, v in pairs((config_table and config_table.features) or {}) do features[k] = v end
    for k, v in pairs(spec.features or {}) do features[k] = v end
    features._data_once = nil
    local main_provider = (config_table and config_table.provider)
        or require("koassistant.core.config_helper").mainProvider(features)
    local provider, unavailable = ImageGenerator.effectiveProvider(features, main_provider, settings)
    if not provider then
        showNotice(unavailable == "no_key"
            and _("No API key found for the image generation provider.\n\nPlease add your key in KOAssistant settings.")
            or T(_("The image provider is no longer set up.\n\nPick one under %1."), settingPath("image_gen_provider")))
        return
    end
    local kinds = ImageGenerator.promptKinds(entry)
    local style_text, style_default = PromptWriter.styleText(features)
    local style_was = ImageGenerator.recordedStyle(entry)
    local writer_provider, writer_model
    if spec.restyle == "ai" then writer_provider, writer_model = PromptWriter.target(features, main_provider) end
    local head
    if spec.edited then
        head = ImageGenerator.redrawnSentence("edit")
    elseif spec.restyle then
        head = ImageGenerator.redrawnSentence("style", PromptWriter.lookLabel(features, style_was))
    else
        head = ImageGenerator.redrawnSentence("again")
    end
    local recipients = { provider }
    if writer_provider and writer_provider ~= provider then recipients = { writer_provider, provider } end
    -- Fit my screen fits the screen the picture was drawn for
    local fitted = (ImageGenerator.shapeAndDetail(features)) == "fit" and entry.shape == "fit"
        and type(entry.screen) == "table" and entry.screen or nil
    local st = {
        provider = provider, description = ImageGenerator.subjectOf(spec.name, entry),
        config_table = config_table, settings = settings,
        book_info = path and { file = path, title = entry.book_title } or nil, opts = opts,
        features = features, writer_on = false, recipients = recipients, entries = {}, path = path,
        fixed_prompt = spec.restyle == "swap"
            and ImageGenerator.restyleFramed(prompt, style_text, style_default, style_was) or prompt,
        fixed_head = head,
        fixed_source = type(entry.provenance) == "string" and entry.provenance:match("%S") and entry.provenance or nil,
        fixed_written = ImageGenerator.promptWritten(entry),
        fixed_style = spec.restyle and style_text or style_was,
        restyle = writer_provider and { provider = writer_provider, model = writer_model, style = style_text } or nil,
        kinds = kinds,
        about = type(entry.entries) == "table" and entry.entries or nil,
        screen = fitted,
        stack = ImageGenerator.stackOf(spec.name, entry), from = spec.name,
        -- (what a picture is of does not change when it is drawn again)
        place = entry.place,
    }
    if #kinds == 0 then
        ImageGenerator._run(st)
        return
    end
    local who = ImageGenerator.providerName(provider, opts.plugin, features)
    if #recipients == 2 then
        who = T(_("%1, to restyle the prompt, and to %2, to draw it"),
            ImageGenerator.providerName(writer_provider, opts.plugin, features), who)
    end
    require("koassistant.ui.data_access").withAccess(opts.plugin, nil, {
        features = features, kinds = kinds, providers = recipients, required = true,
        path = path, ui = opts.ui,
        action_name = _("Regenerate"),
        provider_name = who,
        amounts = ImageGenerator.promptAmounts(),
        on_cancel = opts.back,
    }, function() ImageGenerator.runGuarded(st) end)
end

--- Whether the open book can be searched for a picture in the reader's own
--- words (Search the text, B965) by the model that writes its prompt. nil =
--- nothing to search: no book, or not the one that is open. A text on Ask
--- counts as one that can be: Generate asks.
--- @param features table the settings
--- @param book string|nil the picture's book, by its path
--- @param ui table|nil the reader's
--- @param provider string|nil who writes the prompt; nil = as the settings say
--- @param model string|nil
--- @return boolean|nil can, string|nil why not ("provider": it has no tools;
---   "consent": the book's text is on Never)
function ImageGenerator.canSearch(features, book, ui, provider, model)
    if type(book) ~= "string" or not (ui and ui.document and ui.document.file == book) then return nil end
    -- which book is settled above, whatever request the table was last used for
    local own = {}
    for k, v in pairs(features or {}) do own[k] = v end
    own.book_metadata, own.is_book_context, own._xray_entry_book = nil, nil, nil
    if not provider then
        provider, model = require("koassistant.images.prompt_writer").target(own,
            require("koassistant.core.config_helper").mainProvider(own))
    end
    return require("koassistant.tools.book_tool_runner").smartRetrievalAllowed(
        { provider = provider, model = model, features = own }, ui, { offer = true })
end

--- The X-Ray a passage picture's entries come from (B537): the book's own
--- installed X-Ray with its carried entries among its own entries
--- (PromptWriter.withCarried, each carried row naming its book), minus what
--- comes from a book whose text is Never for a provider the material reaches:
--- its rows, its lines on other entries (XrayMerge.neverSourceFiles). Returns
--- that data and ActionCache.parsedXrayFor's answer; nil without an X-Ray.
--- @param path string|nil the book
--- @param features table
--- @param providers table the providers the material reaches
--- @param ui table|nil
function ImageGenerator.pictureXray(path, features, providers, ui)
    local xray = path and require("koassistant.artifacts.action_cache").parsedXrayFor(path) or nil
    if not xray then return nil end
    local XrayMerge = require("koassistant.xray.xray_merge")
    local skip = {}
    for _idx, p in ipairs(providers or {}) do
        for file in pairs(XrayMerge.neverSourceFiles(xray.data, features or {}, p, ui)) do skip[file] = true end
    end
    return require("koassistant.images.prompt_writer").withCarried(xray.data, {
        skip = skip,
        from = require("koassistant.books.book_groups").carriedSourceLabeler(path),
    }), xray
end

-- An answer runs from a dialog's callback, outside generate()'s pcall
local function protected(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        logger.err("KOAssistant: image generation error:", err)
        showNotice(T(_("Image generation error:\n\n%1"), tostring(err)))
    end
end

--- What a run sends and to whom, the question for it, then the run (S5, D12):
--- with the prompt writer on, the text around the passage and the X-Ray
--- descriptions reach two providers (the writer's, which reads them, and the
--- image provider's, whose prompt carries what the writer took from them), so
--- each kind must be allowed for both and one question names both. Kinds on
--- Never are left out (an X-Ray entry to draw is required, so Never refuses).
--- What the reader attached in the chat window (opts.attached, B965) goes the
--- same way: the writer reads it (so there is one for this picture, whatever
--- the setting says), and it is required, being there for this very picture.
--- So is the book's text with Search the text on (opts.search, B965): the
--- question names what is looked up, and the search comes after it (_findScene).
--- opts.back opens the picture's popup again with all it had: after a Cancel,
--- and under a refusal. opts.start_away = the reader started it behind the page
--- (the popup's Generate in background): the same questions, then no window.
function ImageGenerator._askAndRun(provider, description, config_table, settings, book_info, opts)
    local PromptWriter = require("koassistant.images.prompt_writer")
    local Gates = require("koassistant.request.privacy_gates")
    local Attachments = require("koassistant.request.attachments")
    local features = (config_table and config_table.features) or {}
    local plugin = opts.plugin
    -- words = the reader's own words are what to draw, with no passage (B965):
    -- whether the writer reads them is a setting of their own
    local words = opts.words == true
    local attached = type(opts.attached) == "table" and opts.attached or {}
    -- (written: as the popup's Prompt button said it, ImageOptions.writes)
    local writer_on = opts.written
    if writer_on == nil then writer_on = #attached > 0 or PromptWriter.writerOn(features, words) end
    local writer_provider, writer_model
    if writer_on then
        writer_provider, writer_model = PromptWriter.target(features,
            (config_table and config_table.provider) or require("koassistant.core.config_helper").mainProvider(features))
        if opts.writer_pick then
            writer_provider, writer_model = opts.writer_pick.provider, opts.writer_pick.model
        end
        if not writer_provider then writer_on, attached = false, {} end
    end
    -- An attached picture of a page goes to the writer as a picture: a model
    -- that reads none is named before anything is asked or sent (B085)
    local pictures = Attachments.pictures(attached)
    if pictures then
        local _cfg, sent = ImageGenerator.writerConfig(config_table, writer_provider, writer_model, "")
        local function again(pick)
            local own = {}
            for k, v in pairs(opts) do own[k] = v end
            own.writer_pick = pick or opts.writer_pick
            protected(ImageGenerator._askAndRun, provider, description, config_table, settings, book_info, own)
        end
        if require("koassistant.ui.picture_menu").askModel(plugin, {
                provider = writer_provider, model = sent,
                pick = function(p, m) again({ provider = p, model = m }) end,
                anyway = function() again() end,
                on_cancel = opts.back }) then
            return
        end
    end
    local recipients = { provider }
    if writer_on and writer_provider ~= provider then recipients = { writer_provider, provider } end
    local path = book_info and book_info.file
    local search = opts.search == true and words and writer_on
    if search then
        local can, why = ImageGenerator.canSearch(features, path, opts.ui, writer_provider, writer_model)
        if not can and why ~= "consent" then
            -- (another model than the popup's writes this prompt: one that
            -- reads the attached picture of a page, picked just now)
            search = false
            showNotice(_("The chosen model can't search the text, so the picture is drawn from your words."))
        end
    end
    -- The book's own installed X-Ray: the entries the passage or the reader's
    -- note names (the writer reads them, D10; B535: "this is X" brings X), or
    -- the reader's list from the picture popup (B537), or the entry to draw;
    -- stored material, judged by the kinds it was built from. Its carried
    -- entries count too, but none from a book whose text is Never for a
    -- provider here (a pick made before the provider changed included)
    local picture_data, xray = ImageGenerator.pictureXray(path, features, recipients, opts.ui)
    -- (under words sent as typed the entries go along themselves,
    -- buildWordsPrompt)
    local entries = {}
    local with_entries = writer_on or words
    if with_entries and not opts.entry and xray then
        entries = PromptWriter.entriesFor(description, picture_data, nil, opts.note, opts.picked)
    end
    -- The people and things a search finds join them (_findScene), unless the
    -- reader made the list by hand
    local fill = search and xray and not opts.picked_by_hand and #entries < PromptWriter.ENTRIES_MAX
        and picture_data or nil
    -- B486: what the picture shows, recorded with it (the entry drawn, or the
    -- entries the writer read; with the writer off, the ones the passage and
    -- the note name: a record on this device, nothing sent)
    local about
    if opts.entry then
        about = { opts.entry.name }
    elseif xray then
        about = {}
        local list = with_entries and entries
            or PromptWriter.entriesFor(description, picture_data, nil, opts.note)
        for _idx, e in ipairs(list) do about[#about + 1] = e.name end
    end
    local stored = (#entries > 0 or fill) and xray.entry or nil
    if opts.entry then
        -- the entry to draw is stored material whatever happens: no stamps
        -- known reads as made from the book's text (the legacy rule)
        stored = (xray and xray.entry) or {}
    end
    -- The text around, as it would go: the side after the selection cut by
    -- Context Direction and the spoiler clamp first, so nothing is asked for
    -- text that would not be sent
    local window
    if features.image_gen_frame_context ~= false and not opts.entry and type(opts.window) == "table" then
        local prev = type(opts.window.prev) == "string" and opts.window.prev or ""
        local nxt = require("koassistant.request.scope_resolver").limitAfter(
            type(opts.window.next) == "string" and opts.window.next or "", opts.after_limit)
        if prev:match("%S") or nxt:match("%S") then window = { prev = prev, next = nxt } end
    end
    -- (the entry to draw cannot go without its description; the rest can, and
    -- so can the text around, but for what the reader attached, below)
    local kinds, amounts = {}, {}
    local function want(kind, required) kinds[#kinds + 1] = { kind = kind, required = required } end
    if window then
        want("nearby_text", false)
        amounts.nearby_text = _("the text around the passage")
    end
    if stored then
        local stamped = Gates.stampedKinds(stored)
        for _idx, kind in ipairs({ "book_text", "highlights", "annotations" }) do
            if stamped[kind] then want(kind, opts.entry ~= nil) end
        end
        if opts.entry then
            amounts.book_text = _("this entry's description from the book's X-Ray (built from its text)")
        else
            local names, carried = {}, false
            for _idx, e in ipairs(entries) do
                names[#names + 1] = e.name
                carried = carried or e.carried == true
            end
            if #names > 0 then
                amounts.book_text = carried
                    and T(_("the X-Ray descriptions of %1 (made from the text of this book and of the books they are carried from)"),
                        table.concat(names, ", "))
                    or T(_("the X-Ray descriptions of %1 (built from the book's text)"), table.concat(names, ", "))
            end
        end
        amounts.highlights = _("X-Ray descriptions built with your highlights")
        amounts.annotations = _("X-Ray descriptions built with your notes on highlights")
    end
    if search then
        want("book_text", true)
        local looked_up = _("the passages it looks up in this book")
        if fill then
            looked_up = PromptWriter.hasCarried(fill)
                and _("the passages it looks up in this book, and the X-Ray descriptions of who and what is in them (made from its text, or carried from other books)")
                or _("the passages it looks up in this book, and the X-Ray descriptions of who and what is in them (built from its text)")
        end
        amounts.book_text = looked_up .. (amounts.book_text and ("\n\u{2022} " .. amounts.book_text) or "")
    end
    -- The run's own features: an Allow once lands here, never on the shared
    -- config; the book's own style rides on them
    local run_features = ImageGenerator.withBookStyle(features, path, opts.ui)
    -- What is attached and is not allowed yet for everybody who gets it: this
    -- picture's own book's goes into the run's one question; another book's is
    -- asked for by itself, before it, since that book's settings decide (its
    -- answer on a copy of the run's features: an allowance is one book's)
    local own_asked, other_books = Attachments.toAsk(attached, run_features, recipients, path, opts.ui)
    local judged_by = {}
    for _idx, e in ipairs(attached) do judged_by[e] = run_features end
    for _idx, group in ipairs(other_books) do
        group.features = {}
        for k, v in pairs(run_features) do group.features[k] = v end
        for _e, e in ipairs(group.entries) do judged_by[e] = group.features end
    end
    local DataAccess = require("koassistant.ui.data_access")
    local function join(more, lines)
        for _idx, k in ipairs(more or {}) do
            kinds[#kinds + 1] = k
            amounts[k.kind] = lines[k.kind] .. (amounts[k.kind] and ("\n\u{2022} " .. amounts[k.kind]) or "")
        end
    end
    -- An X-Ray entry's text in a passage's place (Generate Image in the window
    -- of that entry's chat, B1060): asked for as the window's Send asks
    local passage_kinds, passage_amounts
    if opts.xray_context then
        passage_kinds, passage_amounts = DataAccess.xrayChatKinds({ _xray_context_prefix = opts.xray_context,
            _xray_chat_kinds = features._xray_chat_kinds, _xray_chat_highlights = features._xray_chat_highlights })
    elseif opts.whole_page then
        -- all the text of a page (B1102): asked for as Translate Page asks
        passage_kinds, passage_amounts = { { kind = "nearby_text", required = true } },
            { nearby_text = _("the text of your current page") }
    end
    join(passage_kinds, passage_amounts)
    local own_kinds, own_amounts, own_shows = DataAccess.attachedKinds(own_asked)
    join(own_kinds, own_amounts)
    -- The looks the reader kept for the people the material describes (B883):
    -- the entry to draw, and the entries that go along. A look goes only
    -- with its entry's description (the run decides, by the same settings).
    local looks = xray and ImageGenerator.looksFor(path, opts.ui, picture_data, opts.entry,
        with_entries and entries or nil) or {}
    local st = {
        provider = provider, description = description, config_table = config_table, settings = settings,
        book_info = book_info, opts = opts, features = run_features, writer_on = writer_on,
        writer_provider = writer_provider, writer_model = writer_model, recipients = recipients,
        entries = entries, stored = stored, window = window, path = path, about = about, looks = looks,
        attached = attached, judged_by = judged_by, passage_kinds = passage_kinds, fill = fill,
        place = ImageGenerator.placeOf(opts.ui, path, opts.passage_at),
    }
    local start = search and ImageGenerator._findScene or ImageGenerator._run
    if #kinds == 0 and #attached == 0 then
        ImageGenerator._run(st)
        return
    end
    local who
    if #recipients == 2 then
        who = T(_("%1, to write the prompt, and to %2, to draw it"),
            ImageGenerator.providerName(writer_provider, plugin), ImageGenerator.providerName(provider, plugin))
    elseif writer_on then
        who = T(_("%1, to write the prompt and to draw it"), ImageGenerator.providerName(provider, plugin))
    else
        who = ImageGenerator.providerName(provider, plugin)
    end
    local action_name = opts.entry and _("Illustrate") or _("Generate Image")
    -- The run, after what a picture of a page shows was said once (it goes by
    -- the text around what you tap, on Allow as shipped: DataAccess)
    local function run()
        -- (a question may have stood for minutes: the network first. A run
        -- started behind the page is in the background list from its first
        -- request on, and a "no" to KOReader's own question about Wi-Fi there
        -- would leave its row for good)
        local function go()
            require("ui/network/manager"):runWhenConnected(function() protected(start, st) end)
        end
        if not DataAccess.pictureNotice(plugin, { records = pictures, provider_name = who,
                action_name = action_name, run_label = _("Generate"), on_cancel = opts.back }, go) then
            go()
        end
    end
    local function askFor(spec, go)
        spec.providers, spec.ui, spec.action_name, spec.provider_name = recipients, opts.ui, action_name, who
        -- declining what can stay out is for this picture only (a book-wide
        -- Never for book text would also stop the book's X-Ray updates)
        spec.decline_once, spec.on_cancel = true, opts.back
        -- (a refusal stands over the picture's popup, which has it all still)
        if opts.back and DataAccess.plan(DataAccess.needsFor(nil, spec)).refused then opts.back() end
        DataAccess.withAccess(plugin, nil, spec, function()
            if spec.has_picture then DataAccess.pictureNoticeSeen(plugin, true) end
            go()
        end)
    end
    local function ask(i)
        local group = other_books[i]
        if group then
            local g_kinds, g_amounts, g_shows = DataAccess.attachedKinds(group.entries)
            askFor({ features = group.features, path = group.path, kinds = g_kinds, amounts = g_amounts, note = g_shows,
                has_picture = Attachments.pictures(group.entries) ~= nil }, function() ask(i + 1) end)
        elseif #kinds > 0 then
            askFor({ features = run_features, path = path, kinds = kinds, amounts = amounts, note = own_shows,
                has_picture = Attachments.pictures(own_asked) ~= nil }, run)
        else
            run()
        end
    end
    ask(1)
end

--- Whether something attached may go to everybody a picture's material
--- reaches: the writer's provider, and the image provider, whose prompt
--- carries what the writer took from it.
--- @param entry table  attachments.lua's
--- @param features table  the run's, with an Allow once on it
function ImageGenerator.attachedAllowed(entry, features, recipients, ui)
    for _idx, p in ipairs(recipients) do
        if not require("koassistant.request.attachments").entryAllowed(entry, features, p, ui) then return false end
    end
    return true
end

--- Search the text for a picture in the reader's own words (B965), between the
--- run's question and the run: the model that writes the prompt looks up in the
--- open book what the words ask for, by the text search's collecting round (its
--- own window, with Stop, and with Skip, which goes on with what is there). It
--- reads up to the reader's page under spoiler protection. What it found goes to
--- the writer with the words (st.found), and the people and things found there
--- join the picture's entries (st.fill). Words that have nothing to do with the
--- book are drawn as they are, said in one line. st = _askAndRun's.
function ImageGenerator._findScene(st)
    local UIManager = require("ui/uimanager")
    local PromptWriter = require("koassistant.images.prompt_writer")
    local features, opts = st.features, st.opts
    local allowed = ImageGenerator.allowedMaterial({ features = features, recipients = st.recipients, path = st.path,
        book = require("koassistant.request.privacy_gates").bookOverrides(st.path, opts.ui), stored = st.stored, text = true })
    if not allowed.text then
        showNotice(_("The book's text can't be sent: your privacy settings keep it from these providers."))
        return
    end
    -- the same picture without a search
    local from_words = {}
    for k, v in pairs(st) do from_words[k] = v end
    from_words.stored = #st.entries > 0 and st.stored or nil

    local task = PromptWriter.sceneTask(st.description, allowed.stored and st.entries or nil,
        ImageGenerator.namedBook(opts, features))
    local cfg = ImageGenerator.writerConfig(st.config_table, st.writer_provider, st.writer_model, PromptWriter.SEARCH_SYSTEM)
    -- its window comes with streaming on, as for every search of the text
    cfg.features.enable_streaming = features.enable_streaming
    cfg.features._suppress_loading_dialog = nil
    cfg.features._tool_reading_scope = opts.spoiler and "current" or "full"
    local history = require("koassistant.request.message_history"):new()
    history:addUserMessage(task)
    cfg.conversation_id = history.conversation_id

    local function done(bundle, info)
        info = info or {}
        if bundle == nil then
            if info.cancelled then return end
            logger.warn("KOAssistant: the text search for a picture failed:", tostring(info.error))
            local dialog
            local function pick(fn, run)
                return function()
                    UIManager:close(dialog)
                    require("ui/network/manager"):runWhenConnected(function() protected(fn, run) end)
                end
            end
            dialog = require("ui/widget/buttondialog"):new{
                title = T(_("Text search failed: %1"), tostring(info.error or _("Unknown error"))),
                buttons = {
                    { { text = _("Try again"), callback = pick(ImageGenerator._findScene, st) } },
                    { { text = _("Draw from your words"), callback = pick(ImageGenerator._run, from_words) },
                      { text = _("Close"), id = "close", callback = function() UIManager:close(dialog) end } },
                },
            }
            UIManager:show(dialog)
            return
        end
        if bundle == "" then
            UIManager:show(require("koassistant.ui.notice"):new{
                text = _("Nothing to look up: drawn from your words"), timeout = 3 })
            ImageGenerator._run(from_words)
            return
        end
        local run = {}
        for k, v in pairs(st) do run[k] = v end
        run.from_words = from_words
        local text = PromptWriter.foundText(bundle)
        run.found = { text = text, how = info.whole_text and "whole"
            or text == PromptWriter.FOUND_NOTHING and "nothing" or "passages" }
        if st.fill then
            run.entries = PromptWriter.sceneEntries(st.entries, run.found.text, st.fill)
            run.looks = ImageGenerator.looksFor(st.path, opts.ui, st.fill, nil, run.entries)
            run.about = {}
            for _idx, e in ipairs(run.entries) do run.about[#run.about + 1] = e.name end
            run.stored = #run.entries > 0 and st.stored or nil
        end
        ImageGenerator._run(run)
    end
    require("koassistant.tools.book_tool_runner").gatherForAction({
        question = task,
        query_fn = require("koassistant.request.gpt_query").query,
        config = cfg, ui = opts.ui, settings = st.settings,
        answer_now = { text = _("Draw now"), hint = _("Skip the rest of the search and draw from what was found") },
        on_complete = function(...) protected(done, ...) end,
    })
end

--- The written or plain prompt for a run whose material the question
--- settled, then the picture. One status window and one Stop for both
--- requests; a writer that fails leaves the plain prompt, said in one line
--- (with something attached, or looked up in the book, the reader is asked:
--- the plain prompt has none of it).
function ImageGenerator._run(st)
    local UIManager = require("ui/uimanager")
    local PromptWriter = require("koassistant.images.prompt_writer")
    local Gates = require("koassistant.request.privacy_gates")
    local features = st.features
    local opts = st.opts
    local provider = st.provider
    local description = st.description
    local book_info = st.book_info
    local settings = st.settings
    local endpoint = imageEndpoint(provider, features)
    if not endpoint then
        -- a custom provider removed, or another provider's address changed,
        -- between the tap and the run
        showNotice(T(_("The image provider is no longer set up.\n\nPick one under %1."), settingPath("image_gen_provider")))
        return
    end
    local api_key = resolveApiKey(provider, settings)
    if not api_key and endpoint.key_required ~= false then
        showNotice(_("No API key found for the image generation provider.\n\nPlease add your key in KOAssistant settings."))
        return
    end
    -- nil for an open server the reader named no model for: it draws with its own
    local resolved_model = resolveImageModel(provider, features)
    local provider_name = ImageGenerator.providerName(provider, opts.plugin, features)
    local Screen = require("device").screen
    -- the screen Fit my screen fits: as it is held now, or the one a picture
    -- drawn as it was made fitted (B880)
    local screen = st.screen or { w = Screen:getWidth(), h = Screen:getHeight() }

    -- What may go: every kind allowed for every provider it reaches (the
    -- question's answer is on the run's features, or the book's own values,
    -- read again here)
    local book_values = st.path and Gates.bookOverrides(st.path, opts.ui) or opts.book_privacy
    local function mayGo(kind)
        for _idx, p in ipairs(st.recipients or { provider }) do
            if not Gates.allows(kind, { features = features, provider = p, book = book_values,
                    once = Gates.onceFor(features, st.path) }) then
                return false
            end
        end
        return true
    end
    -- A picture that is there, changed in the reader's words (B1082,
    -- picture_change.lua's run): the words are the prompt, the picture goes
    -- along, and the new one keeps what the record says of it
    local source = st.source
    if st.fixed_prompt and not (source and source.known_to[provider]) then
        -- a recorded prompt drawn again (S7): the kinds it carries, each
        -- allowed for every provider it goes to (the image provider, and the
        -- writer's when it restyles, S9), or nothing goes; so with a picture
        -- drawn from them, for a provider that never had it
        for _idx, kind in ipairs(st.kinds or {}) do
            if not mayGo(kind) then
                showNotice(source
                    and _("This picture can't be sent: it was drawn from data your privacy settings keep from this provider.")
                    or _("This picture's prompt can't be sent: it carries data your privacy settings keep from this provider."))
                return
            end
        end
    end
    -- an X-Ray entry's text in a passage's place: what it was made from, or
    -- nothing goes; its highlights block, and what a book of the group on
    -- Never gave to it, stay out. A whole page's text goes, or nothing does
    local passage_kinds
    if st.passage_kinds then
        passage_kinds = {}
        for _idx, k in ipairs(st.passage_kinds) do
            if mayGo(k.kind) then
                passage_kinds[#passage_kinds + 1] = k.kind
            elseif k.required then
                showNotice(opts.whole_page
                    and _("The text of this page can't be sent: your privacy settings keep it from these providers.")
                    or _("This entry's description can't be sent: its X-Ray was built from data your privacy settings keep from these providers."))
                return
            end
        end
        if not opts.whole_page then
            description = require("koassistant.request.attachments").xrayChatTextFor(description, features,
                st.recipients, opts.ui)
        end
    end
    -- what the reader attached is there for this picture: all of it, or no run
    -- (but for what a book of the group on Never gave to an attached X-Ray)
    local attached = st.attached and #st.attached > 0 and {} or nil
    for i, e in ipairs(attached and st.attached or {}) do
        if not ImageGenerator.attachedAllowed(e, st.judged_by[e], st.recipients, opts.ui) then
            showNotice(_("What is attached can't be sent: it holds data your privacy settings keep from these providers."))
            return
        end
        attached[i] = require("koassistant.request.attachments").withoutHeld(e, st.judged_by[e], st.recipients, opts.ui)
    end
    local allowed = ImageGenerator.allowedMaterial({
        features = features, recipients = st.recipients, path = st.path,
        book = book_values, window = st.window ~= nil, stored = st.stored,
    })
    -- what a search found in the book (_findScene, which had the text allowed),
    -- and whether anything of its text is in it
    local found = st.found or {}
    local of_text = found.how ~= "nothing" and found.how or nil
    local left_out = {}
    local around_ok = allowed.around
    if st.window and not around_ok then left_out[#left_out + 1] = _("the text around the passage") end
    local stored_ok = allowed.stored
    if st.stored then
        if not stored_ok then
            if opts.entry then
                -- the subject itself cannot go (a refusal the question missed)
                showNotice(_("This entry's description can't be sent: its X-Ray was built from data your privacy settings keep from these providers."))
                return
            end
            left_out[#left_out + 1] = _("the X-Ray descriptions")
        end
    end
    local entries = stored_ok and st.entries or {}
    -- A kept look goes where its entry's description goes, and nowhere else
    local looks = (stored_ok and st.stored) and st.looks or {}
    local look_names = {}
    for _idx, look in ipairs(looks) do look_names[#look_names + 1] = look.name end

    -- The kinds the prompt carries, recorded with the picture (S7); a prompt
    -- drawn again keeps its source's
    local function kindsSent(written)
        if st.fixed_prompt then return st.kinds end
        return ImageGenerator.kindsSent({
            around = around_ok and st.window ~= nil, stored = stored_ok and st.stored or nil,
            entry = opts.entry ~= nil, entries = #entries,
            -- (under the reader's own words the entries go in either way)
            written = written or opts.words == true,
            attached = written and attached or nil,
            passage = passage_kinds,
            found = written and of_text,
        })
    end

    -- The plain prompt: the writer's fallback, and the prompt itself with the
    -- writer off
    local frame_opts = {
        book_metadata = opts.book_metadata, after_limit = opts.after_limit,
        book_info_level = opts.book_info_level, note = opts.note,
        window = around_ok and st.window or nil,
        -- the entry to draw is the first whose look was read (looksFor)
        look = opts.entry and looks[1] and looks[1].name == opts.entry.name and looks[1].text or nil,
        -- what goes along with the reader's own words, and whether the Style
        -- was picked over what they call the picture
        entries = entries, looks = looks, style_over = opts.style_over,
    }
    local function plainPrompt()
        if opts.entry then
            return ImageGenerator.buildEntryPrompt(opts.entry, frame_opts, features)
        end
        if opts.words then
            return ImageGenerator.buildWordsPrompt(description, frame_opts, features)
        end
        return ImageGenerator.buildPrompt(description, frame_opts, features)
    end

    -- Progress window: the tool-status dialog (setText handle + Stop button)
    -- avoids InfoMessage's fire-dismiss_callback-on-any-close trap and gives
    -- the user elapsed-time feedback during the long blocking POST
    local StreamHandler = require("koassistant.request.stream_handler")
    local cancelled = false
    local active_pid  -- reassigned per fork; Stop kills whichever is live
    local writer_cancel  -- the writer request's cancel, while it runs
    local start_ts = os.time()
    local phase_text = ""
    local status, stop_tick
    -- Background (the window's second button; koassistant/ui/background_tasks.lua):
    -- the run goes on with no window, and the reader is told when the picture
    -- is ready. bg.hidden from that tap on; bg.task = this run's task while
    -- the run is on its way; bg.flight = the request on the wire, which a
    -- sleep must be able to stop and send again (bg.sleep, bg.wake). One
    -- table, for the closures below (60 upvalues a function).
    -- A run the reader started behind the page has that tap behind it: it
    -- leaves as its first request goes out (setPhase). Read once: a further
    -- try is asked for in a notice, and has its window.
    local bg = { hidden = false, start_away = opts.start_away }
    opts.start_away = nil
    local function leaveBackground()
        if not bg.task then return end
        local task = bg.task
        bg.task = nil
        task:leave()
    end
    -- The waiting line at the chat window's pace (koassistant/ui/waiting.lua):
    -- an Onyx Boox stopped waking KOReader about 10 s into a picture while
    -- this window redrew every 5 s (frozen until a tap, the picture waiting in
    -- the pipe); the chat and quiz windows, redrawn every 0.4 s, never froze
    -- (B709, #126: such a device sleeps about 5 s after a screen update)
    local Waiting = require("koassistant.ui.waiting")
    local dots = Waiting.dots()
    local function statusText()
        return phase_text .. "\n\n" .. Waiting.line(os.time() - start_ts, dots.getNextFrame())
    end
    local function stopTicker()
        if stop_tick then
            stop_tick()
            stop_tick = nil
        end
    end
    local function cancelRequest()
        cancelled = true
        stopTicker()
        leaveBackground()
        if writer_cancel then pcall(writer_cancel) end
        if active_pid then
            ffiutil.terminateSubProcess(active_pid)
        end
        if status then status.close() end
    end
    -- A sleep that takes the radio with it (BackgroundTasks.onSuspend): the
    -- request on the wire can never complete, so it is stopped and its late
    -- answer ignored; true when something was stopped. bg.wake sends that
    -- step again (the provider may charge for the stopped one as well, which
    -- is why the list counts a task's stops).
    function bg.sleep()
        local flight = bg.flight
        if cancelled or not flight or flight.dropped then return false end
        flight.dropped = true
        if writer_cancel then
            pcall(writer_cancel)
            writer_cancel = nil
        end
        if active_pid then
            ffiutil.terminateSubProcess(active_pid)
            active_pid = nil
        end
        return true
    end
    local function sendToBackground()
        if bg.hidden or cancelled then return end
        -- no room for one more: said by the list, and the run stays in its window
        local task = require("koassistant.ui.background_tasks").add({
            kind = "picture", title = description, started = start_ts, phase = phase_text,
            stop = cancelRequest, sleep = bg.sleep, wake = bg.wake,
        })
        if not task then return end
        bg.hidden, bg.task = true, task
        stopTicker()
        if status then status.close() end
        status = nil
    end
    local function setPhase(text)
        phase_text = text
        if bg.start_away then
            bg.start_away = nil
            sendToBackground()
        end
        if bg.hidden then
            -- no window: the phase is kept for the list of background tasks
            if bg.task then bg.task:setPhase(text) end
            return
        end
        if status then
            status.setText(statusText())
            return
        end
        status = StreamHandler.showToolStatusDialog({
            settings = { large_stream_dialog = false, response_font_size = features.markdown_font_size },
            title = source and _("Changing the picture") or opts.entry and _("Illustrating") or _("Generating image"),
            initial_text = statusText(),
            on_stop = cancelRequest,
            on_background = sendToBackground,
            background_kind = "picture",
        })
        stop_tick = Waiting.tick(function() status.setText(statusText()) end)
    end
    -- What a notice about a run with no window starts with: the reader is in
    -- the book by then and may have more than one picture on its way. That
    -- sentence says the picture failed, so the window's own header ("Image
    -- generation failed:") is not said under it a second time: a refusal's
    -- question, with its rows, stands whole on an e-reader's screen.
    local function backgroundNotice(msg)
        if not bg.hidden then return msg end
        local header = _("Image generation failed:\n\n%1"):match("^(.-)%%1")
        if header and header ~= "" and msg:sub(1, #header) == header then msg = msg:sub(#header + 1) end
        return require("koassistant.ui.background_tasks").failureText("picture", description, msg)
    end

    -- pollSubprocess callbacks run from the UI task queue, outside generate()'s
    -- pcall — guard them so a parsing bug can't crash KOReader
    local function guarded(fn)
        return function(...)
            local cb_ok, cb_err = pcall(fn, ...)
            if not cb_ok then
                stopTicker()
                if status then status.close() end
                leaveBackground()
                logger.err("KOAssistant: image generation callback error:", cb_err)
                showNotice(backgroundNotice(T(_("Image generation error:\n\n%1"), tostring(cb_err))), bg.hidden)
            end
        end
    end
    -- What the sleep stopped, sent again (BackgroundTasks.onNetworkConnected,
    -- or the reader's Resume)
    function bg.wake()
        local flight = bg.flight
        if cancelled or not (flight and flight.dropped) then return end
        guarded(flight.again)()
    end

    -- The run is over: its window closed, no longer among the background tasks
    local function endRun()
        stopTicker()
        if status then status.close() end
        leaveBackground()
    end
    -- One more try the reader asked for in a notice: a new status window and
    -- clock (the process before it is over; the reader is here again, so this
    -- try has its window)
    local function newTry()
        status, cancelled, start_ts, active_pid = nil, false, os.time(), nil
        bg.hidden = false
    end
    -- The notice may have stood for minutes (a reader that slept, Wi-Fi off):
    -- the network first, as every run's start asks, and nothing before it
    local function whenConnected(fn)
        require("ui/network/manager"):runWhenConnected(guarded(fn))
    end
    -- A question that comes with the end of a run
    local function showQuestion(dialog)
        UIManager:show(dialog)
        if bg.hidden then
            -- unasked, as a background run's notices are (ButtonDialog has no
            -- flush_events_on_show): the taps already on their way are dropped
            local Input = require("device").input
            if Input and Input.inhibitInputUntil then Input:inhibitInputUntil(true) end
        end
    end
    -- Report an error
    local function fail(msg)
        endRun()
        if opts.words then
            -- as after a chat message that failed: what was typed is not gone
            msg = msg .. "\n\n" .. _("Your words are kept: open a chat window and tap the gear ⚙, then \"Restore last input\".")
        elseif source then
            msg = msg .. "\n\n" .. _("Your words are kept for the next try.")
        end
        showNotice(backgroundNotice(msg), bg.hidden)
    end

    -- What the failure of a server asked at the reader's word most likely
    -- means, said under its own sentence (B845, B851): nothing at the images
    -- address, or no model named
    local function customHint(message)
        if not endpoint.open then return "" end
        local code = tonumber(tostring(message):match("^HTTP (%d+):"))
        if source then
            return (code == 404 or code == 405 or code == 501)
                and "\n\n" .. _("This server may not be able to change a picture. Another provider or model can be picked for it.") or ""
        end
        if code == 404 or code == 405 or code == 501 then
            return "\n\n" .. T(_("This server may not make images. Another provider can be picked under %1."),
                settingPath("image_gen_provider"))
        end
        if (code == 400 or code == 422) and not resolved_model then
            return "\n\n" .. T(_("No image model is set for this provider. If the server needs one, enter it under %1."),
                settingPath("image_gen_model"))
        end
        return ""
    end

    -- A picture the provider's safety check refused (B844, #129). Where the
    -- prompt writer wrote the prompt, the notice offers one more try with the
    -- people in it described more plainly: a likeness of a well-known
    -- character is the usual cause, and the writer leaves out what makes one
    -- recognizable. It also offers the same prompt to each other image
    -- provider the reader has a key for (B880): Gemini and xAI drew every
    -- prompt OpenAI refused for a likeness (2026-12-08). The reader decides (a
    -- button, never by itself): each is one more picture. The plainer
    -- description once per run, each provider once per run; nothing is saved
    -- as Provider. A refusal of the PROMPT itself (what = "prompt": OpenAI's
    -- input stage, a prompt Gemini blocked) offers the other providers alone:
    -- a plainer description of the people does not change what a passage says.
    local askWriter, draw
    local plainer_tried = false
    local tried = { [provider] = true }
    -- The same prompt drawn by another image provider, for this picture alone
    -- (B880): what the prompt carries asked for that provider as Regenerate
    -- asks it (required, and no Allow once of this run's question carried
    -- over: that question named other providers), then the run goes on with it
    local function tryWith(p, final_prompt, provenance, kinds, written, style, what)
        -- the notice may have stood for minutes: the network first
        require("ui/network/manager"):runWhenConnected(guarded(function()
            if tried[p] then return end
            tried[p] = true
            local function go()
                local refused_by = provider_name
                provider, endpoint = p, imageEndpoint(p, features)
                api_key, resolved_model = resolveApiKey(p, settings), resolveImageModel(p, features)
                provider_name = ImageGenerator.providerName(p, opts.plugin, features)
                newTry()
                if source then
                    -- (the provenance is the first picture's: who made the
                    -- change is on the record)
                    resolved_model = require("koassistant.images.picture_change").modelFor(p, features)
                    draw(final_prompt, provenance, nil, kinds, written, style)
                    return
                end
                draw(final_prompt, (provenance and (provenance .. "\n") or "")
                    .. T(what == "prompt" and _("Sent to %1 after %2 refused the prompt.")
                        or _("Sent to %1 after %2 refused the picture."), provider_name, refused_by),
                    nil, kinds, written, style)
            end
            if #(kinds or {}) == 0 or (source and source.known_to[p]) then
                go()
                return
            end
            require("koassistant.ui.data_access").withAccess(opts.plugin, nil, {
                features = ImageGenerator.withBookStyle(features, st.path, opts.ui),
                kinds = kinds, providers = { p }, required = true, path = st.path, ui = opts.ui,
                action_name = source and _("Change the picture") or opts.entry and _("Illustrate") or _("Generate Image"),
                provider_name = ImageGenerator.providerName(p, opts.plugin, features),
                amounts = source and require("koassistant.images.picture_change").amounts()
                    or ImageGenerator.promptAmounts(),
            }, guarded(go))
        end))
    end
    local function refusedPicture(message, final_prompt, provenance, kinds, written, style, what)
        local plainer = what ~= "prompt" and not plainer_tried and written == true and not st.fixed_prompt
            and st.writer_on == true and st.writer_provider ~= nil
        local others = source and require("koassistant.images.picture_change").others(tried, features, settings)
            or ImageGenerator.otherImageProviders(tried, settings)
        -- the reader's own words are theirs to change: the picture's popup
        -- again, with them in it (opts.back, B965); so are what they asked to
        -- have changed in a picture
        local change = (opts.words or source) and opts.back
        if not plainer and not change and #others == 0 then
            fail(message)
            return
        end
        -- (a background run needs the reader now)
        endRun()
        message = backgroundNotice(message)
        local ButtonDialog = require("ui/widget/buttondialog")
        local dialog
        local why
        if source then
            why = #others > 0 and _("Another provider may make this change.") or nil
        elseif what == "prompt" then
            why = #others > 0 and _("Another provider may draw the same prompt.") or nil
        elseif ImageGenerator.refusedContent(message) then
            -- the message says what the check saw: no guess at a likeness (B971)
            if plainer and #others > 0 then
                why = _("Its prompt can be written again more plainly, or sent as it is to another provider.")
            elseif plainer then
                why = _("Its prompt can be written again more plainly.")
            elseif #others > 0 then
                why = _("Another provider may draw the same prompt.")
            end
        elseif not plainer and #others == 0 then
            why = _("A picture is often refused because it looks like a well-known character from a film or a game.")
        elseif plainer and #others > 0 then
            why = _("A picture is often refused because it looks like a well-known character from a film or a game. Its prompt can be written again more plainly, or sent as it is to another provider.")
        elseif plainer then
            why = _("A picture is often refused because it looks like a well-known character from a film or a game. The prompt can be written again with the people in it described more plainly.")
        else
            why = _("A picture is often refused because it looks like a well-known character from a film or a game. Another provider may draw the same prompt.")
        end
        -- the other providers two to a row: with all five keyed and the
        -- writer's row the notice still stands whole on an e-reader's screen
        local buttons, row = {}, nil
        for _idx, p in ipairs(others) do
            local button = {
                text = T(_("Try with %1"), ImageGenerator.providerName(p, opts.plugin, features)),
                callback = guarded(function()
                    UIManager:close(dialog)
                    tryWith(p, final_prompt, provenance, kinds, written, style, what)
                end),
            }
            if row and #row == 1 then
                row[2] = button
            else
                row = { button }
                buttons[#buttons + 1] = row
            end
        end
        if plainer then
            table.insert(buttons, 1, { {
                    text = _("Try a plainer description"),
                    callback = guarded(function()
                        UIManager:close(dialog)
                        if plainer_tried then return end
                        whenConnected(function()
                            if plainer_tried then return end
                            plainer_tried = true
                            newTry()
                            local keep_text = not PromptWriter.hasNoText(final_prompt)
                            askWriter(st.writer_provider, st.writer_model, PromptWriter.plainerSystemText(keep_text),
                                PromptWriter.restyleMaterial(final_prompt), _("Rewriting the prompt with %1 / %2…"),
                                function(prompt, failure, model_id)
                                    if not prompt then
                                        logger.warn("KOAssistant: image prompt rewrite failed:", tostring(failure))
                                        fail(T(_("The prompt writer failed (%1), so the picture was not tried again."),
                                            PromptWriter.failureText(failure)))
                                        return
                                    end
                                    draw(prompt, (provenance and (provenance .. "\n") or "")
                                        .. T(_("Written again in plainer words by %1 after the image provider refused the picture."),
                                            model_id or "?"),
                                        nil, kinds, true, style)
                                end, keep_text)
                        end)
                    end),
                } })
        end
        local last_row = { {
            text = _("Close"),
            id = "close",
            callback = function() UIManager:close(dialog) end,
        } }
        if change then
            table.insert(last_row, 1, {
                text = _("Change the words…"),
                callback = guarded(function()
                    UIManager:close(dialog)
                    change()
                end),
            })
        end
        buttons[#buttons + 1] = last_row
        dialog = ButtonDialog:new{ title = message .. (why and ("\n\n" .. why) or ""), buttons = buttons }
        showQuestion(dialog)
    end
    -- A run that ended without a prompt, the reader's to go on with: the
    -- choices one to a row, Close beside the last. choices = { { text, fn,
    -- offline = true: it sends nothing } }
    local function askOn(title, choices)
        endRun()
        local dialog
        local buttons = {}
        for _idx, c in ipairs(choices) do
            buttons[#buttons + 1] = { { text = c.text, callback = function()
                UIManager:close(dialog)
                if c.offline then guarded(c.fn)() else whenConnected(c.fn) end
            end } }
        end
        table.insert(buttons[#buttons],
            { text = _("Close"), id = "close", callback = function() UIManager:close(dialog) end })
        dialog = require("ui/widget/buttondialog"):new{ title = backgroundNotice(title), buttons = buttons }
        showQuestion(dialog)
    end
    -- The prompt writer failed with something attached or looked up: the plain
    -- prompt has none of it, so a picture without it is the reader's choice (B965)
    local function writerFailed(why, again, without)
        askOn(T(found.text
            and _("The prompt writer failed (%1), so nothing was drawn: a picture gets what was looked up in the book only through the prompt writer.")
            or _("The prompt writer failed (%1), so nothing was drawn: a picture gets what you attached only through the prompt writer."), why),
            { { text = _("Try again"), fn = again }, { text = _("Draw without it"), fn = without } })
    end
    -- The text looked up does not tell of the scene the words point to:
    -- nothing is made up (B965)
    local function notInText()
        local choices = { { text = _("Draw from your words"), fn = function() ImageGenerator._run(st.from_words) end } }
        if opts.back then
            table.insert(choices, 1, { text = _("Change the words…"), fn = opts.back, offline = true })
        end
        askOn(opts.spoiler
            and _("Nothing was drawn: the AI did not find this in the book's text up to your page. Spoiler protection keeps the later pages out.")
            or _("Nothing was drawn: the AI did not find this in the book's text."), choices)
    end

    -- The picture: the request as the provider takes it (OpenAI-style images
    -- API, or Gemini's generateContent with image output); Fit my screen fits
    -- the screen as it is held now. note = a line above the phase (the
    -- writer's failure); kinds = what the prompt carries, written = the
    -- writer wrote it, style = its style in the prompt's words, for the index
    draw = function(final_prompt, provenance, note, kinds, written, style)
        -- each round's words once, however often the picture was drawn again
        provenance = ImageGenerator.tidyProvenance(provenance)
        -- With who drew it, what Regenerate needs to draw it as it was made
        -- (B880): the Shape, the Detail where the model takes one, the
        -- screen where the Shape fitted it, and what a model picked from
        -- OpenRouter's catalog takes
        local shape, detail = ImageGenerator.shapeAndDetail(features)
        local fitted, graded = screen, ImageGenerator.pictureFacts(provider, resolved_model, features).detail
        -- a changed picture keeps the shape of the one it was made from, and
        -- its prompt; what went out is on the record as a change
        local recorded_prompt = final_prompt
        if source then
            shape, fitted, recorded_prompt = source.shape, source.screen, source.prompt
            graded = require("koassistant.images.picture_change").takesDetail(provider, resolved_model, features)
        end
        local meta = { provider = provider, model = resolved_model, kinds = kinds, written = written, style = style,
            entries = st.about, provider_name = endpoint.open and provider_name or nil,
            shape = shape, screen = shape == "fit" and fitted or nil,
            detail = graded and detail or nil,
            caps = ImageGenerator.catalogCaps(provider, resolved_model, features),
            place = st.place, from = st.from, stack = st.stack, changes = source and source.changes or nil,
            picked = st.picked }
        -- The answer in hand: the picture is decoded, saved and shown on the UI
        -- thread, a few seconds on a slow reader while the clock cannot tick,
        -- so the window says so first
        local function saveAndShow(bytes)
            stopTicker()
            bg.flight = nil
            if bg.hidden then
                -- the reader is in the book: the picture is saved and the
                -- task tells them (a question, or a notice). The list keeps
                -- the finished picture from here; the run is over.
                showImage(bytes, description, opts.on_viewer_close, book_info, recorded_prompt, provenance, meta,
                    opts.on_saved, bg.task)
                bg.task = nil
                return
            end
            setPhase(_("Saving the picture…"))
            UIManager:forceRePaint()
            local time = require("ui/time")
            local t0 = time.now()
            status.close()
            showImage(bytes, description, opts.on_viewer_close, book_info, recorded_prompt, provenance, meta, opts.on_saved)
            logger.dbg("KOAssistant: image saved and shown in", time.to_ms(time.now() - t0), "ms")
        end
        local request
        if source then
            request = require("koassistant.images.picture_change").request(provider, resolved_model, final_prompt,
                features, source)
        else
            request = ImageGenerator.buildRequest(provider, resolved_model, final_prompt, features, screen)
        end
        if not request then
            -- a typed Replicate model ID that is not owner/name (a settings file)
            fail(T(_("The image model ID \"%1\" is not one Replicate takes (owner/name)."), tostring(resolved_model)))
            return
        end
        local request_body_str = BaseHandler.encodeBody(request.body)
        local phase
        if source then
            phase = resolved_model and T(_("Changing the picture with %1 / %2…"), provider_name, resolved_model)
                or T(_("Changing the picture with %1…"), provider_name)
        else
            phase = resolved_model and T(_("Generating image with %1 / %2…"), provider_name, resolved_model)
                or T(_("Generating image with %1…"), provider_name)
        end
        setPhase((note and (note .. "\n\n") or "") .. phase)
        logger.dbg("KOAssistant: image gen request:", provider, resolved_model or "(the server's model)",
            "prompt", #final_prompt, "bytes")
        -- An open server may refuse a field of the request (B845): the child
        -- sends it again without the field the refusal names. So may a
        -- provider refuse the Content Filter's own field (B879): the child
        -- sends the request again without it
        local resend
        if endpoint.open then
            local body = request.body
            resend = function(code, answer, round)
                local again = ImageGenerator.dropRefused(body, code, answer, round)
                return again and BaseHandler.encodeBody(again) or nil
            end
        elseif request.filter_fields then
            resend = function(code, answer, round)
                local again = ImageGenerator.dropRefusedFilter(request, code, answer, round)
                return again and BaseHandler.encodeBody(again) or nil
            end
        end
        -- The request, as a step a sleep can stop and send again (bg.flight)
        local function send()
            local flight = { again = send }
            bg.flight = flight
            local bg_fn = makeBackgroundFn(request.url, api_key, request_body_str, endpoint, request.headers, resend,
                request.fill)
            local pid, parent_read_fd = ffiutil.runInSubProcess(bg_fn, true)
            if not pid then
                fail(_("Failed to start image generation subprocess."))
                return
            end
            active_pid = pid
            pollSubprocess(pid, parent_read_fd, guarded(function(raw)
                -- (a Replicate prediction's head is not logged: its picture's
                -- link is signed in the query)
                logger.dbg("KOAssistant: image gen result:", raw and #raw or 0, "bytes; head:",
                    endpoint.is_replicate and "-" or (raw and raw:sub(1, 120) or "<empty>"))
                if cancelled or flight.dropped then return end
                if bg.flight == flight then bg.flight = nil end
                if not raw or raw == "" then
                    fail(_("Empty response from image generation API."))
                    return
                end
                -- The safety check's refusal: a plainer description can be tried (B844)
                if raw:sub(1, 8) == "REFUSED:" then
                    refusedPicture(T(_("Image generation failed:\n\n%1"), raw:sub(9)), final_prompt, provenance,
                        kinds, written, style)
                    return
                end
                -- The prompt itself refused: another provider may still draw it (B880)
                if raw:sub(1, 15) == "REFUSED_PROMPT:" then
                    refusedPicture(T(_("Image generation failed:\n\n%1"), raw:sub(16)), final_prompt, provenance,
                        kinds, written, style, "prompt")
                    return
                end
                -- Check for error prefix
                if raw:sub(1, 4) == "ERR:" then
                    local hint = endpoint.is_replicate
                        and ImageGenerator.replicateHint(raw:sub(5):match("^HTTP (%d+):")) or customHint(raw:sub(5))
                    fail(T(_("Image generation failed:\n\n%1"), raw:sub(5)) .. hint)
                    return
                end
                if raw:sub(1, 3) ~= "OK:" then
                    -- Subprocess died mid-write; show what we got
                    fail(T(_("Image generation failed:\n\n%1"), raw:sub(1, 200)))
                    return
                end
                -- Strip "OK:" prefix and read the answer: the image's bytes, a link
                -- to it, or the reason there is none
                local result, parse_err, was_refused = ImageGenerator.parseResponse(provider, raw:sub(4))
                if not result then
                    if was_refused then
                        refusedPicture(parse_err, final_prompt, provenance, kinds, written, style, was_refused)
                    else
                        fail(parse_err)
                    end
                    return
                end
                if result.bytes then
                    saveAndShow(result.bytes)
                    return
                end
                -- Download phase: same window, same elapsed clock
                setPhase(_("Downloading generated image…"))
                local image_url, download_key = result.url, nil
                if endpoint.open then
                    -- An open server's link (PR #130): one without a host is on
                    -- the server itself; the key goes along only to that server
                    if image_url:match("^/[^/]") then image_url = endpoint.origin .. image_url end
                    local origin, origin_key = httpOrigin(image_url)
                    if not origin then
                        fail(_("The image server answered with a link that cannot be fetched."))
                        return
                    end
                    if origin_key == endpoint.origin_key then download_key = api_key end
                end
                -- The download, a step of its own for a sleep
                local function download()
                    local dl_flight = { again = download }
                    bg.flight = dl_flight
                    local dl_pid, dl_fd = ffiutil.runInSubProcess(makeDownloadFn(image_url, download_key), true)
                    if not dl_pid then
                        fail(_("Failed to download generated image."))
                        return
                    end
                    active_pid = dl_pid
                    pollSubprocess(dl_pid, dl_fd, guarded(function(dl_raw)
                        if cancelled or dl_flight.dropped then return end
                        if bg.flight == dl_flight then bg.flight = nil end
                        if not dl_raw or dl_raw:sub(1, 4) == "ERR:" then
                            fail(T(_("Image download failed:\n\n%1"), dl_raw and dl_raw:sub(5) or ""))
                            return
                        end
                        if dl_raw:sub(1, 3) ~= "OK:" or #dl_raw <= 3 then
                            fail(_("Image download failed."))
                            return
                        end
                        -- "OK:" prefix + binary
                        saveAndShow(dl_raw:sub(4))
                    end))
                end
                download()
            end))
        end
        send()
    end

    -- One request to the prompt writer (S5, and S9's restyle): its own
    -- system text and material, the phase naming it; on_done(prompt, failure,
    -- model) once (the answer made a prompt by finish(), or the failure).
    -- keep_text = the answer says itself whether the picture has words in it;
    -- pictures = the attached pictures of a page (their records)
    askWriter = function(w_provider, w_model, system, material, phase_fmt, on_done, keep_text, pictures)
        local cfg, model_id = ImageGenerator.writerConfig(st.config_table, w_provider, w_model, system)
        -- a step a sleep can stop and send again (bg.flight)
        local flight = { again = function()
            askWriter(w_provider, w_model, system, material, phase_fmt, on_done, keep_text, pictures)
        end }
        bg.flight = flight
        cfg._register_cancel = function(fn) writer_cancel = fn end
        setPhase(T(phase_fmt, ImageGenerator.providerName(w_provider, opts.plugin), model_id or "?"))
        logger.dbg("KOAssistant: image prompt writer:", w_provider, model_id, "material", #material, "bytes")
        local history = require("koassistant.request.message_history"):new()
        history:addUserMessage(material, nil, pictures)
        -- OpenCode wants its session header, OpenRouter a session id: the
        -- writer's request is a conversation of its own
        cfg.conversation_id = history.conversation_id
        local settled = false
        local function settle(prompt, failure)
            if settled then return end
            settled = true
            -- stopped for a sleep: the step is sent again, and this answer
            -- (the stop's own) is no failure of the writer
            if flight.dropped then return end
            if bg.flight == flight then bg.flight = nil end
            writer_cancel = nil
            if cancelled then return end
            on_done(prompt, failure, model_id)
        end
        local ok_query, query_err = pcall(require("koassistant.request.gpt_query").query, history:getMessages(), cfg,
            guarded(function(success, answer, err)
                if success and type(answer) == "string" and not answer:match("^Error:") then
                    settle(PromptWriter.finish(answer, keep_text))
                else
                    local msg = err or answer
                    settle(nil, type(msg) == "string" and msg:gsub("%s+", " "):sub(1, 120) or nil)
                end
            end), settings)
        if not ok_query then settle(nil, tostring(query_err):sub(1, 120)) end
    end

    -- The Style in effect, as a prompt says it: recorded with a new picture
    -- (S9), also when the reader's own words said how it is made
    local style_now = (PromptWriter.styleText(features))

    if source then
        draw(st.fixed_prompt, source.provenance, nil, kindsSent(), st.fixed_written, st.fixed_style)
        return
    end
    if st.fixed_prompt then
        local function provenanceWith(line)
            return ImageGenerator.regeneratedProvenance(st.fixed_head, line, st.fixed_source)
        end
        local r = st.restyle
        if not r then
            draw(st.fixed_prompt, provenanceWith(nil), nil, kindsSent(), st.fixed_written, st.fixed_style)
            return
        end
        -- a written prompt in another style: the writer rewrites its look
        -- (S9). When that fails nothing is drawn: such a prompt with the new
        -- style's sentence in front of it was drawn in its old style, 6
        -- pictures of 6 (2026-12-25)
        local keep_text = not PromptWriter.hasNoText(st.fixed_prompt)
        local function rewrite()
            askWriter(r.provider, r.model, PromptWriter.restyleSystemText(r.style, keep_text),
                PromptWriter.restyleMaterial(st.fixed_prompt), _("Restyling the prompt with %1 / %2…"),
                function(prompt, failure, model_id)
                    if prompt then
                        draw(prompt, provenanceWith(ImageGenerator.redrawnSentence("restyled", model_id or "?")), nil,
                            kindsSent(), true, r.style)
                        return
                    end
                    logger.warn("KOAssistant: image prompt restyle failed:", tostring(failure))
                    local choices = { { text = _("Try again"), fn = function()
                        newTry()
                        rewrite()
                    end } }
                    if opts.back then
                        choices[2] = { text = _("Back to the settings…"), fn = opts.back, offline = true }
                    end
                    askOn(T(_("The prompt could not be rewritten for the new style (%1), so nothing was drawn."),
                        PromptWriter.failureText(failure)), choices)
                end, keep_text)
        end
        rewrite()
        return
    end
    if not st.writer_on then
        draw(plainPrompt(), nil, nil, kindsSent(false), false, style_now)
        return
    end

    -- The prompt writer (S5): the material the question settled, in tagged
    -- blocks; the title and author per the Book info level and the identity
    -- toggle, the book's Background, the style and the shape
    local book = ImageGenerator.namedBook(opts, features)
    local book_said = book and (book.author and "both" or "title") or nil
    local shape = features.image_gen_shape or "fit"
    local okc, color = pcall(function() return Screen:isColorEnabled() end)
    local grayscale = okc and color == false
    local around
    if around_ok then
        around = { before = st.window.prev, after = st.window.next }
    end
    local background = type(opts.background) == "string" and opts.background:match("%S") and opts.background or nil
    local note = type(opts.note) == "string" and opts.note:match("%S") and opts.note or nil
    local Attachments = require("koassistant.request.attachments")
    local pictures = attached and Attachments.pictures(attached) or nil
    local material = PromptWriter.material({
        attached = attached,
        passage = not opts.entry and not opts.words and description or nil,
        request = opts.words and description or nil,
        entry = opts.entry,
        note = note,
        around = around,
        entries = entries,
        book = book,
        background = background,
        -- (words that say it themselves are what the writer goes by)
        style = (PromptWriter.styleText(features, opts.words and not opts.style_over
            and require("koassistant.images.words_kind").of(description) ~= nil)),
        shape = PromptWriter.shapeLine(shape, ImageGenerator.shapeRatio(shape, screen), grayscale),
        looks = looks,
        found = found.text,
    })
    local system
    if opts.words then
        system = PromptWriter.wordsSystemText({ entries = #entries > 0, book = book ~= nil,
            background = background ~= nil, looks = #looks > 0, spoiler = opts.spoiler,
            attached = attached ~= nil, of_book = st.path ~= nil, found = found.how,
            style_rule = PromptWriter.styleRule(features, true), style_over = opts.style_over })
    else
        system = PromptWriter.systemText({ subject = opts.entry and "entry" or "passage", spoiler = opts.spoiler,
            attached = attached ~= nil, style_rule = PromptWriter.styleRule(features), looks = #looks > 0 })
    end
    local attached_names = attached and Attachments.labels(attached) or nil
    local function write()
        askWriter(st.writer_provider, st.writer_model, system, material, _("Writing the prompt with %1 / %2…"),
            function(prompt, failure, writer_model)
                if failure == "not_told" and found.text then
                    notInText()
                    return
                end
                if prompt then
                    if opts.words then prompt = PromptWriter.withNoText(prompt) end
                    draw(prompt, PromptWriter.provenance({
                        model = writer_model, entry = opts.entry, words = opts.words, around = around ~= nil,
                        entries = entries, book = book_said, background = background ~= nil, note = note ~= nil,
                        left_out = left_out, looks = look_names, attached = attached_names, found = of_text,
                    }), nil, kindsSent(true), true, style_now)
                    return
                end
                local why = PromptWriter.failureText(failure)
                logger.warn("KOAssistant: image prompt writer failed:", tostring(failure))
                local function drawPlain(said)
                    draw(plainPrompt(), PromptWriter.provenance({ failed = why, entry = opts.entry, words = opts.words,
                        left_out = left_out, attached = attached_names, found = of_text }), said, kindsSent(false),
                        false, style_now)
                end
                if attached or found.text then
                    writerFailed(why, function()
                        -- a model that turned out to read no pictures is
                        -- known by now: from the start, which names it
                        if pictures and require("koassistant.request.model_constraints").readsPictures(
                                st.writer_provider, writer_model) == false then
                            ImageGenerator._askAndRun(provider, description, st.config_table, settings, book_info, opts)
                            return
                        end
                        newTry()
                        write()
                    end, function()
                        newTry()
                        drawPlain()
                    end)
                    return
                end
                if opts.entry then
                    drawPlain(T(_("The prompt writer failed (%1); drawing from the entry's description."), why))
                elseif opts.words then
                    drawPlain(T(_("The prompt writer failed (%1); drawing from your words as typed."), why))
                else
                    drawPlain(T(_("The prompt writer failed (%1); drawing from the passage as it is."), why))
                end
            end, opts.words, pictures)
    end
    write()
end

-- A book's title and author as a look request names them: by the pictures'
-- own identity switch and the Book info level, as the prompt writer's
-- material names them
local function lookBook(file, ui, features)
    if features.image_gen_frame_identity == false then return nil end
    local SafeDocSettings = require("koassistant.storage.doc_settings")
    local BookSettings = require("koassistant.books.book_settings")
    local ds = SafeDocSettings.resolve(file, ui)
    local level = BookSettings.resolveBookInfoLevel(ds, features)
    if level == "none" then return nil end
    local props = SafeDocSettings.effectiveProps(ds and ds:readSetting("doc_props"), file, ui, { no_open = true }) or {}
    local author = type(props.authors) == "string" and props.authors:gsub("\n", ", ") or ""
    local meta = BookSettings.applyMetadataOverride({ title = props.title, author = author }, ds) or {}
    if not (type(meta.title) == "string" and meta.title ~= "") then return nil end
    local with_author = level ~= "title" and type(meta.author) == "string" and meta.author ~= ""
    return { title = meta.title, author = with_author and meta.author or nil }
end

--- A look written by the prompt writer's model (B883), on the reader's tap
--- alone: drafted from the person's X-Ray entry (Draft from the book), or,
--- with spec.prompt, pulled out of the prompt of a picture that shows the
--- person (Keep this look…). One request to the Prompt writer setting's
--- model, whatever writes the pictures' prompts; nothing is kept here, the
--- answer goes to spec.on_done for the reader to see, change and save.
--- What it sends is stored material: the entry's description (the kinds its
--- X-Ray was built from) and, for a picture, what that picture's prompt
--- carries (spec.prompt_kinds, promptKinds), asked for the writer's provider
--- and required, as Illustrate asks for the entry it draws.
--- spec = { plugin, ui, file (the book), item, category_key (the entry),
--- prompt, changes (what was changed in that picture since: its record's),
--- prompt_kinds, on_done(text), on_stop() (the reader cancelled the
--- question, stopped the request, or it failed after its notice: the caller
--- puts back what it showed) }.
function ImageGenerator.askLook(spec)
    local PromptWriter = require("koassistant.images.prompt_writer")
    local Gates = require("koassistant.request.privacy_gates")
    local plugin, file, ui = spec.plugin, spec.file, spec.ui
    local function stopped()
        if spec.on_stop then spec.on_stop() end
    end
    if not (plugin and plugin.settings and plugin.configuration and type(file) == "string") then
        showNotice(_("Image generation is not available here."))
        stopped()
        return
    end
    if plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
    local configuration, settings = plugin.configuration, plugin.settings
    local shared = configuration.features or {}
    -- the request's own features: an Allow once lands here, never on the
    -- shared config
    local features = {}
    for k, v in pairs(shared) do features[k] = v end
    local provider, model = PromptWriter.target(features,
        configuration.provider or require("koassistant.core.config_helper").mainProvider(features))
    local entry = PromptWriter.entryMaterial(spec.item, spec.category_key)
    if not (provider and entry and entry.name ~= "") then
        showNotice(_("No AI provider is set up to write the look."))
        stopped()
        return
    end
    local from_picture = type(spec.prompt) == "string" and spec.prompt:match("%S") ~= nil
    -- The entry's description is stored material whatever happens: no stamps
    -- known reads as made from the book's text (the legacy rule)
    local xray = require("koassistant.artifacts.action_cache").parsedXrayFor(file)
    local stamped = Gates.stampedKinds((xray and xray.entry) or {})
    local wanted = {}
    for _idx, kind in ipairs({ "book_text", "highlights", "annotations" }) do
        if stamped[kind] then wanted[kind] = true end
    end
    local amounts = {
        book_text = _("this entry's description from the book's X-Ray (built from its text)"),
        highlights = _("X-Ray descriptions built with your highlights"),
        annotations = _("X-Ray descriptions built with your notes on highlights"),
    }
    if from_picture then
        for _idx, kind in ipairs(type(spec.prompt_kinds) == "table" and spec.prompt_kinds or {}) do
            wanted[kind] = true
        end
        amounts = ImageGenerator.promptAmounts()
        amounts.book_text = _("this picture's prompt and this entry's description from the book's X-Ray (built from the book's text)")
    end
    local kinds = {}
    for _idx, kind in ipairs({ "nearby_text", "book_text", "highlights", "annotations" }) do
        if wanted[kind] then kinds[#kinds + 1] = kind end
    end
    local provider_name = ImageGenerator.providerName(provider, plugin)

    local function send()
        -- every kind allowed for the provider, read again at the send
        local book_values = Gates.bookOverrides(file, ui)
        for _idx, kind in ipairs(kinds) do
            if not Gates.allows(kind, { features = features, provider = provider, book = book_values,
                    once = Gates.onceFor(features, file) }) then
                showNotice(_("This entry's description can't be sent: its X-Ray was built from data your privacy settings keep from this provider."))
                stopped()
                return
            end
        end
        local system, material
        if from_picture then
            local changes = type(spec.changes) == "table" and #spec.changes > 0 and spec.changes or nil
            system = PromptWriter.lookFromPromptSystemText(changes ~= nil)
            material = PromptWriter.lookFromPromptMaterial({ prompt = spec.prompt, changes = changes, entry = entry })
        else
            local BookSettings = require("koassistant.books.book_settings")
            local ds = require("koassistant.storage.doc_settings").resolve(file, ui)
            system = PromptWriter.lookDraftSystemText({ spoiler = BookSettings.resolveSpoilerFree(ds, features) or false })
            material = PromptWriter.lookDraftMaterial({ entry = entry, book = lookBook(file, ui, features) })
        end
        local cfg, model_id = ImageGenerator.writerConfig(configuration, provider, model, system)
        -- One waiting window with a Stop, at the chat window's pace (B709)
        local Waiting = require("koassistant.ui.waiting")
        local dots = Waiting.dots()
        local start_ts = os.time()
        local phase = T(from_picture and _("Reading the look from the prompt with %1 / %2…")
            or _("Drafting the look with %1 / %2…"), provider_name, model_id or "?")
        local function statusText()
            return phase .. "\n\n" .. Waiting.line(os.time() - start_ts, dots.getNextFrame())
        end
        local cancelled, settled = false, false
        local cancel_request, status, stop_tick
        local function closeStatus()
            if stop_tick then
                stop_tick()
                stop_tick = nil
            end
            if status then
                status.close()
                status = nil
            end
        end
        status = require("koassistant.request.stream_handler").showToolStatusDialog({
            settings = { large_stream_dialog = false, response_font_size = features.markdown_font_size },
            title = _("Look in pictures"),
            initial_text = statusText(),
            on_stop = function()
                if settled then return end
                cancelled = true
                closeStatus()
                if cancel_request then pcall(cancel_request) end
                stopped()
            end,
        })
        stop_tick = Waiting.tick(function()
            if status then status.setText(statusText()) end
        end)
        cfg._register_cancel = function(fn) cancel_request = fn end
        logger.dbg("KOAssistant: look request:", provider, model_id, "material", #material, "bytes")
        local history = require("koassistant.request.message_history"):new()
        history:addUserMessage(material)
        cfg.conversation_id = history.conversation_id
        local function settle(look, failure)
            if settled then return end
            settled = true
            closeStatus()
            if cancelled then return end
            if look then
                spec.on_done(look)
                return
            end
            if failure == "none" then
                showNotice(T(_("This picture's prompt does not say how %1 looks."), entry.name))
            else
                logger.warn("KOAssistant: look request failed:", tostring(failure))
                showNotice(T(_("The look could not be written (%1)."), PromptWriter.failureText(failure)))
            end
            stopped()
        end
        -- the answer runs from the request's own callback: a fault in it must
        -- not take the app down, nor leave the waiting window up
        local function guarded(fn)
            return function(...)
                local ok, err = pcall(fn, ...)
                if not ok then
                    closeStatus()
                    logger.err("KOAssistant: look request callback error:", err)
                    showNotice(T(_("Image generation error:\n\n%1"), tostring(err)))
                    -- the box the reader typed in comes back
                    pcall(stopped)
                end
            end
        end
        local ok_query, query_err = pcall(require("koassistant.request.gpt_query").query, history:getMessages(), cfg,
            guarded(function(success, answer, err)
                if success and type(answer) == "string" and not answer:match("^Error:") then
                    settle(PromptWriter.finishLook(answer))
                else
                    local msg = err or answer
                    settle(nil, type(msg) == "string" and msg:gsub("%s+", " "):sub(1, 120) or nil)
                end
            end), settings)
        if not ok_query then guarded(settle)(nil, tostring(query_err):sub(1, 120)) end
    end

    -- (the send runs from a dialog's or the network's callback: a fault in it
    -- is said, and the box the reader typed in comes back)
    local function sendGuarded()
        local ok, err = pcall(send)
        if not ok then
            logger.err("KOAssistant: look request error:", err)
            showNotice(T(_("Image generation error:\n\n%1"), tostring(err)))
            pcall(stopped)
        end
    end
    require("ui/network/manager"):runWhenConnected(function()
        if #kinds == 0 then
            sendGuarded()
            return
        end
        require("koassistant.ui.data_access").withAccess(plugin, nil, {
            features = features, kinds = kinds, providers = { provider }, required = true,
            path = file, ui = ui,
            action_name = _("Look in pictures"),
            provider_name = provider_name, amounts = amounts,
            on_cancel = stopped, on_refused = stopped,
        }, sendGuarded)
    end)
end

--- The request config for the prompt writer: a copy of the configuration on
--- the writer's provider and model, its own system text, no web, no tools, no
--- streaming, reasoning off (D8), its loading dialog left to the image's
--- status window. Returns the config and the model id it sends.
function ImageGenerator.writerConfig(configuration, provider, model, system_text)
    local ModelConstraints = require("koassistant.request.model_constraints")
    local ReasoningPrefs = require("koassistant.request.reasoning_prefs")
    local cfg = {}
    for k, v in pairs(configuration or {}) do cfg[k] = v end
    cfg.features = {}
    for k, v in pairs((configuration and configuration.features) or {}) do cfg.features[k] = v end
    if provider and provider ~= cfg.provider then
        cfg.provider = provider
        cfg.model = nil
    end
    if model then
        cfg.model = model
        -- the per-provider table is shared with the configuration: clone it
        cfg.provider_settings = {}
        for k, v in pairs((configuration and configuration.provider_settings) or {}) do cfg.provider_settings[k] = v end
        local ps = {}
        for k, v in pairs(cfg.provider_settings[cfg.provider] or {}) do ps[k] = v end
        ps.model = model
        cfg.provider_settings[cfg.provider] = ps
    end
    cfg.system = { text = system_text, enable_caching = false }
    cfg.api_params = {}
    cfg.enable_web_search = false
    cfg.features.enable_web_search = false
    cfg.features.enable_streaming = false
    cfg.features._tools_active = false
    cfg.features._suppress_loading_dialog = true
    -- the dictionary popup a lookup came from rides the shared features; the
    -- request's copy has no use for its widget graph
    cfg.features._source_widget = nil
    local sent = ModelConstraints.dispatchModel({ provider = cfg.provider, model = cfg.model, features = cfg.features })
    local decision = ModelConstraints.resolveReasoning(cfg.provider, sent, {
        global_stance = ReasoningPrefs.getStance(cfg.features),
        model_pref = ReasoningPrefs.getModelPref(cfg.features, cfg.provider, sent),
        action_override = { force = "off" },
    })
    cfg.api_params._reasoning = decision
    ModelConstraints.applyReasoningParams(cfg.provider, cfg.api_params, decision)
    return cfg, sent
end

return ImageGenerator
