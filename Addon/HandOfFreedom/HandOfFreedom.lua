-- Hand of Freedom marker.
--
-- Draws three small squares at the top centre of the game: magenta, a state colour, yellow. The
-- Hand of Freedom app reads them to learn what is under the mouse, so a two-finger swipe can scroll a
-- window instead of turning. They are anchored to the world (WorldFrame), which the game draws to the
-- top edge, so on a MacBook with the game filling the screen they sit hidden behind the notch; the
-- interface (UIParent) stops below it.
--
--   green  the 3D world
--   blue   a window that takes the mouse wheel (chat, lists, the minimap)
--   red    any other window
--
-- The app matches these exact colours and this order, so change both sides together.

local CELL = 4                 -- physical pixels per square

local COLORS = {
    world = { 0, 1, 0 },
    scroll = { 0, 0, 1 },
    window = { 1, 0, 0 },
}

local marker = CreateFrame("Frame", "HandOfFreedomMarker", UIParent)
marker:SetFrameStrata("TOOLTIP")
marker:SetFrameLevel(100)
marker:EnableMouse(false)

local cells = {}
for i = 1, 3 do
    cells[i] = marker:CreateTexture(nil, "OVERLAY")
end
cells[1]:SetColorTexture(1, 0, 1)
cells[3]:SetColorTexture(1, 1, 0)

-- One physical pixel in the marker's own units.
local function physicalPixel()
    local height = GetPhysicalScreenSize and select(2, GetPhysicalScreenSize())
    if not height or height <= 0 then return 1 end
    return 768 / height / marker:GetEffectiveScale()
end

local function layout()
    local size = CELL * physicalPixel()
    local top = (WorldFrame and WorldFrame:GetTop()) and WorldFrame or UIParent
    marker:SetSize(size * 3, size)
    marker:ClearAllPoints()
    marker:SetPoint("TOP", top, "TOP", 0, 0)
    for i, t in ipairs(cells) do
        t:ClearAllPoints()
        t:SetSize(size, size)
        t:SetPoint("TOPLEFT", marker, "TOPLEFT", (i - 1) * size, 0)
    end
end

local function foci()
    if GetMouseFoci then return GetMouseFoci() end
    if GetMouseFocus then return { GetMouseFocus() } end
    return nil
end

-- Two shapes show up. A list puts the wheel on a parent of the row under the cursor, so the walk goes
-- up. The quest window is the other way: QuestFrame takes the mouse, and the scroll frame is a child
-- of that panel. It still receives the wheel, but it is never the focus and never an ancestor of it.
-- A forbidden frame used to abort the walk, so a scroll frame under a protected button was painted as
-- a plain window. Skip those and keep going.
local MAX_WALK = 32
local MAX_DESCENDANTS = 400

-- Indexing a forbidden frame throws before a pcall around the call can run, and a combat query can
-- return a secret value that throws when tested. Nameplates do both during a pull. Ask from inside
-- one pcall; a thrown access means the frame tells us nothing.
local function flag(frame, method)
    if not frame then return false end
    local ok, value = pcall(function()
        local fn = frame[method]
        if type(fn) ~= "function" then return false end
        return fn(frame) and true or false
    end)
    return ok and value or false
end

local function same(frame, other)
    local ok, equal = pcall(function() return frame == other end)
    return ok and equal or false
end

local function wheelEnabled(frame)
    if not frame or same(frame, WorldFrame) or same(frame, UIParent) or flag(frame, "IsForbidden") then return false end
    return flag(frame, "IsMouseWheelEnabled")
end

local function parentOf(frame)
    if not frame then return nil end
    local ok, parent = pcall(function()
        local fn = frame.GetParent
        if type(fn) ~= "function" then return nil end
        return fn(frame)
    end)
    if ok then return parent end
    return nil
end

local function childrenOf(frame)
    local ok, children = pcall(function()
        local fn = frame.GetChildren
        if type(fn) ~= "function" then return nil end
        return { fn(frame) }
    end)
    if ok then return children end
    return nil
end

-- Geometry, not mouse-enabled: the quest scroll frame is not mouse-enabled, but the cursor is over it.
local function underCursor(frame)
    if not frame or flag(frame, "IsForbidden") then return false end
    return flag(frame, "IsVisible") and flag(frame, "IsMouseOver")
end

local function descendantUnderCursor(frame, budget)
    if budget.n <= 0 or flag(frame, "IsForbidden") then return false end
    local children = childrenOf(frame)
    if not children then return false end
    for i = 1, #children do
        local child = children[i]
        budget.n = budget.n - 1
        if budget.n <= 0 then return false end
        -- Several children can overlap the cursor, and the scroll frame may be the last of them, so
        -- check each one the cursor is over. Skip every subtree it misses.
        if underCursor(child) and (wheelEnabled(child) or descendantUnderCursor(child, budget)) then
            return true
        end
    end
    return false
end

local function takesWheel(frame)
    local top = nil
    local steps = 0
    while frame and not same(frame, UIParent) and not same(frame, WorldFrame) and steps < MAX_WALK do
        steps = steps + 1
        if wheelEnabled(frame) then return true end
        top = frame
        frame = parentOf(frame)
    end
    -- The scroll frame can be a child of the window under the cursor, never its focus and never an
    -- ancestor of it, so look down too. UIParent is the whole interface, so stop before it. The cursor
    -- is already over the focus, so only descend when it is also over this window.
    if top and underCursor(top) then return descendantUnderCursor(top, { n = MAX_DESCENDANTS }) end
    return false
end

-- The bottom-left chat draws faded and does not take the mouse, so GetMouseFoci reports the world
-- and a swipe turns the camera. Hit testing ignores alpha: the panel is skipped because it is not a
-- mouse target, while its rectangle still covers the messages and the wheel still scrolls it.
local function rectContainsCursor(frame)
    if not frame or flag(frame, "IsForbidden") or not flag(frame, "IsVisible") then return false end
    local ok, hit = pcall(function()
        local left, bottom, width, height = frame:GetRect()
        if not left or not width or width <= 0 or not height or height <= 0 then return false end
        local scale = frame:GetEffectiveScale()
        if not scale or scale <= 0 then return false end
        local x, y = GetCursorPosition()
        x, y = x / scale, y / scale
        return x >= left and x < left + width and y >= bottom and y < bottom + height
    end)
    return ok and hit or false
end

local function messageUnderCursor()
    local names = CHAT_FRAMES
    if type(names) ~= "table" then return false end
    for i = 1, #names do
        local name = names[i]
        if type(name) == "string" then
            local frame = _G[name]
            if rectContainsCursor(frame) and wheelEnabled(frame) then return true end
        end
    end
    return false
end

local state

-- The app ignores a reading older than 2 s. Moving the cursor walks at once. A still cursor is
-- rechecked at 20 Hz: often enough that a turn or an orbit is not waiting on a stale window, and far
-- less often than every rendered frame, which is what trips the addon-performance warning on a busy UI.
-- One bad frame must not abort the rest: a nameplate in a pull is forbidden.
local REFRESH = 0.05
local lastX, lastY
local nextCheck = 0

marker:SetScript("OnUpdate", function(_, elapsed)
    nextCheck = nextCheck - elapsed
    local x, y = GetCursorPosition()
    if x == lastX and y == lastY and nextCheck > 0 then return end
    lastX, lastY = x, y
    nextCheck = REFRESH

    local listed, list = pcall(foci)
    local now = "world"
    if listed and list then
        -- ipairs on a secret list would throw outside the per-frame pcall and bring the popup back.
        pcall(function()
            for _, frame in ipairs(list) do
                local read, kind = pcall(function()
                    if not frame or same(frame, WorldFrame) then return nil end
                    if takesWheel(frame) then return "scroll" end
                    return "window"
                end)
                if read and kind then
                    now = kind
                    if kind == "scroll" then break end
                end
            end
        end)
    end
    -- A real window on top keeps its own result. Only the world-behind-the-chat case is upgraded.
    if now == "world" and messageUnderCursor() then now = "scroll" end
    if now ~= state then
        state = now
        cells[2]:SetColorTexture(unpack(COLORS[now]))
    end
end)

marker:RegisterEvent("PLAYER_LOGIN")
marker:RegisterEvent("UI_SCALE_CHANGED")
marker:RegisterEvent("DISPLAY_SIZE_CHANGED")
marker:SetScript("OnEvent", layout)
layout()
