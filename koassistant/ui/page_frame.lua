--[[--
The frame a reader draws on a page (B085): its arithmetic, and nothing else.

A frame is { x0, y0, x1, y1 } in the page's own measure: 0 is the page's left or
top edge, 1 its right or bottom edge. So it stays true when the page is drawn at
another size (a turned screen) and it means the same place in the file.

It has the eight points KOReader's crop screen has, the corners and the middles
of the sides, named by the sides they move: "tl", "t", "tr", "l", "r", "bl",
"b", "br".

What a touch on the page frames is page_ink.lua's.

Pure: no KOReader requires.

@module koassistant.ui.page_frame
]]

local Frame = {}

Frame.POINTS = { "tl", "t", "tr", "l", "r", "bl", "b", "br" }

local function clamp(v)
    if v < 0 then return 0 end
    if v > 1 then return 1 end
    return v
end

--- The frame between two points, whichever was touched first; a finger that
--- left the page counts as at its edge.
function Frame.between(ax, ay, bx, by)
    ax, ay, bx, by = clamp(ax), clamp(ay), clamp(bx), clamp(by)
    return {
        x0 = math.min(ax, bx), y0 = math.min(ay, by),
        x1 = math.max(ax, bx), y1 = math.max(ay, by),
    }
end

--- The frame that holds the whole page.
function Frame.whole()
    return { x0 = 0, y0 = 0, x1 = 1, y1 = 1 }
end

--- Where one of the eight points of a frame stands.
function Frame.point(frame, name)
    local x, y = (frame.x0 + frame.x1) / 2, (frame.y0 + frame.y1) / 2
    if name:find("l", 1, true) then x = frame.x0 elseif name:find("r", 1, true) then x = frame.x1 end
    if name:find("t", 1, true) then y = frame.y0 elseif name:find("b", 1, true) then y = frame.y1 end
    return x, y
end

--- The point of a frame that is nearest to a place, and how far it is in
--- pixels of a page drawn w by h.
--- @return string name, number distance
function Frame.nearest(frame, x, y, w, h)
    local best, best_d
    for _idx, name in ipairs(Frame.POINTS) do
        local px, py = Frame.point(frame, name)
        local dx, dy = (px - x) * w, (py - y) * h
        local d = math.sqrt(dx * dx + dy * dy)
        if not best_d or d < best_d then best, best_d = name, d end
    end
    return best, best_d
end

--- A frame with one of its points moved to a place. A corner moves both of its
--- sides, a side's middle that side alone. A point pulled past the side across
--- from it turns the frame over: the frame is then between the two.
function Frame.move(frame, name, x, y)
    local x0, y0, x1, y1 = frame.x0, frame.y0, frame.x1, frame.y1
    if name:find("l", 1, true) then x0 = x elseif name:find("r", 1, true) then x1 = x end
    if name:find("t", 1, true) then y0 = y elseif name:find("b", 1, true) then y1 = y end
    return Frame.between(x0, y0, x1, y1)
end

--- A frame that is at least min_w by min_h (in the page's measure): what is
--- missing is added on both sides, on one side alone at the page's edge.
function Frame.atLeast(frame, min_w, min_h)
    local function grow(a, b, min)
        min = math.min(1, min)
        local missing = min - (b - a)
        if missing <= 0 then return a, b end
        a, b = a - missing / 2, b + missing / 2
        if a < 0 then a, b = 0, min end
        if b > 1 then a, b = 1 - min, 1 end
        return a, b
    end
    local x0, x1 = grow(frame.x0, frame.x1, min_w)
    local y0, y1 = grow(frame.y0, frame.y1, min_h)
    return { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
end

--- A frame with a little room around it (in the page's measure).
function Frame.padded(frame, pad_x, pad_y)
    return Frame.between(frame.x0 - pad_x, frame.y0 - pad_y, frame.x1 + pad_x, frame.y1 + pad_y)
end

function Frame.contains(frame, x, y)
    return x >= frame.x0 and x <= frame.x1 and y >= frame.y0 and y <= frame.y1
end

--- How much of the page a frame covers, 0 to 1.
function Frame.share(frame)
    return math.max(0, frame.x1 - frame.x0) * math.max(0, frame.y1 - frame.y0)
end

--- One of the two corners a reader with keys moves ("tl", then "br"), one step
--- on. The corner never passes the other: at least min_w by min_h stays between.
function Frame.step(frame, name, dx, dy, min_w, min_h)
    local f = { x0 = frame.x0, y0 = frame.y0, x1 = frame.x1, y1 = frame.y1 }
    if name == "tl" then
        f.x0 = math.max(0, math.min(f.x0 + dx, f.x1 - min_w))
        f.y0 = math.max(0, math.min(f.y0 + dy, f.y1 - min_h))
    else
        f.x1 = math.min(1, math.max(f.x1 + dx, f.x0 + min_w))
        f.y1 = math.min(1, math.max(f.y1 + dy, f.y0 + min_h))
    end
    return f
end

--- The frame on a page w by h (pixels, or the document's own units): whole
--- numbers, never outside the page and never empty.
--- @return table { x, y, w, h }
function Frame.onPage(frame, w, h)
    -- (a share of the page times its size is a hair off a whole number at times)
    local hair = 1e-6
    local x0 = math.max(0, math.min(math.floor(frame.x0 * w + hair), math.ceil(w) - 1))
    local y0 = math.max(0, math.min(math.floor(frame.y0 * h + hair), math.ceil(h) - 1))
    local x1 = math.min(math.ceil(w), math.ceil(frame.x1 * w - hair))
    local y1 = math.min(math.ceil(h), math.ceil(frame.y1 * h - hair))
    return { x = x0, y = y0, w = math.max(1, x1 - x0), h = math.max(1, y1 - y0) }
end

--- The frame of a rectangle of a page w by h.
function Frame.ofRect(rect, w, h)
    return Frame.between(rect.x / w, rect.y / h, (rect.x + rect.w) / w, (rect.y + rect.h) / h)
end

return Frame
