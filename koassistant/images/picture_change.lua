--[[--
Changing a picture that is there (B1082): the reader says what should be
different, and the image model gets those words and the picture itself, so
that the rest of it stays as it is. Drawing a prompt again makes another
picture; this keeps the one that is there. The old picture stays too: the
changed one is saved beside it, and its record says what was asked for
(ImageGenerator.recordImage: from, stack, changes).

The words go as the reader typed them, with nothing around them: framed in a
sentence of ours they did no better (18 pictures of 18 right either way, on
six models; five changes one after another held on two of them; 2026-12-25).

What is here: which models take a picture (can), which one a provider changes
with (modelFor), who can be asked (providers, start), the request (request)
and the run (run), which is ImageGenerator's own: one window with a Stop and
Background, one way of saving. What the reader sees before it is
picture_actions.lua's.

Each provider has a place of its own for the picture (the providers' docs,
2026-12-25; a change was drawn through each of them but xAI, which is docs
alone):
  openai      its edits address, `images`
  xai         its edits address, `image`; its page shows the model, the words
              and the picture and nothing else, so nothing else goes
  gemini      a part of the message, before the words
  openrouter  `input_references`, at the address that draws
  replicate   an input of the model's own (replicate_models.lua: change)
  any other   a form with the file in it, at the images address's edits
              (the images API's first shape, which the servers that follow
              it read)

@module koassistant.images.picture_change
]]

local mime = require("mime")
local logger = require("koassistant.core.logger")
local ImageGenerator = require("koassistant.images.image_generator")
local ModelLists = require("koassistant.request.model_lists")
local _ = require("koassistant.core.gettext")

local PictureChange = {}

-- A picture goes as its file has it up to this size (NanoGPT takes 4 MB
-- encoded, and encoding adds a third); a larger one, and one that is neither
-- PNG nor JPEG, goes as a JPEG no longer than LONG_SIDE
PictureChange.MAX_BYTES = 3 * 1000 * 1000
PictureChange.LONG_SIDE = 2048

-- A server whose image model is the ID the reader types: the model a change
-- goes to there until they type one for that. It must be one a change was
-- drawn with: many models there take a picture without an error and draw a new
-- one. NanoGPT's was tried on 2026-12-25
local CHANGE_MODELS = { nanogpt = "qwen-image-2.1/edit" }

local function filled(text)
    return type(text) == "string" and text:find("%S") and text ~= "default" and text or nil
end

--- The setting that keeps the model ID typed for changes at a server.
function PictureChange.modelKey(provider)
    return "image_gen_change_model_" .. tostring(provider)
end

--- Whether an image model takes a picture and changes it: true, false, or nil
--- where nobody knows before it is tried (a server's typed model, a model
--- picked from OpenRouter's catalog before its list was kept). Pure.
function PictureChange.can(provider, model, features)
    if provider == "replicate" then
        -- (which of a typed model's inputs a picture goes in is not known, and
        -- Replicate says nothing of one it does not know: it cannot be asked)
        local listed = ImageGenerator.replicateModel(model)
        return listed ~= nil and listed.change ~= nil
    elseif provider == "openrouter" then
        return ImageGenerator.pictureFacts(provider, model, features).references
    elseif provider == "xai" then
        -- its page on changes names 2.0 alone
        return model == "grok-imagine-image-2.0" or nil
    elseif provider == "openai" or provider == "gemini" then
        for _idx, id in ipairs(ModelLists.getImageModels(provider) or {}) do
            if id == model then return true end
        end
        return nil
    end
    return CHANGE_MODELS[provider] ~= nil and CHANGE_MODELS[provider] == model or nil
end

--- The settings as they describe a model: what one picked from OpenRouter's
--- catalog takes is kept there for the picked one alone, and a picture's own
--- record keeps it for the one that drew it. Pure.
function PictureChange.featuresFor(model, features, entry)
    local caps = type(entry) == "table" and entry.caps
    if not model or type(caps) ~= "table" or caps.model ~= model then return features or {} end
    local out = {}
    for k, v in pairs(features or {}) do out[k] = v end
    out.image_gen_openrouter_caps = caps
    return out
end

-- The model that drew a picture, when this provider did
local function madeWith(provider, entry)
    return type(entry) == "table" and entry.provider == provider and filled(entry.model) or nil
end

-- The model the settings draw with at a provider; nil = a server's own
local function pickedModel(provider, features)
    return ModelLists.resolveImageModel(provider, features and features["image_gen_model_" .. provider])
end

--- The models a change can be asked of at a provider, as a list shows them:
--- the ones known to change a picture in the provider's own order, then the
--- one the settings draw with and the one that drew the picture, where nobody
--- knows whether they can. At a server whose model is a typed ID: the ID typed
--- for changes, the one tried there, then those two. Second value: such a
--- server (another ID can be typed, or none named). Pure.
--- @return table models, boolean typed
function PictureChange.choices(provider, features, entry)
    features = features or {}
    local listed = ModelLists.getImageModels(provider)
    local out, seen = {}, {}
    local function add(model, unknown_too)
        if not model or seen[model] then return end
        local can = PictureChange.can(provider, model, PictureChange.featuresFor(model, features, entry))
        if can or (unknown_too and can == nil) then
            seen[model] = true
            out[#out + 1] = model
        end
    end
    if listed then
        for _idx, model in ipairs(listed) do add(model) end
    else
        add(filled(features[PictureChange.modelKey(provider)]), true)
        add(CHANGE_MODELS[provider])
    end
    add(pickedModel(provider, features), true)
    add(madeWith(provider, entry), true)
    return out, listed == nil
end

--- The model a provider changes a picture with unless the reader picks one:
--- the one that drew it when that one can, else the one the settings draw
--- with, else the provider's own for changes, else its first that can. At a
--- server whose model is a typed ID: the ID typed for changes, else the one
--- tried there, else the one that drew the picture or that the settings name,
--- else none (the server's own). Second value: whether it is known to change
--- pictures. false = this provider has none. Pure.
--- @param entry table|nil the picture's record
--- @return string|nil|false model, boolean known
function PictureChange.modelFor(provider, features, entry)
    features = features or {}
    local made_with, picked = madeWith(provider, entry), pickedModel(provider, features)
    local function can(model)
        return model ~= nil
            and PictureChange.can(provider, model, PictureChange.featuresFor(model, features, entry)) == true
    end
    local listed = ModelLists.getImageModels(provider)
    if not listed then
        local model = filled(features[PictureChange.modelKey(provider)]) or CHANGE_MODELS[provider]
            or made_with or picked
        return model, can(model)
    end
    if can(made_with) then return made_with, true end
    if can(picked) then return picked, true end
    local best
    for _idx, id in ipairs(listed) do
        local first = provider == "replicate" and (ImageGenerator.replicateModel(id).change or {}).first
        if can(id) and (first or not best) then best = id end
    end
    return best or false, best ~= nil
end

--- Who can be asked to change a picture: the image providers with a key that
--- have a model for it, in the settings' order, then the server the reader
--- picked as Provider (the one rule: such a server is asked only as a pick).
function PictureChange.providers(features, main_provider, settings)
    local out = {}
    for _idx, p in ipairs(ImageGenerator.keyedProviders(settings)) do
        if PictureChange.modelFor(p, features) ~= false then out[#out + 1] = p end
    end
    local drawing = ImageGenerator.effectiveProvider(features, main_provider, settings)
    if drawing and ImageGenerator.openEndpoint(drawing, features) then out[#out + 1] = drawing end
    return out
end

--- Who changes a picture unless the reader picks another: who drew it, else
--- the provider the settings draw with, else the first that can.
--- @return string|nil provider, string|nil model, boolean known
function PictureChange.start(entry, features, main_provider, settings)
    entry = type(entry) == "table" and entry or {}
    local order = {}
    order[#order + 1] = (ImageGenerator.madeBy(entry, features, settings))
    order[#order + 1] = (ImageGenerator.effectiveProvider(features, main_provider, settings))
    for _idx, p in ipairs(PictureChange.providers(features, main_provider, settings)) do order[#order + 1] = p end
    for _idx, p in ipairs(order) do
        local model, known = PictureChange.modelFor(p, features, entry)
        if model ~= false then return p, model, known end
    end
    return nil
end

--- Whether Detail says anything to this model when it changes a picture. Pure.
function PictureChange.takesDetail(provider, model, features, entry)
    return provider ~= "xai" and ImageGenerator.pictureFacts(provider, model,
        PictureChange.featuresFor(model, features, entry)).detail == true
end

-- ---------------------------------------------------------------------------
-- The picture's bytes
-- ---------------------------------------------------------------------------

-- What a picture file is by its first bytes, for the two kinds every provider
-- takes; nil for any other
local function kindOf(head)
    if head:sub(1, 3) == "\255\216\255" then return "image/jpeg" end
    if head:sub(1, 8) == "\137PNG\r\n\26\n" then return "image/png" end
    return nil
end

local function readFile(path, length)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read(length or "*a")
    f:close()
    return data
end

-- (each request's own: two may be on their way at once)
local sent_count = 0

-- The picture as a JPEG no longer than LONG_SIDE, for the forked child that
-- sends it. The file it is written to is a thumbnail of no picture: one left
-- behind goes when the gallery is opened (sweepThumbnails)
local function smaller(path, temp)
    local ok, data = pcall(function()
        local RenderImage = require("ui/renderimage")
        local lfs = require("libs/libkoreader-lfs")
        local bb = RenderImage:renderImageFile(path, false)
        if not bb then return nil end
        local w, h = bb:getWidth(), bb:getHeight()
        local scale = math.min(1, PictureChange.LONG_SIDE / math.max(w, h))
        if scale < 1 then
            bb = RenderImage:scaleBlitBuffer(bb, math.max(1, math.floor(w * scale + 0.5)),
                math.max(1, math.floor(h * scale + 0.5)))
        end
        local dir = temp:match("^(.*)/")
        if not lfs.attributes(dir, "mode") then lfs.mkdir(dir) end
        bb:writeJPG(temp, 90)
        bb:free()
        return readFile(temp)
    end)
    os.remove(temp)
    if not ok then logger.warn("KOAssistant: a picture to change was not encoded:", data) end
    return ok and data and data ~= "" and data or nil
end

--- What a request needs to know of the picture before it is read: { path, mime
--- (as it will be sent), as_is (the file's own bytes go), temp }, nil when the
--- file is gone. The bytes are read in the forked child alone, so the app never
--- holds them.
function PictureChange.source(path)
    local head = readFile(path, 12)
    if not head or #head < 12 then return nil end
    local size = require("libs/libkoreader-lfs").attributes(path, "size") or 0
    local kind = kindOf(head)
    local as_is = kind ~= nil and size <= PictureChange.MAX_BYTES
    sent_count = sent_count + 1
    return {
        path = path,
        mime = as_is and kind or "image/jpeg",
        as_is = as_is,
        temp = ImageGenerator.thumbnailPath(path:match("([^/]+)$") .. ".sending" .. sent_count),
    }
end

--- The same of a part of a page of the book (Select from Page Image): it is no
--- file, its bytes are this session's (pictures.lua). nil once they are gone.
function PictureChange.pickedSource(record)
    local data = require("koassistant.request.pictures").get(record)
    return data and { data = data, mime = record.mime, ratio = record.w / record.h } or nil
end

-- The bytes to send (the child's), nil when they cannot be read
local function bytesOf(source)
    if source.data then return source.data end
    if source.as_is then return readFile(source.path) end
    return smaller(source.path, source.temp)
end

-- The picture's width over its height: for a model that has no word for "as
-- the picture is". nil when it cannot be read
local function ratioOf(source)
    if source.ratio then return source.ratio end
    local ok, ratio = pcall(function()
        local bb = require("ui/renderimage"):renderImageFile(source.path, false)
        local out = bb and bb:getWidth() / bb:getHeight()
        if bb then bb:free() end
        return out
    end)
    return ok and ratio or nil
end

-- ---------------------------------------------------------------------------
-- The request
-- ---------------------------------------------------------------------------

-- The images address's other half: where a picture is changed
local function editsUrl(url)
    return (url:gsub("/generations$", "/edits"))
end

-- A form's fields in one order, the picture last
local FORM_FIELDS = { "model", "prompt", "n", "quality", "output_format", "response_format" }

local function formBody(boundary, fields, source, data)
    local parts = {}
    for _idx, name in ipairs(FORM_FIELDS) do
        if fields[name] ~= nil then
            parts[#parts + 1] = "--" .. boundary .. "\r\nContent-Disposition: form-data; name=\"" .. name
                .. "\"\r\n\r\n" .. tostring(fields[name]) .. "\r\n"
        end
    end
    parts[#parts + 1] = "--" .. boundary .. "\r\nContent-Disposition: form-data; name=\"image\"; filename=\"picture."
        .. (source.mime == "image/png" and "png" or "jpg") .. "\"\r\nContent-Type: " .. source.mime .. "\r\n\r\n"
    parts[#parts + 1] = data
    parts[#parts + 1] = "\r\n--" .. boundary .. "--\r\n"
    return table.concat(parts)
end

-- A word that stands for the picture until the child puts it in: none that is
-- in the reader's words
local function markFor(words, mark)
    while words:find(mark, 1, true) do mark = mark .. "x" end
    return mark
end

--- The request that changes a picture: buildRequest's for the same provider and
--- model (Detail, the Content Filter, the key's header), with no shape, since
--- the picture has one, and the picture where that provider wants it. What
--- stands in the body for the picture is a short mark; `fill(body as text)`,
--- run in the forked child, gives the body that goes out (or nil and why).
--- @param source table PictureChange.source's
--- @return table|nil request nil where the provider or the model cannot be asked
function PictureChange.request(provider, model, words, features, source)
    local own = {}
    for k, v in pairs(features or {}) do own[k] = v end
    own.image_gen_shape = "auto"
    words = require("koassistant.request.scope_resolver").utf8Repair(words)
    local request = ImageGenerator.buildRequest(provider, model, words, own)
    if not request then return nil end
    local body = request.body
    local mark = markFor(words, "koa-picture-to-change")
    local url = "data:" .. source.mime .. ";base64," .. mark
    if provider == "openai" then
        request.url = editsUrl(request.url)
        body.images = { { image_url = url } }
    elseif provider == "xai" then
        request.url = editsUrl(request.url)
        request.body = { model = model, prompt = words, image = { url = url, type = "image_url" } }
    elseif provider == "gemini" then
        table.insert(body.contents[1].parts, 1, { inlineData = { mimeType = source.mime, data = mark } })
    elseif provider == "openrouter" then
        body.input_references = { { type = "image_url", image_url = { url = url } } }
    elseif provider == "replicate" then
        local change = (ImageGenerator.replicateModel(model) or {}).change
        if not change then return nil end
        if change.list then
            body.input[change.field] = { url }
        else
            body.input[change.field] = url
        end
        body.input.aspect_ratio = change.ratio
            or ImageGenerator.nearestRatio(provider, model, own, ratioOf(source))
    else
        request.url = editsUrl(request.url)
        local boundary = markFor(words, "koa" .. os.time() .. "x" .. math.random(100000, 999999))
        request.headers = request.headers or {}
        request.headers["Content-Type"] = "multipart/form-data; boundary=" .. boundary
        request.fill = function()
            local data = bytesOf(source)
            if not data then return nil, _("The picture could not be read.") end
            -- (request.body as it is by then: a field the server refused is
            -- out of it at a second send)
            return formBody(boundary, request.body, source, data)
        end
        return request
    end
    request.fill = function(text)
        local data = bytesOf(source)
        if not data then return nil, _("The picture could not be read.") end
        local from, to = text:find(mark, 1, true)
        return text:sub(1, from - 1) .. (mime.b64(data)) .. text:sub(to + 1)
    end
    return request
end

-- ---------------------------------------------------------------------------
-- The run
-- ---------------------------------------------------------------------------

--- What a picture carries of the reader's own, in the data question's words.
function PictureChange.amounts()
    return {
        nearby_text = _("what this picture shows from the book's pages"),
        book_text = _("what this picture shows from X-Ray descriptions or saved results made from the book's text"),
        highlights = _("what this picture shows from X-Ray descriptions or saved results made with your highlights"),
        annotations = _("what this picture shows from X-Ray descriptions or saved results made with your notes"),
        notebook = _("what this picture shows from your notebook"),
    }
end

-- Who has had this picture, or one it was made from: what it shows is no news
-- to them, so nothing is asked before it goes there (WindowChat.knownTo's
-- rule, for pictures)
local function knownTo(entry)
    local known, index = {}, nil
    local steps = 0
    while type(entry) == "table" and steps < 50 do
        if type(entry.provider) == "string" then known[entry.provider] = true end
        if type(entry.from) ~= "string" then break end
        index = index or ImageGenerator.readIndex()
        entry = index[entry.from]
        steps = steps + 1
    end
    return known
end

local function notice(text)
    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{ text = text })
end

--- Change a picture. spec = { name (its file name), entry (its index entry, nil
--- for a picture without one), record (a part of a page of the book in place of
--- a picture's file: pictures.lua's; the entry then says what is known of it),
--- words (what should be different), provider,
--- model (nil = the server's own), detail (each for this picture alone: the
--- settings stay as they are), plugin, ui (the reader's when the picture's book
--- is open), on_saved(path), on_viewer_close, back (the box again, with the
--- words in it) }. What it carries of the book was asked for when it was drawn;
--- it is asked again only for a provider that never had it.
function PictureChange.run(spec, config_table, settings)
    local source
    if spec.record then
        source = PictureChange.pickedSource(spec.record)
    else
        source = PictureChange.source(ImageGenerator.getImagesDir() .. "/" .. tostring(spec.name))
    end
    if not source then
        notice(_("The picture is no longer there."))
        return
    end
    local entry = type(spec.entry) == "table" and spec.entry or {}
    local path = type(entry.book_file) == "string" and entry.book_file or nil
    local provider = spec.provider
    local features = {}
    for k, v in pairs(PictureChange.featuresFor(spec.model, config_table and config_table.features, entry)) do
        features[k] = v
    end
    features._data_once = nil
    -- (false = the server's own model: a missing one would be the list's default)
    features["image_gen_model_" .. provider] = spec.model or false
    features.image_gen_detail = spec.detail or features.image_gen_detail
    local changes = {}
    for _idx, words in ipairs(type(entry.changes) == "table" and entry.changes or {}) do changes[#changes + 1] = words end
    changes[#changes + 1] = spec.words
    local kinds = ImageGenerator.promptKinds(entry)
    local known = knownTo(entry)
    source.name = spec.name
    source.words = spec.words
    source.changes = changes
    source.known_to = known
    -- what the new picture's record keeps of this one's
    source.prompt = type(entry.prompt) == "string" and entry.prompt or ""
    source.provenance = type(entry.provenance) == "string" and entry.provenance or nil
    source.shape, source.screen = entry.shape, entry.screen
    local st = {
        provider = provider, config_table = config_table, settings = settings,
        description = ImageGenerator.subjectOf(spec.name, entry),
        book_info = path and { file = path, title = entry.book_title } or nil,
        -- (the reader's UI reads the open book's values: none of them for a
        -- picture without a book)
        opts = { plugin = spec.plugin, ui = path and spec.ui or nil, on_viewer_close = spec.on_viewer_close,
            on_saved = spec.on_saved, back = spec.back },
        features = features, writer_on = false, recipients = { provider }, entries = {}, path = path,
        source = source, kinds = kinds,
        fixed_prompt = spec.words,
        fixed_written = ImageGenerator.promptWritten(entry),
        fixed_style = type(entry.style) == "string" and entry.style or nil,
        about = type(entry.entries) == "table" and entry.entries or nil,
        place = entry.place, picked = entry.picked,
    }
    -- (a part of a page is no picture of the gallery)
    if not spec.record then st.stack, st.from = ImageGenerator.stackOf(spec.name, entry), spec.name end
    local function go() ImageGenerator.runGuarded(st) end
    if #kinds == 0 or known[provider] then return go() end
    local DataAccess = require("koassistant.ui.data_access")
    if spec.record then
        -- asked for, and told about once, as every image of a page is
        if not DataAccess.askForMessage(spec.plugin, {
                features = features, provider = provider, path = path, ui = spec.ui, kinds = {}, amounts = {},
                action_name = _("Change the picture"), run_label = _("Change"), on_cancel = spec.back,
                provider_name = ImageGenerator.providerName(provider, spec.plugin, features),
            }, { records = { spec.record }, path = path }, go) then
            go()
        end
        return
    end
    DataAccess.withAccess(spec.plugin, nil, {
        features = features, kinds = kinds, providers = { provider }, required = true,
        path = path, ui = st.opts.ui,
        action_name = _("Change the picture"),
        provider_name = ImageGenerator.providerName(provider, spec.plugin, features),
        amounts = PictureChange.amounts(),
        on_cancel = spec.back,
    }, go)
end

--- The image providers a refused change can be asked of instead: those with a
--- key that have a model for it, minus those `tried` (a set) in the run.
function PictureChange.others(tried, features, settings)
    local out = {}
    for _idx, p in ipairs(ImageGenerator.otherImageProviders(tried, settings)) do
        if PictureChange.modelFor(p, features) ~= false then out[#out + 1] = p end
    end
    return out
end

return PictureChange
