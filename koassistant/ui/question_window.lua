--[[
A question with its answers under it: the ONE window of the Setup Wizard
(B1063), and of the backups (backup_windows.lua). A bold heading, how far
along the reader is, a few lines of text, then the answers.

KOReader's ButtonDialog does the window itself: its width, the tap outside and
Back, a long list that scrolls, and the arrow keys of a reader without a touch
screen (this can be the first thing they see of the plugin). This file draws
what stands between the heading and the buttons, and closes the window before
an answer runs.

A KOReader from before that dialog told how wide such a part may be (2025.08)
gets the same words as one text under the heading.

A chain of questions stands on a plain page of its own (page).
]]

local QuestionWindow = {}

-- The faces and the greys are the ones of the plugin's option popups (the
-- X-Ray creation form, the scope popup)
local TEXT_FACE, FACT_FACE, NOTE_FACE = { "cfont", 20 }, { "cfont", 18 }, { "cfont", 16 }
local SAMPLE_FACE = { "cfont", 26 }

-- Where the windows of a chain begin, in shares of the screen's height
local TOP = 0.12

local function paragraphs(text)
    if type(text) == "table" then return text end
    return { text }
end

-- The answers as KOReader's buttons. One tap is one answer: the window closes
-- first, and whatever is tapped after that does nothing.
-- @param shown function the window, once it is there
-- @return table the button rows, function once(fn)
local function buttonRows(spec, close, shown)
    local answered = false
    local function once(fn)
        return function()
            if answered then return end
            answered = true
            if fn then fn() end
        end
    end
    local rows = {}
    for _idx, row in ipairs(spec.rows or {}) do
        local out = {}
        for _j, item in ipairs(row) do
            local text = item.text
            if item.on ~= nil then text = (item.on and "● " or "○ ") .. text end
            local button = { text = text, id = item.id, align = item.align, hold_callback = item.hold }
            if item.quiet then button.font_bold = false end
            if item.stays then
                button.callback = function() item.run(shown()) end
            else
                local run = once(item.run)
                button.callback = function()
                    close()
                    run()
                end
            end
            out[#out + 1] = button
        end
        rows[#rows + 1] = out
    end
    return rows, once
end

--- The words between the heading and the answers, as one text: for a KOReader
--- that takes no widget there, and for whoever looks for them (dialog.text).
--- Pure.
function QuestionWindow.words(spec)
    local lines = {}
    -- (a sample with a font of its own would be empty boxes here)
    if spec.sample and not spec.sample.face then lines[#lines + 1] = spec.sample.text end
    for _idx, text in ipairs(paragraphs(spec.text)) do lines[#lines + 1] = text end
    for _idx, fact in ipairs(spec.facts or {}) do
        lines[#lines + 1] = "• " .. fact[1] .. ": " .. (tostring(fact[2]):gsub("\n", ", "))
    end
    for _idx, text in ipairs(paragraphs(spec.after)) do lines[#lines + 1] = text end
    if spec.note then lines[#lines + 1] = spec.note end
    return table.concat(lines, "\n")
end

--- Answers two to a row, added under the rows there are. Pure.
function QuestionWindow.addPairs(rows, items)
    for i = 1, #items, 2 do rows[#rows + 1] = { items[i], items[i + 1] } end
    return rows
end

-- How far along: one short bar for each question, black up to this one
local function progressBar(step, width)
    local Blitbuffer = require("ffi/blitbuffer")
    local Geom = require("ui/geometry")
    local LineWidget = require("ui/widget/linewidget")
    local Size = require("ui/size")
    local gap = Size.padding.default
    local n = math.max(1, step.of)
    local w = math.floor((width - gap * (n - 1)) / n)
    local bar = require("ui/widget/horizontalgroup"):new{}
    for i = 1, n do
        if i > 1 then bar[#bar + 1] = require("ui/widget/horizontalspan"):new{ width = gap } end
        bar[#bar + 1] = LineWidget:new{
            background = i <= step.at and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_LIGHT_GRAY,
            dimen = Geom:new{ w = w, h = require("device").screen:scaleBySize(3) },
        }
    end
    return bar
end

-- Label and value lines: what is set, the labels in grey and all of one width
local function factLines(facts, width)
    local Blitbuffer = require("ffi/blitbuffer")
    local Font = require("ui/font")
    local Size = require("ui/size")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local TextWidget = require("ui/widget/textwidget")
    local face = Font:getFace(FACT_FACE[1], FACT_FACE[2])
    local label_w = 0
    for _idx, fact in ipairs(facts) do
        local label = TextWidget:new{ text = fact[1], face = face }
        label_w = math.max(label_w, label:getSize().w)
        label:free()
    end
    label_w = math.min(label_w + 1, math.floor(width * 0.45))
    local gap = Size.padding.large
    local lines = require("ui/widget/verticalgroup"):new{ align = "left" }
    for i, fact in ipairs(facts) do
        if i > 1 then lines[#lines + 1] = require("ui/widget/verticalspan"):new{ width = Size.padding.small } end
        -- alone in its column a value begins with a capital letter
        local value = tostring(fact[2])
        if not fact.as_is then value = value:gsub("^%l", string.upper) end
        lines[#lines + 1] = require("ui/widget/horizontalgroup"):new{ align = "top",
            TextBoxWidget:new{ text = fact[1], face = face, width = label_w, fgcolor = Blitbuffer.COLOR_DARK_GRAY },
            require("ui/widget/horizontalspan"):new{ width = gap },
            TextBoxWidget:new{ text = value, face = face, width = width - label_w - gap },
        }
    end
    return lines
end

-- Everything between the heading and the answers, `width` wide
local function body(spec, width)
    local Blitbuffer = require("ffi/blitbuffer")
    local Font = require("ui/font")
    local Size = require("ui/size")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local group = require("ui/widget/verticalgroup"):new{ align = "left", not_focusable = true }
    local function add(widget)
        if #group > 0 then group[#group + 1] = require("ui/widget/verticalspan"):new{ width = Size.padding.large } end
        group[#group + 1] = widget
    end
    local function text(words, face, color)
        add(TextBoxWidget:new{ text = words, face = Font:getFace(face[1], face[2]), width = width, fgcolor = color })
    end
    if spec.step and spec.step.of > 0 then add(progressBar(spec.step, width)) end
    if spec.sample then
        add(require("ui/widget/textwidget"):new{ text = spec.sample.text, max_width = width,
            face = spec.sample.face or Font:getFace(SAMPLE_FACE[1], SAMPLE_FACE[2]) })
    end
    for _idx, words in ipairs(paragraphs(spec.text)) do text(words, TEXT_FACE) end
    if spec.facts and #spec.facts > 0 then add(factLines(spec.facts, width)) end
    for _idx, words in ipairs(paragraphs(spec.after)) do text(words, TEXT_FACE) end
    if spec.note then text(spec.note, NOTE_FACE, Blitbuffer.COLOR_DARK_GRAY) end
    if #group == 0 then return nil end
    return group
end

--- Show a question.
--- @param spec table
---   title string        the heading: what the question is about
---   step {at, of}|nil   how far along a chain of questions the reader is; such
---                       windows all keep one top edge, so that only what is
---                       asked changes from one to the next
---   page widget|nil     the plain page those questions stand on (page)
---   sample {text, face}|nil  a line of small pictures: in `face`, or in the
---                       font every menu has (what they look like there)
---   text string|list|nil  the question, in two or three sentences (a list:
---                       one paragraph each)
---   facts list|nil      { label, value } lines (as_is = true: the value is a
---                       name, drawn as it is written)
---   after string|list|nil  text under those lines
---   note string|nil     a grey line at the end
---   rows list           rows of { text, run, on, quiet, stays, id, align, hold }: run()
---                       after the window has closed; on = true or false draws the
---                       picked and the other choices' mark; quiet = not bold (the way
---                       past a question); stays = the window stays open, and run gets
---                       it (new words for a button of it: WindowButtons.relabel, and
---                       the same into the item's `text`, for a screen that turns);
---                       hold = what a long press does. An empty row = a double line
---   outside function|nil  a tap beside the window, or Back: it closes by itself
---   modal boolean|nil   for a question that comes by itself: a window that
---                       opens after it (the answer to what the reader had
---                       started) goes beneath it
--- @return table KOReader's dialog; its `text` holds the words under the heading
function QuestionWindow.show(spec)
    local UIManager = require("ui/uimanager")
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local rows, once = buttonRows(spec, function() UIManager:close(dialog) end, function() return dialog end)
    local words = QuestionWindow.words(spec)
    local drawn = type(ButtonDialog.getAddedWidgetAvailableWidth) == "function"
    dialog = ButtonDialog:new{
        title = drawn and spec.title or (spec.title .. "\n" .. words),
        text = words,
        use_info_style = not drawn,
        title_face = drawn and require("ui/font"):getFace("smalltfont") or nil,
        buttons = rows,
        modal = spec.modal,
        tap_close_callback = once(spec.outside),
    }
    if drawn then
        local part = body(spec, dialog:getAddedWidgetAvailableWidth())
        if part then dialog:addWidget(part) end
        if spec.step then
            local screen_h = require("device").screen:getHeight()
            local h = dialog.movable[1]:getSize().h
            local top = math.max(0, math.min(math.floor(screen_h * TOP), screen_h - h))
            dialog.movable:setMovedOffset({ x = 0, y = top - math.floor((screen_h - h) / 2) })
        end
    end
    -- The screen got another shape (a phone turned, a window on a desktop):
    -- KOReader's dialog stays where it was, so the same question is laid out
    -- anew. A window further down that is rebuilt for the new shape comes up on
    -- top at the next tick (the input box the setup opened over): the page and
    -- the question come back over it after that. A question that had a window of
    -- its own over it (what a test found) stays as it is.
    dialog.onScreenResize = function()
        if UIManager:getTopmostVisibleWidget() ~= dialog then return end
        UIManager:nextTick(function()
            UIManager:nextTick(function()
                if not UIManager:isWidgetShown(dialog) then return end
                UIManager:close(dialog)
                if spec.page then
                    UIManager:close(spec.page)
                    UIManager:show(spec.page)
                end
                QuestionWindow.show(spec)
            end)
        end)
    end
    UIManager:show(dialog)
    return dialog
end

--- A plain page to stand behind a chain of questions: the book, and whatever
--- the reader had just opened, would show around every one of them. The chain
--- shows it first and closes it last. A question takes every tap while it is up,
--- so a tap that reaches the page finds none left: it closes the page, and Back
--- does too, so nobody is ever shut in.
--- @param title string the line at its top
function QuestionWindow.page(title)
    local Blitbuffer = require("ffi/blitbuffer")
    local Device = require("device")
    local Geom = require("ui/geometry")
    local UIManager = require("ui/uimanager")
    local page = require("ui/widget/container/inputcontainer"):new{ covers_fullscreen = true }
    local function layout()
        local w, h = Device.screen:getWidth(), Device.screen:getHeight()
        page.dimen = Geom:new{ x = 0, y = 0, w = w, h = h }
        page[1] = require("ui/widget/container/framecontainer"):new{
            width = w, height = h, bordersize = 0, padding = 0, margin = 0,
            background = Blitbuffer.COLOR_WHITE,
            require("ui/widget/verticalgroup"):new{
                require("ui/widget/container/centercontainer"):new{
                    dimen = Geom:new{ w = w, h = math.floor(h * TOP) },
                    require("ui/widget/textwidget"):new{ text = title, max_width = w,
                        face = require("ui/font"):getFace(FACT_FACE[1], FACT_FACE[2]), fgcolor = Blitbuffer.COLOR_DARK_GRAY },
                },
            },
        }
    end
    layout()
    local function close()
        UIManager:close(page)
        return true
    end
    if Device:isTouchDevice() then
        page.ges_events.Tap = { require("ui/gesturerange"):new{ ges = "tap", range = function() return page.dimen end } }
        page.onTap = close
    end
    if Device:hasKeys() then
        page.key_events.Close = { { Device.input.group.Back } }
        page.onClose = close
    end
    page.onShow = function()
        UIManager:setDirty(page, function() return "flashui", page.dimen end)
        return true
    end
    page.onCloseWidget = function()
        UIManager:setDirty(nil, function() return "flashui", page.dimen end)
    end
    -- (the screen turned: every window is told)
    page.onScreenResize = function()
        layout()
        UIManager:setDirty(page, function() return "flashui", page.dimen end)
    end
    return page
end

return QuestionWindow
