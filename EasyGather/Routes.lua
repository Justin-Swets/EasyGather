-------------------------------------------------------------------------------
-- EasyGather routes: records the path you ride during a session, draws a
-- session's route on the world map, and plans loops through your saved nodes.
-- Uses the helpers Core.lua shares in ns.API.
-------------------------------------------------------------------------------
local _, ns = ...
local A = ns.API

local function Round(v, d) local m = 10 ^ d; return math.floor(v * m + 0.5) / m end

-------------------------------------------------------------------------------
-- Recording
-------------------------------------------------------------------------------
-- A point is saved every STEP yards you move. A bigger jump in one second (a
-- teleport, hearthstone, flight path) starts a new line instead of joining up.
local STEP_YARDS, JUMP_YARDS = 30, 400
local STEP_MAP, JUMP_MAP = 0.007, 0.1      -- the same in map units, when world coordinates aren't available
local live = {}                            -- last sample (not saved)
local tick = 0

local function RouteOf(ses)
    local r = ses.route
    if not r or r.map then           -- r.map = an already finished route
        r = { paths = {}, gathers = {} }
        ses.route = r
    end
    return r
end

function ns.TrackRoute(elapsed)
    tick = tick + elapsed
    if tick < 1 then return end
    tick = 0
    if not A.DB() then return end
    if UnitOnTaxi and UnitOnTaxi("player") then live.broken = true; return end
    local mapID, x, y, wn, ww = A.PlayerPos()
    if not mapID or not x or (x == 0 and y == 0) then return end

    local ses = A.Session()
    local r = RouteOf(ses)
    local segs = r.paths[mapID]
    if not segs then segs = {}; r.paths[mapID] = segs end

    local newSeg = live.broken or live.map ~= mapID or live.ses ~= ses or #segs == 0
    if not newSeg then
        local d, step, jump
        if wn and live.wn then
            d, step, jump = math.sqrt((wn - live.wn) ^ 2 + (ww - live.ww) ^ 2), STEP_YARDS, JUMP_YARDS
        else
            d, step, jump = math.sqrt((x - live.x) ^ 2 + (y - live.y) ^ 2), STEP_MAP, JUMP_MAP
        end
        if d < step then return end
        if d > jump then newSeg = true end
    end
    if newSeg then segs[#segs + 1] = {} end
    local seg = segs[#segs]
    seg[#seg + 1] = Round(x, 4)
    seg[#seg + 1] = Round(y, 4)
    live.map, live.ses, live.wn, live.ww, live.x, live.y, live.broken = mapID, ses, wn, ww, x, y, false
end

-- Called by RecordNode for every successful gather.
function ns.RouteGather(name, mapID, x, y)
    local ses = A.Session()
    local r = RouteOf(ses)
    r.gathers[#r.gathers + 1] = { m = mapID, x = Round(x, 4), y = Round(y, 4), n = name, t = math.floor(ses.secs or 0) }
end

-- The zone with the most gathers.
local function PrimaryMap(r)
    local counts, best, bestN = {}, nil, 0
    for _, g in ipairs(r.gathers or {}) do
        counts[g.m] = (counts[g.m] or 0) + 1
        if counts[g.m] > bestN then best, bestN = g.m, counts[g.m] end
    end
    return best
end

-- Douglas-Peucker on a flat {x1, y1, x2, y2, ...} line: drops points that sit
-- within eps of the line between their neighbours.
local function Simplify(flat, eps)
    local n = #flat / 2
    if n <= 2 then return flat end
    local keep = { [1] = true, [n] = true }
    local stack = { { 1, n } }
    while #stack > 0 do
        local a, b = unpack(table.remove(stack))
        local ax, ay, bx, by = flat[a * 2 - 1], flat[a * 2], flat[b * 2 - 1], flat[b * 2]
        local dx, dy = bx - ax, by - ay
        local len = math.sqrt(dx * dx + dy * dy)
        local far, farD = nil, eps
        for i = a + 1, b - 1 do
            local px, py = flat[i * 2 - 1], flat[i * 2]
            local d
            if len == 0 then d = math.sqrt((px - ax) ^ 2 + (py - ay) ^ 2)
            else d = math.abs(dy * px - dx * py + bx * ay - by * ax) / len end
            if d > farD then far, farD = i, d end
        end
        if far then
            keep[far] = true
            stack[#stack + 1] = { a, far }
            stack[#stack + 1] = { far, b }
        end
    end
    local out = {}
    for i = 1, n do
        if keep[i] then out[#out + 1] = flat[i * 2 - 1]; out[#out + 1] = flat[i * 2] end
    end
    return out
end

-- The route of a session in its main zone: { map, segs = { flat lines }, gathers }.
local function View(ses)
    local r = ses.route
    if not r then return end
    if r.map then return r end                    -- finished (saved) route
    local m = PrimaryMap(r)
    if not m then return end
    local segs = {}
    for _, seg in ipairs(r.paths[m] or {}) do
        if #seg >= 4 then segs[#segs + 1] = Simplify(seg, 0.0012) end
    end
    local gathers = {}
    for _, g in ipairs(r.gathers) do
        if g.m == m then gathers[#gathers + 1] = { x = g.x, y = g.y, n = g.n, t = g.t } end
    end
    return { map = m, segs = segs, gathers = gathers }
end

-- When a session is archived, keep only its main zone (simplified, to keep saved data small).
function ns.FinishRoute(ses)
    ses.route = View(ses)
end

-------------------------------------------------------------------------------
-- Drawing on the world map
-------------------------------------------------------------------------------
local current            -- route being shown
local overlay, banner, watcher
local lines, dots, blockTex = {}, {}, {}
local drawnMap, drawnScale

local function Banner()
    if banner then return banner end
    local area = WorldMapFrame.ScrollContainer or WorldMapFrame
    banner = CreateFrame("Frame", "EasyGatherRouteBanner", WorldMapFrame, BackdropTemplateMixin and "BackdropTemplate" or nil)
    banner:SetSize(760, 46)
    banner:SetPoint("TOP", area, "TOP", 0, -8)
    banner:SetFrameStrata("DIALOG")
    if banner.SetBackdrop then
        banner:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 10, insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        banner:SetBackdropColor(0.04, 0.04, 0.05, 0.94)
        banner:SetBackdropBorderColor(1.00, 0.82, 0.10, 1)
    end
    banner.title = banner:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    banner.title:SetPoint("TOPLEFT", 12, -8)
    banner.title:SetPoint("RIGHT", -370, 0)
    banner.title:SetJustifyH("LEFT")
    banner.title:SetWordWrap(false)
    banner.info = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    banner.info:SetPoint("TOPLEFT", banner.title, "BOTTOMLEFT", 0, -4)
    banner.info:SetPoint("RIGHT", -370, 0)
    banner.info:SetJustifyH("LEFT")
    banner.skip = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    banner.skip:SetPoint("TOPLEFT", banner.info, "BOTTOMLEFT", 0, -4)
    banner.skip:SetPoint("RIGHT", -370, 0)
    banner.skip:SetJustifyH("LEFT")
    local close = CreateFrame("Button", nil, banner, "UIPanelButtonTemplate")
    close:SetSize(64, 22)
    close:SetPoint("TOPRIGHT", -10, -8)
    close:SetText("Close")
    close:SetScript("OnClick", function() ns.ClearRoute() end)
    local back = CreateFrame("Button", nil, banner, "UIPanelButtonTemplate")
    back:SetSize(64, 22)
    back:SetPoint("RIGHT", close, "LEFT", -4, 0)
    back:SetText("Back")
    back:SetScript("OnClick", function()
        local tab = current and current.tab
        ns.ClearRoute()
        if HideUIPanel then pcall(HideUIPanel, WorldMapFrame) else WorldMapFrame:Hide() end
        A.OpenWindow(tab)
    end)
    banner.reset = CreateFrame("Button", nil, banner, "UIPanelButtonTemplate")
    banner.reset:SetSize(110, 22)
    banner.reset:SetPoint("TOPRIGHT", back, "BOTTOMRIGHT", 0, -4)
    banner.reset:SetText("Reset avoided")
    banner.reset:SetScript("OnClick", function()
        local map = current and current.map
        if not map then return end
        A.DB().routeAvoid[map] = nil
        ns.ShowOptimizedRoute(map)
    end)
    banner.length = CreateFrame("Button", nil, banner, "UIPanelButtonTemplate")
    banner.length:SetSize(110, 22)
    banner.length:SetPoint("TOPRIGHT", close, "BOTTOMRIGHT", 0, -4)
    banner.length:SetScript("OnClick", function()
        local map = current and current.map
        if not map then return end
        ns.CycleRouteLength()
        ns.ShowOptimizedRoute(map)
    end)
    banner.length:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Loop length", 1, 1, 1)
        GameTooltip:AddLine("Short, Medium or Long: how many stops the loop may have (8, 12 or 16). "
            .. "Longer loops give nodes more time to respawn.", 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
    end)
    banner.length:SetScript("OnLeave", function() GameTooltip:Hide() end)
    banner.block = CreateFrame("Button", nil, banner, "UIPanelButtonTemplate")
    banner.block:SetSize(110, 22)
    banner.block:SetPoint("RIGHT", banner.reset, "LEFT", -4, 0)
    banner.block:SetText("Mark blocked")
    banner.block:SetScript("OnClick", function() if ns.ToggleBlockMode then ns.ToggleBlockMode() end end)
    banner.block:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Mark blocked ground", 1, 1, 1)
        GameTooltip:AddLine("Paint mountains, cliffs and anything else you can't ride through. "
            .. "Left-click and drag on the map to paint, right-click and drag to erase, then click Done. "
            .. "The route goes around it. Saved for this zone.", 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
    end)
    banner.block:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return banner
end

local function Line(i)
    local l = lines[i]
    if not l then
        l = overlay:CreateLine(nil, "ARTWORK")
        lines[i] = l
    end
    return l
end

local function DotEnter(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    local g = self.g
    GameTooltip:AddLine(g.noNumber and (g.n or "?") or ("#%d  %s"):format(self.index, g.n or "?"), 1, 1, 1)
    if g.t then GameTooltip:AddLine(("%s into the session"):format(A.Duration(g.t)), 0.8, 0.8, 0.8) end
    if g.price then GameTooltip:AddDoubleLine(g.priceLabel or "AH price", g.price, 0.8, 0.8, 0.8) end
    for _, line in ipairs(g.lines or {}) do GameTooltip:AddLine("  " .. line, 0.8, 0.8, 0.8) end
    GameTooltip:Show()
end

local function Dot(i)
    local d = dots[i]
    if not d then
        d = CreateFrame("Frame", nil, overlay)
        d.tex = d:CreateTexture(nil, "OVERLAY")
        d.tex:SetAllPoints()
        d.tex:SetTexture("Interface\\Buttons\\WHITE8X8")
        if d.CreateMaskTexture then
            local m = d:CreateMaskTexture()
            m:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            m:SetAllPoints(d.tex)
            d.tex:AddMaskTexture(m)
        end
        d.num = d:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        d.num:SetPoint("BOTTOM", d, "TOP", 0, 0)
        d:EnableMouse(true)
        d:SetScript("OnEnter", DotEnter)
        d:SetScript("OnLeave", function() GameTooltip:Hide() end)
        d:SetScript("OnMouseUp", function(self) if self.onClick then GameTooltip:Hide(); self.onClick() end end)
        dots[i] = d
    end
    return d
end

local function HideDrawing()
    for _, l in ipairs(lines) do l:Hide() end
    for _, d in ipairs(dots) do d:Hide() end
    for _, t in ipairs(blockTex) do t:Hide() end
    drawnMap, drawnScale = nil, nil
end

local function Draw()
    HideDrawing()
    if not (current and WorldMapFrame and WorldMapFrame:IsShown()) then return end
    local canvas = A.MapCanvas()
    if not canvas then return end
    local onMap = WorldMapFrame:GetMapID() == current.map
    if banner then banner.title:SetAlpha(onMap and 1 or 0.6) end
    if not onMap then return end
    if not overlay then
        overlay = CreateFrame("Frame", nil, canvas)
    end
    if not overlay.CreateLine then
        A.Print("This client can't draw lines on the map, so routes can't be shown.")
        current = nil
        return
    end
    overlay:SetParent(canvas)
    overlay:SetAllPoints(canvas)
    overlay:SetFrameStrata("HIGH")
    overlay:SetFrameLevel(canvas:GetFrameLevel() + 4000)   -- under our node pins (+5000)
    overlay:Show()

    local w, h = canvas:GetSize()
    local scale = canvas:GetScale()
    if not scale or scale <= 0 then scale = 1 end
    drawnMap, drawnScale = current.map, scale
    local thick = 3 / scale
    local c = current.color
    local n = 0
    local function Segment(x1, y1, x2, y2)
        n = n + 1
        local l = Line(n)
        l:SetThickness(thick)
        l:SetColorTexture(c[1], c[2], c[3], 0.95)
        l:SetStartPoint("TOPLEFT", canvas, x1 * w, -y1 * h)
        l:SetEndPoint("TOPLEFT", canvas, x2 * w, -y2 * h)
        l:Show()
    end
    for _, seg in ipairs(current.segs or {}) do
        for i = 1, #seg / 2 - 1 do
            Segment(seg[i * 2 - 1], seg[i * 2], seg[i * 2 + 1], seg[i * 2 + 2])
        end
    end
    local bn = 0
    for k in pairs(current.blocks or {}) do
        bn = bn + 1
        local t = blockTex[bn]
        if not t then
            t = overlay:CreateTexture(nil, "BACKGROUND")
            t:SetColorTexture(1, 0.15, 0.1, 0.35)
            blockTex[bn] = t
        end
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", canvas, "TOPLEFT", math.floor(k / 100) * 0.02 * w, -(k % 100) * 0.02 * h)
        t:SetSize(0.02 * w, 0.02 * h)
        t:Show()
    end
    local pts = current.gathers or {}
    if current.loop and #pts > 1 then          -- planned route: node to node, back to the start
        for i = 1, #pts do
            local a, b = pts[i], pts[i % #pts + 1]
            Segment(a.x, a.y, b.x, b.y)
        end
    end

    -- Dots keep the same size on screen at any zoom: scale them back up and
    -- convert their offsets into their own (scaled) units.
    for i, g in ipairs(pts) do
        local d = Dot(i)
        d:SetScale(1 / scale)
        d:SetSize(10, 10)
        d:ClearAllPoints()
        d:SetPoint("CENTER", canvas, "TOPLEFT", g.x * w * scale, -g.y * h * scale)
        if g.color then d.tex:SetVertexColor(g.color[1], g.color[2], g.color[3])
        elseif i == 1 then d.tex:SetVertexColor(0.2, 1, 0.3)
        elseif i == #pts and not current.loop and not current.noEnd then d.tex:SetVertexColor(1, 0.25, 0.25)
        else d.tex:SetVertexColor(1, 0.82, 0.1) end
        d.g, d.index, d.onClick = g, i, g.onClick
        d.num:SetText((current.numbers and not g.noNumber) and i or "")
        d:Show()
    end
end

local function Watch()
    if watcher then return end
    watcher = CreateFrame("Frame")
    watcher:SetScript("OnUpdate", function()
        if not current then return end
        local canvas = A.MapCanvas()
        local scale = canvas and canvas:GetScale()
        if WorldMapFrame:GetMapID() ~= drawnMap or scale ~= drawnScale then Draw() end
    end)
    WorldMapFrame:HookScript("OnHide", function() ns.ClearRoute() end)
end

ns.RedrawRoute = function() Draw() end

function ns.ClearRoute()
    if ns.EndBlockMode then ns.EndBlockMode() end
    local had = current and current.skipSet
    current = nil
    HideDrawing()
    if had then A.UpdateWorldMap() end
    if banner then banner:Hide() end
    if watcher then watcher:Hide() end
end

-- Opens the world map on the route's zone and draws it.
local function ShowRoute(route)
    if not WorldMapFrame then return end
    if InCombatLockdown and InCombatLockdown() then
        A.Print("Can't open the map in combat.")
        return
    end
    A.HideWindow()
    if not WorldMapFrame:IsShown() then
        if ToggleWorldMap then pcall(ToggleWorldMap)
        elseif ShowUIPanel then pcall(ShowUIPanel, WorldMapFrame)
        else WorldMapFrame:Show() end
    end
    pcall(WorldMapFrame.SetMapID, WorldMapFrame, route.map)
    current = route
    local b = Banner()
    b.title:SetText(route.title)
    b.info:SetText(route.info)
    b.skip:SetText(route.skip or "")
    local optimized = route.kind == "optimized"
    b.length:SetShown(optimized)
    b.length:SetText("Length: " .. (route.lengthLabel or "Medium"))
    b.reset:SetShown(optimized and (route.avoidCount or 0) > 0)
    b.block:SetShown(optimized)
    b.block:SetText("Mark blocked")
    b:SetHeight(math.max(optimized and 64 or 46, 20 + b.title:GetStringHeight() + 4 + b.info:GetStringHeight()
        + (route.skip and (4 + b.skip:GetStringHeight()) or 0)))
    b:Show()
    Watch()
    watcher:Show()
    drawnMap = nil
    local function Later() Draw(); A.UpdateWorldMap() end
    if C_Timer and C_Timer.After then C_Timer.After(0, Later) else Later() end
end

function ns.ShowSessionRoute(ses, label)
    local v = View(ses)
    if not v or #v.gathers == 0 then
        A.Print("No route recorded for this session. Routes are recorded from EasyGather 1.3 on.")
        return
    end
    local rate = A.SessionRate(ses)
    ShowRoute({
        map = v.map, segs = v.segs, gathers = v.gathers, color = { 1, 0.82, 0.1 }, tab = 1,
        title = "Route: " .. (label or "session") .. "  -  " .. A.MapName(v.map),
        info = ("%d nodes gathered here,  %s,  %s gold/hr.  |cff33ff33Green|r = first gather, |cffff4040red|r = last.")
            :format(#v.gathers, A.Duration(ses.secs or 0), rate and A.Money(rate) or "-"),
    })
end

-------------------------------------------------------------------------------
-- Route planner
-------------------------------------------------------------------------------
-- Saved nodes worth visiting on a map: shown by the map filter and gatherable.
local function PlanNodes(mapID)
    local out = {}
    local db = A.DB()
    for _, n in ipairs(db.nodes[mapID] or {}) do
        local info = A.NODES[n.name]
        if info and A.NodeShown(n.name) and ((n.count or 0) > 0 or A.CanGather(info)) then out[#out + 1] = n end
    end
    return out
end

-- Closed loop through the nodes: nearest neighbour, then 2-opt until it stops improving.
-- Distances are in yards when every node has world coordinates.
local function PlanLoop(nodes, startX, startY)
    local n = #nodes
    if n == 0 then return {}, 0, false end
    local world = true
    for _, nd in ipairs(nodes) do if not (nd.wn and nd.ww) then world = false; break end end
    local px, py = {}, {}
    for i, nd in ipairs(nodes) do
        if world then px[i], py[i] = nd.ww, nd.wn else px[i], py[i] = nd.x * 1.5, nd.y end
    end
    local function D(i, j) return math.sqrt((px[i] - px[j]) ^ 2 + (py[i] - py[j]) ^ 2) end

    -- start at the node closest to you (or the first one)
    local first, bestD = 1, math.huge
    if startX then
        for i, nd in ipairs(nodes) do
            local d = (nd.x - startX) ^ 2 + (nd.y - startY) ^ 2
            if d < bestD then first, bestD = i, d end
        end
    end
    local order, used = { first }, { [first] = true }
    for _ = 2, n do
        local last, best, bd = order[#order], nil, math.huge
        for j = 1, n do
            if not used[j] then
                local d = D(last, j)
                if d < bd then best, bd = j, d end
            end
        end
        order[#order + 1] = best
        used[best] = true
    end

    if n >= 4 then
        for _ = 1, 200 do
            local improved = false
            for i = 1, n - 2 do
                for k = i + 1, n - 1 do
                    local a, b = order[i], order[i + 1]
                    local c, e = order[k + 1], order[(k + 1) % n + 1]
                    if c ~= a and e ~= a and D(a, c) + D(b, e) < D(a, b) + D(c, e) - 1e-9 then
                        -- reverse order[i+1 .. k+1]
                        local lo, hi = i + 1, k + 1
                        while lo < hi do order[lo], order[hi] = order[hi], order[lo]; lo, hi = lo + 1, hi - 1 end
                        improved = true
                    end
                end
            end
            if not improved then break end
        end
    end

    local length = 0
    for i = 1, n do length = length + D(order[i], order[i % n + 1]) end
    local out = {}
    for i, idx in ipairs(order) do out[i] = nodes[idx] end
    return out, length, world
end

function ns.ShowPlannedRoute(mapID)
    local nodes = PlanNodes(mapID)
    if #nodes < 2 then
        A.Print("Not enough saved nodes on that map for a route (check the map filter).")
        return
    end
    local pmap, x, y = A.PlayerPos()
    local loop, length, world = PlanLoop(nodes, pmap == mapID and x or nil, pmap == mapID and y or nil)
    local pts = {}
    for i, nd in ipairs(loop) do
        local info = A.NODES[nd.name]
        pts[i] = { x = nd.x, y = nd.y, n = nd.name, price = info and A.PriceText(info) }
    end
    ShowRoute({
        map = mapID, gathers = pts, loop = true, numbers = true, color = { 0.3, 0.8, 1 }, tab = 4,
        title = "Planned route: " .. A.MapName(mapID),
        info = ("%d nodes,  loop about %s.  Follow the numbers; |cff33ff33green|r is the start (closest to you).")
            :format(#pts, world and (math.floor(length / 10 + 0.5) * 10 .. " yards") or "?"),
    })
end

-------------------------------------------------------------------------------
-- Worth it for gold/hr? Optimized route through hotspots.
-------------------------------------------------------------------------------
local HANDLE_SECS = 8            -- dismount, gather, loot, mount up
local DETOUR_SECS = 6            -- typical ride off the path to reach a node
local DEFAULT_SPEED = 7 * 1.6    -- 60% ground mount, yards per second
local CELL_YARDS, CELL_MAP = 160, 0.035

-- Your mounted ground speed, measured while you ride.
local speedWatch = CreateFrame("Frame")
local speedTick = 0
speedWatch:SetScript("OnUpdate", function(_, elapsed)
    speedTick = speedTick + elapsed
    if speedTick < 2 then return end
    speedTick = 0
    local db = A.DB()
    if not db then return end
    if ns.LearnTerrain then pcall(ns.LearnTerrain) end
    if not (IsMounted and IsMounted()) then return end
    if (UnitOnTaxi and UnitOnTaxi("player")) or (IsFlying and IsFlying()) then return end
    local _, run = GetUnitSpeed("player")
    if type(run) ~= "number" or (issecretvalue and issecretvalue(run)) then return end
    if run > 7.5 and run < 40 then db.mountSpeed = Round(run, 1) end
end)

local function Speed()
    local db = A.DB()
    return db and db.mountSpeed or DEFAULT_SPEED, db and db.mountSpeed ~= nil
end

-- Main items per gather for a node type (measured since 1.3; 2 until there are 5 gathers).
local function Yield(name)
    local r = A.DB().scarce[name]
    if r and (r.qn or 0) >= 5 then return r.q / r.qn end
    return 2
end

-- Expected copper per node of this type, or nil without a price.
local function NodeValue(name)
    local info = A.NODES[name]
    local price = info and A.PriceValue(info)
    if not price or price <= 0 then return nil end
    return price * Yield(name)
end

-- true / false = worth stopping for compared with your average gold/hr;
-- nil when there's no price or no session history to compare with.
local function WorthIt(name)
    local info = A.NODES[name]
    if not info or not A.CanGather(info) then return nil end
    local value = NodeValue(name)
    local rate = A.AverageRate()
    if not value or not rate or rate <= 0 then return nil end
    local need = rate / 3600 * (HANDLE_SECS + DETOUR_SECS)
    return value >= need, value, need, rate
end

function ns.WorthText(name)
    local worth, value, need, rate = WorthIt(name)
    if worth == nil then return nil end
    if worth then
        return ("|cff40ff40Worth stopping for|r |cffb0b0b0(~%s a node; a stop needs %s to keep up your %s/hr)|r")
            :format(A.Money(value), A.Money(need), A.Money(rate))
    end
    return ("|cffff8040Skip for gold/hr|r |cffb0b0b0(~%s a node; a stop needs %s to keep up your %s/hr)|r")
        :format(A.Money(value), A.Money(need), A.Money(rate))
end

-- Pins of nodes to skip are greyed out while an optimized route is shown.
function ns.RouteSkip(node)
    return current ~= nil and current.skipSet ~= nil and current.skipSet[node] == true
end

-------------------------------------------------------------------------------
-- Terrain learned from your own riding. The map is split into a 50 x 50 grid;
-- each cell counts how often you rode through it, swam in it and fought in it.
-- Saved per map in db.terrain[mapID] = { r = ridden, s = swum, c = combat }.
-------------------------------------------------------------------------------
local GRID, GN = 0.02, 50

local function Key(cx, cy) return cx * 100 + cy end
local function CellOf(x, y)
    local cx, cy = math.floor(x / GRID), math.floor(y / GRID)
    if cx < 0 then cx = 0 elseif cx >= GN then cx = GN - 1 end
    if cy < 0 then cy = 0 elseif cy >= GN then cy = GN - 1 end
    return cx, cy
end

local function Terrain(mapID, create)
    local db = A.DB()
    db.terrain = db.terrain or {}
    local t = db.terrain[mapID]
    if not t and create then t = { r = {}, s = {}, c = {} }; db.terrain[mapID] = t end
    return t
end

local function Bump(tbl, k)
    local v = (tbl[k] or 0) + 1
    tbl[k] = v > 250 and 250 or v
end

local function LearnTerrain()
    local db = A.DB()
    if not db or db.routeRecord == false then return end
    if UnitOnTaxi and UnitOnTaxi("player") then return end
    local mapID, x, y = A.PlayerPos()
    if not mapID or not x or (x == 0 and y == 0) then return end
    local t = Terrain(mapID, true)
    local k = Key(CellOf(x, y))
    if IsSwimming and IsSwimming() then
        Bump(t.s, k)
    elseif not (IsFlying and IsFlying()) then
        local cur = GetUnitSpeed("player")
        if type(cur) == "number" and not (issecretvalue and issecretvalue(cur)) and cur > 0 then Bump(t.r, k) end
    end
    if UnitAffectingCombat and UnitAffectingCombat("player") then Bump(t.c, k) end
end

-- Cost of travelling through each cell: 1 on ground you ride; more for ground
-- you never ride (once enough is learned), water you swam in, places you fought,
-- and areas you chose to avoid.
local function BuildCosts(mapID, avoid)
    local db = A.DB()
    local t = Terrain(mapID) or { r = {}, s = {}, c = {} }
    local ridden = {}
    for k in pairs(t.r) do ridden[k] = true end
    local function MarkFlat(flat)
        for i = 1, #flat / 2 do ridden[Key(CellOf(flat[i * 2 - 1], flat[i * 2]))] = true end
    end
    for _, ses in ipairs(db.history) do      -- recorded routes count as ridden ground too
        if ses.route and ses.route.map == mapID then
            for _, seg in ipairs(ses.route.segs or {}) do MarkFlat(seg) end
        end
    end
    local live = A.Session().route
    if live and live.paths and live.paths[mapID] then
        for _, seg in ipairs(live.paths[mapID]) do MarkFlat(seg) end
    end
    local known = 0
    for _ in pairs(ridden) do known = known + 1 end
    local learned = known >= 40

    local cost, fights, swims = {}, 0, 0
    for cx = 0, GN - 1 do
        for cy = 0, GN - 1 do
            local k = Key(cx, cy)
            local c = 1
            if learned and not ridden[k] then
                local near = false          -- paths are sampled every ~30 yards, so neighbours count
                for dx = -1, 1 do
                    for dy = -1, 1 do if ridden[Key(cx + dx, cy + dy)] then near = true end end
                end
                c = near and 1.15 or 3
            end
            local s, r = t.s[k] or 0, t.r[k] or 0
            if s >= 2 and s > r then c = c * 6; swims = swims + 1 end
            local f = t.c[k] or 0
            if f >= 6 then c = c * 4; fights = fights + 1 elseif f >= 2 then c = c * 2; fights = fights + 1 end
            cost[k] = c
        end
    end
    for k in pairs((db.routeBlock or {})[mapID] or {}) do cost[k] = 80 end
    for _, a in ipairs(avoid) do
        local ax, ay = CellOf(a.x, a.y)
        for dx = -2, 2 do
            for dy = -2, 2 do
                local k = Key(ax + dx, ay + dy)
                if cost[k] then cost[k] = cost[k] * 10 end
            end
        end
    end
    return cost, learned, fights, swims
end

-- Cheapest travel cost from one cell to every other (and the way back to it).
local function Dijkstra(cost, src)
    local dist, prev, heap = { [src] = 0 }, {}, { { 0, src } }
    local function Push(d, k)
        heap[#heap + 1] = { d, k }
        local i = #heap
        while i > 1 do
            local p = math.floor(i / 2)
            if heap[p][1] <= heap[i][1] then break end
            heap[p], heap[i] = heap[i], heap[p]
            i = p
        end
    end
    local function Pop()
        local top, last = heap[1], table.remove(heap)
        if #heap > 0 then
            heap[1] = last
            local i = 1
            while true do
                local l, r, m = i * 2, i * 2 + 1, i
                if l <= #heap and heap[l][1] < heap[m][1] then m = l end
                if r <= #heap and heap[r][1] < heap[m][1] then m = r end
                if m == i then break end
                heap[m], heap[i] = heap[i], heap[m]
                i = m
            end
        end
        return top
    end
    while #heap > 0 do
        local top = Pop()
        local d, k = top[1], top[2]
        if d <= (dist[k] or math.huge) then
            local cx, cy = math.floor(k / 100), k % 100
            for dx = -1, 1 do
                for dy = -1, 1 do
                    local nx, ny = cx + dx, cy + dy
                    if (dx ~= 0 or dy ~= 0) and nx >= 0 and nx < GN and ny >= 0 and ny < GN then
                        local nk = Key(nx, ny)
                        local nd = d + math.sqrt((dx * 1.5) ^ 2 + dy * dy) * GRID * (cost[k] + cost[nk]) / 2
                        if nd < (dist[nk] or math.huge) then dist[nk], prev[nk] = nd, k; Push(nd, nk) end
                    end
                end
            end
        end
    end
    return dist, prev
end

-- Visiting order for a loop: nearest neighbour, then 2-opt until nothing improves
-- (a loop that crosses itself can always be improved, so the result doesn't).
local function LoopOrder(n, M, first)
    local order, used = { first }, { [first] = true }
    for _ = 2, n do
        local last, best, bd = order[#order], nil, math.huge
        for j = 1, n do
            if not used[j] and M(last, j) < bd then best, bd = j, M(last, j) end
        end
        order[#order + 1] = best
        used[best] = true
    end
    if n >= 4 then
        for _ = 1, 200 do
            local improved = false
            for i = 1, n - 2 do
                for k = i + 1, n - 1 do
                    local a, b = order[i], order[i + 1]
                    local c, e = order[k + 1], order[(k + 1) % n + 1]
                    if e ~= a and M(a, c) + M(b, e) < M(a, b) + M(c, e) - 1e-9 then
                        local lo, hi = i + 1, k + 1
                        while lo < hi do order[lo], order[hi] = order[hi], order[lo]; lo, hi = lo + 1, hi - 1 end
                        improved = true
                    end
                end
            end
            if not improved then break end
        end
    end
    return order
end

-- Corner-cutting smoothing for a closed flat line {x1, y1, ..., x1, y1}.
local function SmoothClosed(flat, passes)
    local pts = {}
    for i = 1, #flat / 2 - 1 do pts[#pts + 1] = { flat[i * 2 - 1], flat[i * 2] } end
    for _ = 1, passes do
        local out, n = {}, #pts
        for i = 1, n do
            local a, b = pts[i], pts[i % n + 1]
            out[#out + 1] = { a[1] * 0.75 + b[1] * 0.25, a[2] * 0.75 + b[2] * 0.25 }
            out[#out + 1] = { a[1] * 0.25 + b[1] * 0.75, a[2] * 0.25 + b[2] * 0.75 }
        end
        pts = out
    end
    local res = {}
    for _, p in ipairs(pts) do res[#res + 1] = p[1]; res[#res + 1] = p[2] end
    res[#res + 1] = pts[1][1]; res[#res + 1] = pts[1][2]
    return res
end

-- Yards per map unit (x scaled by 1.5), from saved nodes that have world coordinates.
local function YardsPerUnit(nodes)
    local ratios = {}
    for i = 1, #nodes - 1 do
        local a, b = nodes[i], nodes[i + 1]
        if a.wn and b.wn then
            local m = math.sqrt(((a.x - b.x) * 1.5) ^ 2 + (a.y - b.y) ^ 2)
            if m > 0.02 then ratios[#ratios + 1] = math.sqrt((a.wn - b.wn) ^ 2 + (a.ww - b.ww) ^ 2) / m end
        end
    end
    if #ratios == 0 then return nil end
    table.sort(ratios)
    return ratios[math.floor(#ratios / 2) + 1]
end

local LENGTHS = { short = 8, medium = 12, long = 16 }
local NEXT_LENGTH = { short = "medium", medium = "long", long = "short" }
local LENGTH_LABEL = { short = "Short", medium = "Medium", long = "Long" }
local HOT, AVOID_R = 0.06, 0.04       -- hotspot size and avoided-area radius, in map units

-- A general loop through the best hotspots of a map: worth-it nodes grouped into
-- areas, the most valuable areas kept (by loop length), the loop ordered and
-- drawn along ground you actually ride, away from water, fights and avoided areas.
function ns.ShowOptimizedRoute(mapID)
    local db = A.DB()
    db.routeAvoid = db.routeAvoid or {}
    local avoid = db.routeAvoid[mapID] or {}
    local blocked = (db.routeBlock or {})[mapID] or {}
    local function Avoided(x, y)
        if blocked[Key(CellOf(x, y))] then return true end
        for _, a in ipairs(avoid) do
            if ((x - a.x) * 1.5) ^ 2 + (y - a.y) ^ 2 < AVOID_R ^ 2 then return true end
        end
    end

    local all = {}
    for _, n in ipairs(db.nodes[mapID] or {}) do
        local info = A.NODES[n.name]
        if info and A.CanGather(info) then all[#all + 1] = n end
    end
    if #all < 2 then
        A.Print("Not enough saved nodes you can gather on that map for a route.")
        return
    end

    local rate = A.AverageRate()
    local keep, skipSet, skipTypes, priced, avoidedNodes = {}, {}, {}, 0, 0
    for _, nd in ipairs(all) do
        if NodeValue(nd.name) then priced = priced + 1 end
        if Avoided(nd.x, nd.y) then
            skipSet[nd] = true
            avoidedNodes = avoidedNodes + 1
        elseif WorthIt(nd.name) == false then
            skipSet[nd] = true
            skipTypes[nd.name] = true
        else
            keep[#keep + 1] = nd
        end
    end
    if priced == 0 then
        A.Print("No AH prices for these nodes yet. Scan the Auction House first (or install Auctionator).")
        return
    end

    local cost, learned, fights, swims = BuildCosts(mapID, avoid)

    -- hotspots, scored by value, less where the ground is costly (fights, water)
    local cells, list = {}, {}
    for _, nd in ipairs(keep) do
        local key = math.floor(nd.x * 1.5 / HOT) .. ":" .. math.floor(nd.y / HOT)
        local c = cells[key]
        if not c then
            c = { x = 0, y = 0, count = 0, value = 0, types = {} }
            cells[key] = c
            list[#list + 1] = c
        end
        c.x, c.y, c.count = c.x + nd.x, c.y + nd.y, c.count + 1
        c.value = c.value + (NodeValue(nd.name) or 0)
        c.types[nd.name] = (c.types[nd.name] or 0) + 1
    end
    for _, c in ipairs(list) do
        c.x, c.y = c.x / c.count, c.y / c.count
        c.cell = Key(CellOf(c.x, c.y))
        c.score = c.value / cost[c.cell]
    end
    table.sort(list, function(a, b) return a.score > b.score end)
    local length = db.routeLength or "medium"
    local way = {}
    for i = 1, math.min(LENGTHS[length] or 12, #list) do way[i] = list[i] end
    if #way < 2 then
        A.Print(#keep == 0 and "Nothing on this map is worth a stop at your average gold/hr. Try another zone."
            or "Your worth-it nodes on this map are all in one spot; no loop needed.")
        return
    end

    -- travel costs between hotspots, along learned ground
    local runs = {}
    for i, c in ipairs(way) do runs[i] = { Dijkstra(cost, c.cell) } end
    local function M(i, j) return runs[i][1][way[j].cell] or math.huge end

    local first = 1
    local pmap, px, py = A.PlayerPos()
    if pmap == mapID then
        local bd = math.huge
        for i, c in ipairs(way) do
            local d = ((c.x - px) * 1.5) ^ 2 + (c.y - py) ^ 2
            if d < bd then first, bd = i, d end
        end
    end
    local order = LoopOrder(#way, M, first)

    -- drop hotspots whose detour costs more time than they earn at your average gold/hr
    local ypu = YardsPerUnit(all)
    local speed, measured = Speed()
    if ypu and rate and rate > 0 then
        local perSec = rate / 3600
        repeat
            local n, worst, worstScore = #order, nil, nil
            if n <= 3 then break end
            for i = 1, n do
                local p, c, nx = order[(i - 2) % n + 1], order[i], order[i % n + 1]
                local detour = math.max(0, M(p, c) + M(c, nx) - M(p, nx))
                local secs = detour * ypu / speed + way[c].count * HANDLE_SECS
                local score = way[c].value / secs
                if score < perSec and (not worstScore or score < worstScore) then worst, worstScore = i, score end
            end
            if worst then table.remove(order, worst) end
        until not worst
        if #order >= 4 then           -- tidy the order again after removals
            local sub = {}
            for i, idx in ipairs(order) do sub[i] = idx end
            local o2 = LoopOrder(#sub, function(i, j) return M(sub[i], sub[j]) end, 1)
            for i, j in ipairs(o2) do order[i] = sub[j] end
        end
    end

    -- the path: cheapest way from each hotspot to the next, through grid cells
    local flat = {}
    local function Add(x, y)
        local n = #flat
        if n >= 2 and math.abs(flat[n - 1] - x) < 1e-6 and math.abs(flat[n] - y) < 1e-6 then return end
        flat[n + 1], flat[n + 2] = x, y
    end
    for i = 1, #order do
        local a, b = order[i], order[i % #order + 1]
        local prev = runs[a][2]
        local cells2, k = {}, way[b].cell
        while k and k ~= way[a].cell do cells2[#cells2 + 1] = k; k = prev[k] end
        Add(way[a].x, way[a].y)
        for j = #cells2, 2, -1 do       -- skip the last cell: the hotspot itself is added next
            local ck = cells2[j]
            Add((math.floor(ck / 100) + 0.5) * GRID, (ck % 100 + 0.5) * GRID)
        end
    end
    Add(way[order[1]].x, way[order[1]].y)
    local path = SmoothClosed(Simplify(flat, 0.004), 2)

    local mapLen = 0
    for i = 1, #path / 2 - 1 do
        mapLen = mapLen + math.sqrt(((path[i * 2 + 1] - path[i * 2 - 1]) * 1.5) ^ 2 + (path[i * 2 + 2] - path[i * 2]) ^ 2)
    end

    -- nodes you'll pass: worth-it nodes within about 100 yards of the path
    local near, nearValue = 0, 0
    for _, nd in ipairs(keep) do
        for i = 1, #path / 2 do
            if ((path[i * 2 - 1] - nd.x) * 1.5) ^ 2 + (path[i * 2] - nd.y) ^ 2 < 0.03 ^ 2 then
                near, nearValue = near + 1, nearValue + (NodeValue(nd.name) or 0)
                break
            end
        end
    end

    local pts = {}
    for i, idx in ipairs(order) do
        local c = way[idx]
        local kinds = {}
        for name, k in pairs(c.types) do kinds[#kinds + 1] = name .. (k > 1 and (" x" .. k) or "") end
        table.sort(kinds)
        kinds[#kinds + 1] = "|cff9d9d9dClick: avoid this area and re-plan.|r"
        pts[i] = { x = c.x, y = c.y, n = ("Stop %d: %d node%s"):format(i, c.count, c.count == 1 and "" or "s"),
            price = A.Money(c.value), priceLabel = "If all are up", lines = kinds,
            onClick = function()
                avoid[#avoid + 1] = { x = Round(c.x, 4), y = Round(c.y, 4) }
                db.routeAvoid[mapID] = avoid
                ns.ShowOptimizedRoute(mapID)
            end }
    end
    for ai, a in ipairs(avoid) do
        pts[#pts + 1] = { x = a.x, y = a.y, n = "Avoided area", color = { 1, 0.2, 0.2 }, noNumber = true,
            lines = { "|cff9d9d9dClick: allow this area again and re-plan.|r" },
            onClick = function()
                table.remove(avoid, ai)
                db.routeAvoid[mapID] = #avoid > 0 and avoid or nil
                ns.ShowOptimizedRoute(mapID)
            end }
    end

    local yards = ypu and math.floor(mapLen * ypu / 10 + 0.5) * 10
    local lapSecs = yards and (yards / speed + near * HANDLE_SECS)

    local skipNames = {}
    for name in pairs(skipTypes) do skipNames[#skipNames + 1] = name end
    table.sort(skipNames)
    local notes = {}
    if not rate then
        notes[#notes + 1] = "|cffb0b0b0No saved sessions yet to compare with, so no nodes are marked to skip.|r"
    elseif #skipNames > 0 then
        notes[#notes + 1] = ("|cffff8040Skip for gold/hr:|r %s |cffb0b0b0(greyed out; not worth a stop at your %s/hr)|r")
            :format(table.concat(skipNames, ", "), A.Money(rate))
    else
        notes[#notes + 1] = ("|cff40ff40Everything here is worth a stop at your %s/hr.|r"):format(A.Money(rate))
    end
    if learned then
        notes[#notes + 1] = ("|cffb0b0b0Follows ground you ride%s%s. Click a stop to avoid that area; use Mark blocked for mountains.|r"):format(
            swims > 0 and ", around water you swam in" or "", fights > 0 and ", away from places you fought" or "")
    else
        notes[#notes + 1] = "|cffb0b0b0Still learning this zone: ride your usual paths and the route will follow them. "
            .. "Click a stop to avoid that area; use Mark blocked for mountains.|r"
    end
    if avoidedNodes > 0 then
        notes[#notes + 1] = ("|cffb0b0b0%d node%s in avoided or blocked areas.|r"):format(avoidedNodes, avoidedNodes == 1 and "" or "s")
    end

    ShowRoute({
        kind = "optimized", map = mapID, segs = { path }, gathers = pts, numbers = true, noEnd = true,
        color = { 0.35, 1, 0.45 }, tab = 4, skipSet = skipSet, avoidCount = #avoid, blocks = db.routeBlock and db.routeBlock[mapID],
        lengthLabel = LENGTH_LABEL[length] or "Medium",
        title = "Optimized route: " .. A.MapName(mapID),
        info = ("%d stops, %d worth-it nodes along the path. Lap about %s%s, up to %s if everything is up.")
            :format(#order, near, yards and (yards .. " yards") or "?",
                lapSecs and (" (~" .. math.floor(lapSecs / 60 + 0.5) .. " min at " .. (measured and "your" or "a 60%")
                    .. " mount speed)") or "", A.Money(nearValue)),
        skip = table.concat(notes, "\n"),
    })
end

function ns.CycleRouteLength()
    local db = A.DB()
    db.routeLength = NEXT_LENGTH[db.routeLength or "medium"] or "medium"
end

ns.LearnTerrain = LearnTerrain

-- Painting blocked ground on the map: a click catcher over the map canvas.
local catcher, blockMode, paintAdd, lastPaint

local function CursorOnMap()
    local canvas = A.MapCanvas()
    if not canvas then return end
    local l, t = canvas:GetLeft(), canvas:GetTop()
    if not l then return end
    local cx, cy = GetCursorPosition()
    local s = canvas:GetEffectiveScale()
    local x = (cx / s - l) / canvas:GetWidth()
    local y = (t - cy / s) / canvas:GetHeight()
    if x < 0 or x > 1 or y < 0 or y > 1 then return end
    return x, y
end

local function Paint()
    if not current then return end
    local x, y = CursorOnMap()
    if not x then return end
    local cx, cy = CellOf(x, y)
    local key = Key(cx, cy)
    if key == lastPaint then return end
    lastPaint = key
    local db = A.DB()
    db.routeBlock = db.routeBlock or {}
    local set = db.routeBlock[current.map] or {}
    db.routeBlock[current.map] = set
    for dx = -1, 1 do
        for dy = -1, 1 do
            local nx, ny = cx + dx, cy + dy
            if nx >= 0 and nx < GN and ny >= 0 and ny < GN then set[Key(nx, ny)] = paintAdd or nil end
        end
    end
    if not next(set) then db.routeBlock[current.map] = nil end
    current.blocks = db.routeBlock[current.map]
    ns.RedrawRoute()
end

function ns.EndBlockMode()
    blockMode = false
    if catcher then catcher.painting = false; catcher:Hide() end
end

function ns.ToggleBlockMode()
    if not (current and current.kind == "optimized") then return end
    local canvas = A.MapCanvas()
    if not canvas then return end
    if blockMode then
        local map = current.map
        ns.EndBlockMode()
        ns.ShowOptimizedRoute(map)
        return
    end
    if not catcher then
        catcher = CreateFrame("Frame", nil, canvas)
        catcher:SetScript("OnMouseDown", function(self, button)
            paintAdd = button ~= "RightButton"
            lastPaint = nil
            self.painting = true
            Paint()
        end)
        catcher:SetScript("OnMouseUp", function(self) self.painting = false end)
        catcher:SetScript("OnUpdate", function(self) if self.painting then Paint() end end)
    end
    blockMode = true
    catcher:SetParent(canvas)
    catcher:SetAllPoints(canvas)
    catcher:SetFrameStrata("HIGH")
    catcher:SetFrameLevel(canvas:GetFrameLevel() + 6000)
    catcher:EnableMouse(true)
    catcher:Show()
    if banner then banner.block:SetText("Done") end
    A.Print("Paint blocked ground: left-drag to paint, right-drag to erase, then click Done.")
end

-- The zone a session gathered the most in (by name; every session since 1.1 has this).
local function TopZoneName(ses)
    local zone, best = nil, 0
    for z, n in pairs(ses.zones or {}) do if n > best then zone, best = z, n end end
    return zone
end

-- Saved sessions whose main zone is this map: how many, the best by gold/hr,
-- and the best one that also has a recorded route.
local function BestSession(mapID)
    local db = A.DB()
    local name = A.MapName(mapID)
    local best, bestRate, count, routed, routedRate, routes = nil, nil, 0, nil, nil, 0
    for _, ses in ipairs(db.history) do
        local here
        if ses.route and ses.route.map then here = ses.route.map == mapID
        else here = TopZoneName(ses) == name end
        if here then
            count = count + 1
            local rate = A.SessionRate(ses)
            if rate and (not bestRate or rate > bestRate) then best, bestRate = ses, rate end
            if ses.route and ses.route.map then
                routes = routes + 1
                if rate and (not routedRate or rate > routedRate) then routed, routedRate = ses, rate end
            end
        end
    end
    return best, bestRate, count, routed, routes
end

-- The Routes tab of the EasyGather window. RenderTable comes from Core.lua.
function ns.ShowRoutesTab(win, RenderTable)
    local db = A.DB()
    local data = {}
    for mapID in pairs(db.nodes) do
        local nodes = PlanNodes(mapID)
        if #nodes > 0 then
            local herbs, ores = 0, 0
            for _, nd in ipairs(nodes) do
                if A.NODES[nd.name].prof == "Herbalism" then herbs = herbs + 1 else ores = ores + 1 end
            end
            local best, bestRate, count, routed, routes = BestSession(mapID)
            local G = "|cff9d9d9d"
            data[#data + 1] = {
                A.MapName(mapID), #nodes, herbs > 0 and herbs or (G .. "-|r"), ores > 0 and ores or (G .. "-|r"),
                count > 0 and count or (G .. "-|r"), bestRate and A.Money(bestRate) or (G .. "-|r"),
                best and date("%b %d  %H:%M", best.start or 0) or (G .. "-|r"),
                sort = (bestRate or 0) * 1000 + #nodes,
                click = function(button)
                    if button == "RightButton" then
                        if routed then ns.ShowSessionRoute(routed, date("%b %d  %H:%M", routed.start or 0))
                        else A.Print("No recorded route in this zone yet. Routes are recorded from EasyGather 1.3 on.") end
                    elseif IsShiftKeyDown() then
                        ns.ShowOptimizedRoute(mapID)
                    else
                        ns.ShowPlannedRoute(mapID)
                    end
                end,
                tip = function(tt)
                    tt:AddLine(A.MapName(mapID), 1, 1, 1)
                    tt:AddDoubleLine("Nodes for a route", #nodes, 0.8, 0.8, 0.8, 1, 1, 1)
                    tt:AddDoubleLine("Sessions here", count, 0.8, 0.8, 0.8, 1, 1, 1)
                    if bestRate then tt:AddDoubleLine("Best session here", A.Money(bestRate) .. " gold/hr", 0.8, 0.8, 0.8, 1, 1, 1) end
                    tt:AddDoubleLine("Recorded routes", routes, 0.8, 0.8, 0.8, 1, 1, 1)
                    tt:AddLine(" ")
                    tt:AddLine("|cff9d9d9dLeft-click: plan a loop through these nodes.|r")
                    tt:AddLine("|cff9d9d9dShift-click: optimized route past the most valuable nodes.|r")
                    tt:AddLine("|cff9d9d9dRight-click: show your best recorded route here.|r")
                end,
            }
        end
    end
    table.sort(data, function(x, y) return x.sort > y.sort end)
    win.summary:SetText("Click a zone to plan a loop through your saved nodes (uses the map filter); shift-click for the "
        .. "most valuable route. Right-click for your best recorded route.\n|cff9d9d9dSessions = saved sessions where this was your main zone. "
        .. "Ores and herbs follow the map filter.|r")
    RenderTable({ { "Zone", 170 }, { "Nodes", 54, "RIGHT" }, { "Herbs", 54, "RIGHT" }, { "Ores", 54, "RIGHT" },
        { "Sessions", 64, "RIGHT" }, { "Best gold/hr", 96, "RIGHT" }, { "Best session", 120 } },
        data, "No saved nodes yet. Gather some nodes and they'll show up here.")
end
