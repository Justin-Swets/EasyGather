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
local lines, dots = {}, {}
local drawnMap, drawnScale

local function Banner()
    if banner then return banner end
    local area = WorldMapFrame.ScrollContainer or WorldMapFrame
    banner = CreateFrame("Frame", "EasyGatherRouteBanner", WorldMapFrame, BackdropTemplateMixin and "BackdropTemplate" or nil)
    banner:SetSize(520, 46)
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
    banner.title:SetPoint("RIGHT", -150, 0)
    banner.title:SetJustifyH("LEFT")
    banner.title:SetWordWrap(false)
    banner.info = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    banner.info:SetPoint("TOPLEFT", banner.title, "BOTTOMLEFT", 0, -4)
    banner.info:SetPoint("RIGHT", -150, 0)
    banner.info:SetJustifyH("LEFT")
    banner.info:SetWordWrap(false)
    banner.skip = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    banner.skip:SetPoint("TOPLEFT", banner.info, "BOTTOMLEFT", 0, -4)
    banner.skip:SetPoint("RIGHT", -150, 0)
    banner.skip:SetJustifyH("LEFT")
    local close = CreateFrame("Button", nil, banner, "UIPanelButtonTemplate")
    close:SetSize(64, 22)
    close:SetPoint("RIGHT", -10, 0)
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
    GameTooltip:AddLine(("#%d  %s"):format(self.index, g.n or "?"), 1, 1, 1)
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
        dots[i] = d
    end
    return d
end

local function HideDrawing()
    for _, l in ipairs(lines) do l:Hide() end
    for _, d in ipairs(dots) do d:Hide() end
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
        if i == 1 then d.tex:SetVertexColor(0.2, 1, 0.3)
        elseif i == #pts and not current.loop then d.tex:SetVertexColor(1, 0.25, 0.25)
        else d.tex:SetVertexColor(1, 0.82, 0.1) end
        d.g, d.index = g, i
        d.num:SetText(current.numbers and i or "")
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

function ns.ClearRoute()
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
    b:SetHeight(route.skip and (62 + math.max(0, b.skip:GetStringHeight() - 12)) or 46)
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
        for _ = 1, 30 do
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
    if not db or not (IsMounted and IsMounted()) then return end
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

-- Rounds the corners of a closed loop (Chaikin), so it reads as a general path.
local function Smooth(pts, passes)
    for _ = 1, passes do
        local out, n = {}, #pts
        for i = 1, n do
            local a, b = pts[i], pts[i % n + 1]
            out[#out + 1] = { x = a.x * 0.75 + b.x * 0.25, y = a.y * 0.75 + b.y * 0.25 }
            out[#out + 1] = { x = a.x * 0.25 + b.x * 0.75, y = a.y * 0.25 + b.y * 0.75 }
        end
        pts = out
    end
    local flat = {}
    for _, pt in ipairs(pts) do flat[#flat + 1] = pt.x; flat[#flat + 1] = pt.y end
    flat[#flat + 1] = pts[1].x; flat[#flat + 1] = pts[1].y   -- close the loop
    return flat
end

-- Groups the worth-it nodes into hotspots (about 160 yards across), plans a loop
-- through them, drops hotspots that cost more time than they earn at your
-- average gold/hr, and draws one smooth path. You gather whatever is up along it.
function ns.ShowOptimizedRoute(mapID)
    local db = A.DB()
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
    local keep, skipSet, skipTypes, priced = {}, {}, {}, 0
    for _, nd in ipairs(all) do
        local worth = WorthIt(nd.name)
        if NodeValue(nd.name) then priced = priced + 1 end
        if worth == false then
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
    if #keep < 2 then
        A.Print("Nothing on this map beats your average gold/hr. Try another zone.")
        return
    end

    -- hotspots
    local world = true
    for _, nd in ipairs(keep) do if not (nd.wn and nd.ww) then world = false; break end end
    local cells, list = {}, {}
    for _, nd in ipairs(keep) do
        local key = world and (math.floor(nd.ww / CELL_YARDS) .. ":" .. math.floor(nd.wn / CELL_YARDS))
            or (math.floor(nd.x * 1.5 / CELL_MAP) .. ":" .. math.floor(nd.y / CELL_MAP))
        local c = cells[key]
        if not c then
            c = { x = 0, y = 0, wn = 0, ww = 0, count = 0, value = 0, types = {} }
            cells[key] = c
            list[#list + 1] = c
        end
        c.x, c.y, c.count = c.x + nd.x, c.y + nd.y, c.count + 1
        if world then c.wn, c.ww = c.wn + nd.wn, c.ww + nd.ww end
        c.value = c.value + (NodeValue(nd.name) or 0)
        c.types[nd.name] = (c.types[nd.name] or 0) + 1
    end
    for _, c in ipairs(list) do
        c.x, c.y = c.x / c.count, c.y / c.count
        if world then c.wn, c.ww = c.wn / c.count, c.ww / c.count else c.wn, c.ww = nil, nil end
    end
    if #list < 2 then
        A.Print("Your worth-it nodes on this map are all in one spot; no loop needed.")
        return
    end

    local pmap, px, py = A.PlayerPos()
    local sx, sy = pmap == mapID and px or nil, pmap == mapID and py or nil
    local loop, length = PlanLoop(list, sx, sy)

    -- drop hotspots that cost more riding + gathering time than they earn at your average
    local speed, measured = Speed()
    if world and rate and rate > 0 then
        local perSec = rate / 3600
        local function Dist(a, b) return math.sqrt((a.ww - b.ww) ^ 2 + (a.wn - b.wn) ^ 2) end
        repeat
            local n, worst, worstScore = #loop, nil, nil
            if n <= 3 then break end
            for i = 1, n do
                local prev, cur, nxt = loop[(i - 2) % n + 1], loop[i], loop[i % n + 1]
                local detour = Dist(prev, cur) + Dist(cur, nxt) - Dist(prev, nxt)
                local secs = detour / speed + cur.count * HANDLE_SECS
                local score = cur.value / secs
                if score < perSec and (not worstScore or score < worstScore) then worst, worstScore = i, score end
            end
            if worst then table.remove(loop, worst) end
        until not worst
        loop, length = PlanLoop(loop, sx, sy)
    end

    local nodes, value, pts = 0, 0, {}
    for i, c in ipairs(loop) do
        nodes, value = nodes + c.count, value + c.value
        local kinds = {}
        for name, k in pairs(c.types) do kinds[#kinds + 1] = name .. (k > 1 and (" x" .. k) or "") end
        table.sort(kinds)
        pts[i] = { x = c.x, y = c.y, n = ("Hotspot %d: %d node%s"):format(i, c.count, c.count == 1 and "" or "s"),
            price = A.Money(c.value), priceLabel = "If all are up", lines = kinds }
    end
    local lapSecs = world and (length / speed + nodes * HANDLE_SECS) or nil

    local skipNames = {}
    for name in pairs(skipTypes) do skipNames[#skipNames + 1] = name end
    table.sort(skipNames)
    local skipLine
    if not rate then
        skipLine = "|cffb0b0b0No saved sessions yet to compare with, so no nodes are marked to skip.|r"
    elseif #skipNames > 0 then
        skipLine = ("|cffff8040Skip for gold/hr:|r %s |cffb0b0b0(greyed out; not worth a stop at your %s/hr)|r")
            :format(table.concat(skipNames, ", "), A.Money(rate))
    else
        skipLine = ("|cff40ff40Everything here is worth a stop at your %s/hr.|r"):format(A.Money(rate))
    end

    ShowRoute({
        map = mapID, segs = { Smooth(loop, 2) }, gathers = pts, numbers = true, color = { 0.35, 1, 0.45 }, tab = 4,
        skipSet = skipSet,
        title = "Optimized route: " .. A.MapName(mapID),
        info = ("%d hotspots, %d nodes. Lap about %s%s, up to %s if everything is up.")
            :format(#pts, nodes, world and (math.floor(length / 10 + 0.5) * 10 .. " yards") or "?",
                lapSecs and (" (~" .. math.floor(lapSecs / 60 + 0.5) .. " min at " .. (measured and "your" or "a 60%")
                    .. " mount speed)") or "", A.Money(value)),
        skip = skipLine,
    })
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
