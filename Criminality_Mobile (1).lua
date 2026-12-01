--[[
  Criminality mobile build v2: ESP (box, animated health bar, name, distance, auto bounty),
  spinning crosshair + dot, silent aim, rainbow gun, WindUI menu with a touch fallback menu.

  Status: NOT run in-game by the author. Not compiled here.

  Changes vs v1:
    - Silent aim: v1 shipped with Mode = nil, so nothing was ever redirected. Mode is now "Auto":
      Raycast + FindPartOnRay family are redirected, with a caller filter (origin near the camera,
      direction near the camera look vector) so ground checks / camera casts are not hijacked.
      Optional Mouse.Hit/Target spoof. Diagnostics: "Silent aim status" and "Log gun calls".
      The hook no longer nils its upvalue on unload (v1 could call nil after unload).
    - ESP: box from head/feet projection with black outline, health bar with outline + smooth
      animation + HP number riding the fill level, updates every frame by default.
    - Bounty: resolved per player at runtime (attributes / values named *bounty* on the Player and
      Character), cached, retried for late-created values, rescanned on respawn. New players join
      the same path automatically. Manual override Config.Esp.BountySource still wins.
    - Misc: Rainbow gun (equipped Tool parts, optional camera viewmodel), restored on disable/unload.

  Unconfirmed game facts (nothing below is verified for Criminality):
    - That the gun hit path goes through Raycast / FindPartOnRay* (see recipe at the bottom).
    - That bounty is a value or attribute named *bounty* on the Player or Character.
    - That the gun is a Tool whose BaseParts are what you see.
]]

local env = (type(getgenv) == "function" and getgenv()) or _G
if env.__CRIM_TOOL_UNLOAD then
    pcall(env.__CRIM_TOOL_UNLOAD)
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local HttpService = game:GetService("HttpService")

local LocalPlayer = Players.LocalPlayer
local Camera = Workspace.CurrentCamera

---------------------------------------------------------------------------
-- Config
---------------------------------------------------------------------------
local Config = {
    Esp = {
        Enabled = false,
        Box = true,
        BoxColor = Color3.fromRGB(255, 255, 255),
        Health = true,
        HealthText = true,
        Name = true,
        Distance = true,
        Bounty = true,
        -- Manual override. Leave both nil for runtime auto-detection.
        -- kind: "leaderstats" | "attribute" | "playerchild"
        BountySource = { kind = nil, name = nil },
        MaxDistance = 800,
        UpdateHz = 60,
    },
    Crosshair = {
        Enabled = false,
        Arms = true,
        Dot = false,
        DotSize = 3,         -- radius, pixels
        Spin = true,
        SpinSpeed = 180,     -- degrees per second
        Size = 10,
        Gap = 4,
        Thickness = 2,
        Color = Color3.fromRGB(255, 255, 255),
    },
    SilentAim = {
        Enabled = false,
        ShowFOV = true,
        FOV = 150,           -- pixels from the screen center
        TargetPart = "Head",
        MaxDistance = 600,
        Mode = "Auto",       -- nil = disabled. "Auto" = Raycast + FindPartOnRay family. UNCONFIRMED for this game.
        HookMouse = false,   -- spoof Mouse.Hit / Mouse.Target; try only if Auto does not register
        -- Caller filter. UNCALIBRATED: tune with the sliders if "rejected" climbs in the status print.
        MaxOriginDistance = 40,  -- studs from the camera
        MaxAngleDeg = 35,        -- between the cast direction and the camera look vector
        RequireTool = false,     -- only redirect while a Tool is equipped
    },
    Misc = {
        RainbowGun = false,
        RainbowSpeed = 5,        -- hue cycles per second = speed * 0.1
        RainbowViewmodel = true, -- also color BaseParts parented under the Camera
        RainbowNeon = false,
    },
}

local HAS_HOOKMETA = type(hookmetamethod) == "function"
    and type(getnamecallmethod) == "function"
    and type(newcclosure) == "function"
    and type(checkcaller) == "function"

---------------------------------------------------------------------------
-- GUI root
---------------------------------------------------------------------------
local function getGuiParent()
    if type(gethui) == "function" then
        local ok, h = pcall(gethui)
        if ok and h then return h end
    end
    local ok, cg = pcall(function() return game:GetService("CoreGui") end)
    if ok and cg then
        local probe = Instance.new("Folder")
        local canParent = pcall(function() probe.Parent = cg end)
        probe:Destroy()
        if canParent then return cg end
    end
    return LocalPlayer:WaitForChild("PlayerGui")
end

local function make(class, props, parent)
    local inst = Instance.new(class)
    for k, v in pairs(props) do inst[k] = v end
    if parent then inst.Parent = parent end
    return inst
end

local Gui = make("ScreenGui", {
    Name = HttpService:GenerateGUID(false),
    ResetOnSpawn = false,
    IgnoreGuiInset = true,   -- so WorldToViewportPoint coordinates line up with GUI coordinates
    DisplayOrder = 999,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})
Gui.Parent = getGuiParent()

local espFolder = make("Folder", { Name = "e" }, Gui)

---------------------------------------------------------------------------
-- Pure helpers
---------------------------------------------------------------------------
local function lerpColor(a, b, t)
    return a:Lerp(b, math.clamp(t, 0, 1))
end

local function isFiniteVector(v)
    return v.X == v.X and v.Y == v.Y and v.Z == v.Z
        and math.abs(v.X) < 1e6 and math.abs(v.Y) < 1e6 and math.abs(v.Z) < 1e6
end

local function getAlive(player)
    local char = player.Character
    if not char then return nil end
    local hum = char:FindFirstChildOfClass("Humanoid")
    local root = char:FindFirstChild("HumanoidRootPart")
    if not hum or not root or hum.Health <= 0 then return nil end
    if not isFiniteVector(root.Position) then return nil end
    return char, hum, root
end

local function formatNumber(n)
    local s = string.format("%.0f", n)
    local neg = string.sub(s, 1, 1) == "-"
    if neg then s = string.sub(s, 2) end
    s = string.reverse(s)
    s = string.gsub(s, "(%d%d%d)", "%1,")
    s = string.reverse(s)
    if string.sub(s, 1, 1) == "," then s = string.sub(s, 2) end
    return (neg and "-" or "") .. s
end

local function toNumber(v)
    if type(v) == "number" then
        if v == v and math.abs(v) < 1e15 then return v end
        return nil
    end
    if type(v) == "string" then
        local cleaned = string.gsub(v, "[^%d%.%-]", "")
        local n = tonumber(cleaned)
        if n and n == n and math.abs(n) < 1e15 then return n end
    end
    return nil
end

---------------------------------------------------------------------------
-- Bounty: per-player runtime resolver (works for players who join later)
---------------------------------------------------------------------------
local bountyState = {}       -- [Player] = { read = fn|nil, failures = n, nextScan = t }
local bountyAnnounced = false

local function nameMatches(name)
    return string.find(string.lower(name), "bounty", 1, true) ~= nil
end

-- Returns reader function + description, or nil.
local function findBountyCandidate(player)
    local holders = { player }
    if player.Character then holders[#holders + 1] = player.Character end

    for _, holder in ipairs(holders) do
        local function check(inst)
            for key in pairs(inst:GetAttributes()) do
                if nameMatches(key) and toNumber(inst:GetAttribute(key)) ~= nil then
                    return function()
                        if not inst.Parent then return nil end
                        return toNumber(inst:GetAttribute(key))
                    end, inst:GetFullName() .. " @attribute " .. key
                end
            end
            if inst:IsA("ValueBase") and nameMatches(inst.Name) and toNumber(inst.Value) ~= nil then
                return function()
                    if not inst.Parent then return nil end
                    return toNumber(inst.Value)
                end, inst:GetFullName() .. " (" .. inst.ClassName .. ")"
            end
            return nil
        end

        local read, desc = check(holder)
        if read then return read, desc end
        for _, d in ipairs(holder:GetDescendants()) do
            read, desc = check(d)
            if read then return read, desc end
        end
    end
    return nil
end

local function readManualBounty(player)
    local src = Config.Esp.BountySource
    local value
    if src.kind == "leaderstats" then
        local ls = player:FindFirstChild("leaderstats")
        local v = ls and ls:FindFirstChild(src.name)
        value = v and v:IsA("ValueBase") and v.Value
    elseif src.kind == "attribute" then
        value = player:GetAttribute(src.name)
    elseif src.kind == "playerchild" then
        local v = player:FindFirstChild(src.name)
        value = v and v:IsA("ValueBase") and v.Value
    end
    return toNumber(value)
end

local function readBounty(player)
    local src = Config.Esp.BountySource
    if src.kind and src.name then return readManualBounty(player) end

    local st = bountyState[player]
    if not st then
        st = { read = nil, failures = 0, nextScan = 0 }
        bountyState[player] = st
    end

    if st.read then
        local v = st.read()
        if v ~= nil then return v end
        st.read = nil       -- stale (respawn / value replaced): rescan right away
        st.nextScan = 0
    end

    local now = os.clock()
    if now >= st.nextScan then
        local read, desc = findBountyCandidate(player)
        if read then
            st.read = read
            st.failures = 0
            if not bountyAnnounced then
                bountyAnnounced = true
                print("[Crim] bounty source auto-detected: " .. desc)
            end
            return read()
        end
        st.failures += 1
        st.nextScan = now + (st.failures < 5 and 1.5 or 6)
    end
    return nil
end

local function scanBounty()
    local found, seen = 0, {}
    local function report(path)
        if found >= 40 or seen[path] then return end
        seen[path] = true
        found += 1
        print("[Crim][bounty scan] " .. path)
    end
    for _, p in ipairs(Players:GetPlayers()) do
        local roots = { p }
        if p.Character then roots[#roots + 1] = p.Character end
        for _, root in ipairs(roots) do
            for k, v in pairs(root:GetAttributes()) do
                if nameMatches(k) then report(root:GetFullName() .. " @attribute " .. k .. " = " .. tostring(v)) end
            end
            for _, d in ipairs(root:GetDescendants()) do
                if nameMatches(d.Name) then
                    local val = d:IsA("ValueBase") and (" = " .. tostring(d.Value)) or ""
                    report(d:GetFullName() .. " (" .. d.ClassName .. ")" .. val)
                end
                for k, v in pairs(d:GetAttributes()) do
                    if nameMatches(k) then report(d:GetFullName() .. " @attribute " .. k .. " = " .. tostring(v)) end
                end
            end
        end
    end
    if found == 0 then
        print("[Crim][bounty scan] nothing named *bounty* on players or characters. It may live in a GUI, a ReplicatedStorage table, or a remote.")
    end
end

---------------------------------------------------------------------------
-- ESP (GUI objects, pooled per player)
---------------------------------------------------------------------------
local espObjects = {}
local playerConns = {}

local function makeLabel(props)
    local base = {
        BackgroundTransparency = 1,
        Size = UDim2.fromOffset(220, 16),
        Font = Enum.Font.GothamBold,
        TextSize = 13,
        TextColor3 = Color3.new(1, 1, 1),
        TextStrokeTransparency = 0,
        Visible = false,
    }
    for k, v in pairs(props) do base[k] = v end
    return make("TextLabel", base, espFolder)
end

local function createEsp(player)
    if player == LocalPlayer or espObjects[player] then return end

    local outline = make("Frame", { BackgroundTransparency = 1, BorderSizePixel = 0, Visible = false }, espFolder)
    make("UIStroke", {
        Thickness = 3.5, Color = Color3.new(0, 0, 0), ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    }, outline)

    local box = make("Frame", { BackgroundTransparency = 1, BorderSizePixel = 0, Visible = false }, espFolder)
    local stroke = make("UIStroke", {
        Thickness = 1.5, Color = Config.Esp.BoxColor, ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    }, box)

    local barBg = make("Frame", {
        BackgroundColor3 = Color3.fromRGB(15, 15, 15), BackgroundTransparency = 0.2,
        BorderSizePixel = 0, Visible = false,
    }, espFolder)
    make("UIStroke", {
        Thickness = 1, Color = Color3.new(0, 0, 0), ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    }, barBg)
    local barFill = make("Frame", {
        BorderSizePixel = 0, AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 0, 1, 0), Size = UDim2.fromScale(1, 1),
    }, barBg)

    espObjects[player] = {
        outline = outline, box = box, stroke = stroke, barBg = barBg, barFill = barFill,
        hpText = makeLabel({
            Size = UDim2.fromOffset(34, 12), AnchorPoint = Vector2.new(1, 0.5), TextSize = 10,
            TextXAlignment = Enum.TextXAlignment.Right,
        }),
        name = makeLabel({ AnchorPoint = Vector2.new(0.5, 1) }),
        bounty = makeLabel({ AnchorPoint = Vector2.new(0.5, 0), TextColor3 = Color3.fromRGB(255, 200, 40) }),
        hpShown = nil,
    }

    playerConns[player] = player.CharacterAdded:Connect(function()
        local st = bountyState[player]
        if st then st.nextScan = 0 end
        local obj = espObjects[player]
        if obj then obj.hpShown = nil end
    end)
end

local function hideEsp(obj)
    obj.outline.Visible = false
    obj.box.Visible = false
    obj.barBg.Visible = false
    obj.hpText.Visible = false
    obj.name.Visible = false
    obj.bounty.Visible = false
end

local function destroyEsp(player)
    bountyState[player] = nil
    local conn = playerConns[player]
    if conn then
        conn:Disconnect()
        playerConns[player] = nil
    end
    local obj = espObjects[player]
    if not obj then return end
    obj.outline:Destroy()
    obj.box:Destroy()
    obj.barBg:Destroy()
    obj.hpText:Destroy()
    obj.name:Destroy()
    obj.bounty:Destroy()
    espObjects[player] = nil
end

local RED, GREEN = Color3.fromRGB(255, 40, 40), Color3.fromRGB(40, 255, 60)

local function updateEspFor(player, obj, dt)
    local cfg = Config.Esp
    local char, hum, root = getAlive(player)
    if not char then
        hideEsp(obj)
        obj.hpShown = nil
        return
    end

    local dist = (Camera.CFrame.Position - root.Position).Magnitude
    if dist > cfg.MaxDistance then hideEsp(obj) return end

    -- Feet and head height from the rig (R15 uses HipHeight; R6 reports 0).
    local rp = root.Position
    local head = char:FindFirstChild("Head")
    local topY = (head and head:IsA("BasePart")) and (head.Position.Y + head.Size.Y / 2 + 0.25) or (rp.Y + 2.75)
    local hip = hum.HipHeight > 0 and hum.HipHeight or 2
    local botY = rp.Y - (root.Size.Y / 2 + hip)

    local top = Camera:WorldToViewportPoint(Vector3.new(rp.X, topY, rp.Z))
    local bottom = Camera:WorldToViewportPoint(Vector3.new(rp.X, botY, rp.Z))
    if top.Z <= 0 or bottom.Z <= 0 then hideEsp(obj) return end -- behind the camera

    local vp = Camera.ViewportSize
    local height = bottom.Y - top.Y
    if height < 4 or height > 4000 then hideEsp(obj) return end
    local w = math.floor(height * 0.6)
    local h = math.floor(height)
    local x = math.floor(top.X - w / 2)
    local y = math.floor(top.Y)
    if x > vp.X or x + w < 0 or y > vp.Y or y + h < 0 then hideEsp(obj) return end

    -- Smooth health value
    local hpFrac = hum.MaxHealth > 0 and math.clamp(hum.Health / hum.MaxHealth, 0, 1) or 0
    if obj.hpShown == nil then obj.hpShown = hpFrac end
    obj.hpShown += (hpFrac - obj.hpShown) * math.min(1, dt * 12)
    local shown = math.clamp(obj.hpShown, 0, 1)
    local hpColor = lerpColor(RED, GREEN, shown)

    obj.outline.Visible = cfg.Box
    obj.box.Visible = cfg.Box
    if cfg.Box then
        local pos, size = UDim2.fromOffset(x, y), UDim2.fromOffset(w, h)
        obj.outline.Position, obj.outline.Size = pos, size
        obj.box.Position, obj.box.Size = pos, size
        obj.stroke.Color = cfg.BoxColor
    end

    obj.barBg.Visible = cfg.Health
    obj.hpText.Visible = cfg.Health and cfg.HealthText
    if cfg.Health then
        obj.barBg.Position = UDim2.fromOffset(x - 8, y)
        obj.barBg.Size = UDim2.fromOffset(4, h)
        obj.barFill.Size = UDim2.fromScale(1, shown)
        obj.barFill.BackgroundColor3 = hpColor
        if cfg.HealthText then
            local levelY = y + h * (1 - shown)
            levelY = math.max(y + 5, math.min(levelY, y + h - 5))
            obj.hpText.Position = UDim2.fromOffset(x - 11, math.floor(levelY))
            obj.hpText.Text = tostring(math.floor(hum.Health + 0.5))
            obj.hpText.TextColor3 = hpColor
        end
    end

    local parts = {}
    if cfg.Name then parts[#parts + 1] = player.DisplayName end
    if cfg.Distance then parts[#parts + 1] = string.format("[%dm]", math.floor(dist)) end
    obj.name.Visible = #parts > 0
    if #parts > 0 then
        obj.name.Text = table.concat(parts, " ")
        obj.name.Position = UDim2.fromOffset(math.floor(top.X), y - 3)
    end

    local bounty = cfg.Bounty and readBounty(player) or nil
    obj.bounty.Visible = bounty ~= nil
    if bounty then
        obj.bounty.Text = "Bounty: " .. formatNumber(bounty)
        obj.bounty.Position = UDim2.fromOffset(math.floor(top.X), y + h + 2)
    end
end

---------------------------------------------------------------------------
-- Crosshair (GUI): a container that rotates, four arms, optional dot
---------------------------------------------------------------------------
local ch = {}

local function layoutCrosshair()
    local c = Config.Crosshair
    local g, s, t = c.Gap, c.Size, c.Thickness
    ch.up.AnchorPoint = Vector2.new(0.5, 1);  ch.up.Position = UDim2.new(0.5, 0, 0.5, -g);    ch.up.Size = UDim2.fromOffset(t, s)
    ch.down.AnchorPoint = Vector2.new(0.5, 0); ch.down.Position = UDim2.new(0.5, 0, 0.5, g);  ch.down.Size = UDim2.fromOffset(t, s)
    ch.left.AnchorPoint = Vector2.new(1, 0.5); ch.left.Position = UDim2.new(0.5, -g, 0.5, 0); ch.left.Size = UDim2.fromOffset(s, t)
    ch.right.AnchorPoint = Vector2.new(0, 0.5); ch.right.Position = UDim2.new(0.5, g, 0.5, 0); ch.right.Size = UDim2.fromOffset(s, t)
    for _, arm in ipairs({ ch.up, ch.down, ch.left, ch.right }) do
        arm.Visible = c.Arms
        arm.BackgroundColor3 = c.Color
    end
    ch.dot.Size = UDim2.fromOffset(c.DotSize * 2, c.DotSize * 2)
    ch.dot.BackgroundColor3 = c.Color
    ch.dot.Visible = c.Dot
end

do
    ch.container = make("Frame", {
        BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(100, 100), Visible = false,
    }, Gui)
    local function arm() return make("Frame", { BorderSizePixel = 0 }, ch.container) end
    ch.up, ch.down, ch.left, ch.right = arm(), arm(), arm(), arm()
    ch.dot = make("Frame", {
        BorderSizePixel = 0, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
    }, ch.container)
    make("UICorner", { CornerRadius = UDim.new(1, 0) }, ch.dot)
    layoutCrosshair()
end

local crosshairRotation = 0
local function updateCrosshair(dt)
    local c = Config.Crosshair
    ch.container.Visible = c.Enabled
    if c.Enabled and c.Spin then
        crosshairRotation = (crosshairRotation + c.SpinSpeed * dt) % 360
        ch.container.Rotation = crosshairRotation
    end
end

-- Ring showing the silent aim FOV
local fovRing = make("Frame", {
    BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5), Visible = false,
}, Gui)
make("UICorner", { CornerRadius = UDim.new(1, 0) }, fovRing)
make("UIStroke", { Thickness = 1, Color = Color3.new(1, 1, 1), Transparency = 0.4 }, fovRing)

---------------------------------------------------------------------------
-- Diagnostics (hit path discovery)
---------------------------------------------------------------------------
local Debug = { LogCalls = false }
local logSeen, logBudget = {}, 0

local function short(v)
    local s = tostring(v)
    if #s > 60 then s = string.sub(s, 1, 57) .. "..." end
    return s
end

local function describeArg(a)
    local t = typeof(a)
    if t == "Instance" then return "Instance<" .. a.ClassName .. ":" .. a.Name .. ">" end
    if t == "string" or t == "number" or t == "boolean" or t == "Vector3" or t == "CFrame" then
        return t .. "(" .. short(a) .. ")"
    end
    return t
end

local function pathOf(inst)
    local names, cur, n = {}, inst, 0
    while typeof(cur) == "Instance" and cur ~= game and n < 12 do
        names[#names + 1] = cur.Name
        cur = cur.Parent
        n += 1
    end
    local out = {}
    for i = #names, 1, -1 do out[#out + 1] = names[i] end
    return table.concat(out, ".")
end

-- Called from inside the namecall hook: must not make Instance method calls.
local function logCall(self, method, ...)
    if logBudget <= 0 then return end
    local key = method
    if method == "FireServer" or method == "InvokeServer" then
        if typeof(self) ~= "Instance" then return end
        key = method .. ":" .. pathOf(self)
    end
    if logSeen[key] then return end
    logSeen[key] = true
    logBudget -= 1
    local args = table.pack(...)
    local parts = {}
    for i = 1, math.min(args.n, 8) do parts[i] = describeArg(args[i]) end
    task.defer(print, "[Crim][log] " .. key .. "(" .. table.concat(parts, ", ") .. ")")
end

---------------------------------------------------------------------------
-- Silent aim: per-frame target + gated cast redirection
---------------------------------------------------------------------------
local currentTargetPos, currentTargetPart = nil, nil
local toolEquipped = false
local stats = { seen = {}, redirected = {}, rejected = 0, mouse = 0 }
local CAST_METHODS = {
    Raycast = true,
    FindPartOnRay = true,
    FindPartOnRayWithIgnoreList = true,
    FindPartOnRayWithWhitelist = true,
}

local function findTarget()
    local cfg = Config.SilentAim
    local viewport = Camera.ViewportSize
    local center = Vector2.new(viewport.X / 2, viewport.Y / 2)
    local bestPos, bestPart, bestDist = nil, nil, cfg.FOV

    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            local char, _, root = getAlive(player)
            if char then
                local part = char:FindFirstChild(cfg.TargetPart)
                if not (part and part:IsA("BasePart")) then part = root end
                local world = part.Position
                if (Camera.CFrame.Position - world).Magnitude <= cfg.MaxDistance then
                    local screen, onScreen = Camera:WorldToViewportPoint(world)
                    if onScreen and screen.Z > 0 then
                        local d = (Vector2.new(screen.X, screen.Y) - center).Magnitude
                        if d < bestDist then
                            bestDist = d
                            bestPos = world
                            bestPart = part
                        end
                    end
                end
            end
        end
    end
    return bestPos, bestPart
end

-- Returns a new direction toward the target, or nil when the cast should be left alone.
local function redirectedDirection(origin, direction)
    local sa = Config.SilentAim
    if not currentTargetPos then return nil end
    if sa.RequireTool and not toolEquipped then return nil end
    local mag = direction.Magnitude
    if mag < 1e-3 or mag ~= mag then return nil end

    local cf = Camera.CFrame
    if (origin - cf.Position).Magnitude > sa.MaxOriginDistance
        or direction.Unit:Dot(cf.LookVector) < math.cos(math.rad(sa.MaxAngleDeg)) then
        stats.rejected += 1
        return nil
    end

    local toTarget = currentTargetPos - origin
    local dist = toTarget.Magnitude
    if dist < 1e-3 then return nil end
    -- Keep the original reach but never stop short of the target.
    return toTarget.Unit * math.max(mag, dist + 5)
end

local dead = false
local oldNamecall, oldIndex = nil, nil
local namecallInstalled, indexInstalled = false, false
local mouseObj = nil

local function ensureNamecallHook()
    if namecallInstalled then return true end
    if not HAS_HOOKMETA then return false end
    -- The hook body avoids Instance method calls so the namecall method state stays intact.
    oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
        local method = getnamecallmethod()
        if dead then return oldNamecall(self, ...) end

        local isCast = CAST_METHODS[method]
        local isRemote = method == "FireServer" or method == "InvokeServer"
        if (isCast or (isRemote and Debug.LogCalls)) and not checkcaller() then
            if Debug.LogCalls then logCall(self, method, ...) end
            if isCast then
                stats.seen[method] = (stats.seen[method] or 0) + 1
                local sa = Config.SilentAim
                if sa.Enabled and sa.Mode and self == Workspace then
                    if method == "Raycast" then
                        local origin, direction = ...
                        if typeof(origin) == "Vector3" and typeof(direction) == "Vector3" then
                            local nd = redirectedDirection(origin, direction)
                            if nd then
                                stats.redirected[method] = (stats.redirected[method] or 0) + 1
                                return oldNamecall(self, origin, nd, select(3, ...))
                            end
                        end
                    else
                        local ray = ...
                        if typeof(ray) == "Ray" then
                            local nd = redirectedDirection(ray.Origin, ray.Direction)
                            if nd then
                                stats.redirected[method] = (stats.redirected[method] or 0) + 1
                                return oldNamecall(self, Ray.new(ray.Origin, nd), select(2, ...))
                            end
                        end
                    end
                end
            end
        end
        return oldNamecall(self, ...)
    end))
    namecallInstalled = true
    return true
end

local function ensureIndexHook()
    if indexInstalled then return true end
    if not HAS_HOOKMETA then return false end
    local ok, m = pcall(function() return LocalPlayer:GetMouse() end)
    if not ok or not m then return false end
    mouseObj = m
    oldIndex = hookmetamethod(game, "__index", newcclosure(function(self, key)
        if (key == "Hit" or key == "Target") and self == mouseObj and not dead
            and currentTargetPos and Config.SilentAim.Enabled and Config.SilentAim.HookMouse
            and not checkcaller() then
            if key == "Hit" then
                stats.mouse += 1
                return CFrame.new(currentTargetPos)
            elseif currentTargetPart then
                stats.mouse += 1
                return currentTargetPart
            end
        end
        return oldIndex(self, key)
    end))
    indexInstalled = true
    return true
end

-- The closures keep their upvalues alive on purpose: after unload they are inert (dead = true)
-- and still forward every call, even if restoring the original metamethod fails.
local function removeHooks()
    dead = true
    if namecallInstalled then
        pcall(hookmetamethod, game, "__namecall", oldNamecall)
        namecallInstalled = false
    end
    if indexInstalled then
        pcall(hookmetamethod, game, "__index", oldIndex)
        indexInstalled = false
    end
end

local function setSilentAim(v)
    if v then
        if not Config.SilentAim.Mode then
            warn("[Crim] Silent aim Mode is nil (disabled). Set Config.SilentAim.Mode = \"Auto\".")
            return
        end
        if not ensureNamecallHook() then
            warn("[Crim] This executor lacks hookmetamethod/getnamecallmethod/newcclosure/checkcaller. Silent aim stays off.")
            return
        end
    end
    Config.SilentAim.Enabled = v
end

local function setMouseHook(v)
    if v and not ensureIndexHook() then
        warn("[Crim] Could not install the Mouse.Hit/Target hook on this executor.")
        return
    end
    Config.SilentAim.HookMouse = v
end

local function setLogCalls(v)
    if v then
        if not ensureNamecallHook() then
            warn("[Crim] Logging needs hookmetamethod/getnamecallmethod/newcclosure/checkcaller.")
            return
        end
        logSeen, logBudget = {}, 80
        print("[Crim][log] logging on: fire a gun now. Each distinct cast method / remote prints once (max 80).")
    end
    Debug.LogCalls = v
end

local function printAimStatus()
    local sa = Config.SilentAim
    print(string.format("[Crim][aim] hook=%s enabled=%s mode=%s target=%s mouseSpoof=%s",
        tostring(namecallInstalled), tostring(sa.Enabled), tostring(sa.Mode),
        currentTargetPos and "yes" or "none", tostring(sa.HookMouse)))
    for method in pairs(CAST_METHODS) do
        print(string.format("[Crim][aim] %s: seen=%d redirected=%d",
            method, stats.seen[method] or 0, stats.redirected[method] or 0))
    end
    print(string.format("[Crim][aim] rejected by caller filter=%d, Mouse.Hit/Target spoofed=%d",
        stats.rejected, stats.mouse))
end

---------------------------------------------------------------------------
-- Rainbow gun (client-side only: other players do not see it)
---------------------------------------------------------------------------
local rainbow = { originals = setmetatable({}, { __mode = "k" }), parts = {}, nextScan = 0 }

local function restorePart(part, o)
    pcall(function()
        part.Color = o.Color
        part.Material = o.Material
    end)
end

local function restoreRainbow()
    for part, o in pairs(rainbow.originals) do restorePart(part, o) end
    rainbow.originals = setmetatable({}, { __mode = "k" })
    rainbow.parts = {}
end

local function collectRainbowParts()
    local list = {}
    local char = LocalPlayer.Character
    if char then
        for _, child in ipairs(char:GetChildren()) do
            if child:IsA("Tool") then
                for _, d in ipairs(child:GetDescendants()) do
                    if d:IsA("BasePart") then list[#list + 1] = d end
                end
            end
        end
    end
    if Config.Misc.RainbowViewmodel and Camera then
        for _, d in ipairs(Camera:GetDescendants()) do
            if d:IsA("BasePart") and not (char and d:IsDescendantOf(char)) then
                list[#list + 1] = d
            end
        end
    end
    return list
end

local function updateRainbow()
    local m = Config.Misc
    if not m.RainbowGun then
        if next(rainbow.originals) ~= nil then restoreRainbow() end
        return
    end

    local now = os.clock()
    if now >= rainbow.nextScan then
        rainbow.nextScan = now + 0.25
        rainbow.parts = collectRainbowParts()
        local inList = {}
        for _, p in ipairs(rainbow.parts) do inList[p] = true end
        for part, o in pairs(rainbow.originals) do
            if not inList[part] then
                restorePart(part, o)
                rainbow.originals[part] = nil
            end
        end
    end

    local color = Color3.fromHSV((now * m.RainbowSpeed * 0.1) % 1, 1, 1)
    for _, part in ipairs(rainbow.parts) do
        if part.Parent then
            local o = rainbow.originals[part]
            if not o then
                o = { Color = part.Color, Material = part.Material }
                rainbow.originals[part] = o
            end
            part.Color = color
            local wantMaterial = m.RainbowNeon and Enum.Material.Neon or o.Material
            if part.Material ~= wantMaterial then part.Material = wantMaterial end
        end
    end
end

---------------------------------------------------------------------------
-- Main loop
---------------------------------------------------------------------------
local connections = {}
local accEsp = 0

connections[#connections + 1] = RunService.RenderStepped:Connect(function(dt)
    Camera = Workspace.CurrentCamera or Camera
    updateCrosshair(dt)

    accEsp += dt
    if accEsp >= 1 / Config.Esp.UpdateHz then
        local step = accEsp
        accEsp = 0
        if Config.Esp.Enabled then
            for player, obj in pairs(espObjects) do updateEspFor(player, obj, step) end
        else
            for _, obj in pairs(espObjects) do hideEsp(obj) end
        end
    end

    local sa = Config.SilentAim
    if sa.Enabled and sa.Mode then
        local char = LocalPlayer.Character
        toolEquipped = char ~= nil and char:FindFirstChildOfClass("Tool") ~= nil
        currentTargetPos, currentTargetPart = findTarget()
    else
        currentTargetPos, currentTargetPart = nil, nil
    end
    fovRing.Visible = sa.Enabled and sa.ShowFOV
    if fovRing.Visible then fovRing.Size = UDim2.fromOffset(sa.FOV * 2, sa.FOV * 2) end

    updateRainbow()
end)

connections[#connections + 1] = Players.PlayerAdded:Connect(createEsp)
connections[#connections + 1] = Players.PlayerRemoving:Connect(destroyEsp)
for _, p in ipairs(Players:GetPlayers()) do createEsp(p) end

---------------------------------------------------------------------------
-- Unload (single cleanup path)
---------------------------------------------------------------------------
local Window
local function unload()
    Config.Esp.Enabled = false
    Config.SilentAim.Enabled = false
    Config.Misc.RainbowGun = false
    Debug.LogCalls = false
    for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
    table.clear(connections)
    for _, c in pairs(playerConns) do pcall(function() c:Disconnect() end) end
    table.clear(playerConns)
    removeHooks()
    restoreRainbow()
    if Window and Window.Destroy then pcall(function() Window:Destroy() end) end
    pcall(function() Gui:Destroy() end)
    env.__CRIM_TOOL_UNLOAD = nil
end
env.__CRIM_TOOL_UNLOAD = unload

---------------------------------------------------------------------------
-- UI definition (shared by WindUI and the fallback menu)
---------------------------------------------------------------------------
local function toggle(tab, title, get, set) return { tab = tab, title = title, get = get, set = set } end
local function slider(tab, title, min, max, step, get, set)
    return { tab = tab, title = title, min = min, max = max, step = step, get = get, set = set }
end

local TabOrder = { "ESP", "Crosshair", "Silent Aim", "Misc" }

local Toggles = {
    toggle("ESP", "Enable ESP", function() return Config.Esp.Enabled end, function(v) Config.Esp.Enabled = v end),
    toggle("ESP", "Box", function() return Config.Esp.Box end, function(v) Config.Esp.Box = v end),
    toggle("ESP", "Health bar", function() return Config.Esp.Health end, function(v) Config.Esp.Health = v end),
    toggle("ESP", "Health number", function() return Config.Esp.HealthText end, function(v) Config.Esp.HealthText = v end),
    toggle("ESP", "Name", function() return Config.Esp.Name end, function(v) Config.Esp.Name = v end),
    toggle("ESP", "Distance", function() return Config.Esp.Distance end, function(v) Config.Esp.Distance = v end),
    toggle("ESP", "Bounty", function() return Config.Esp.Bounty end, function(v) Config.Esp.Bounty = v end),
    toggle("Crosshair", "Crosshair", function() return Config.Crosshair.Enabled end, function(v) Config.Crosshair.Enabled = v end),
    toggle("Crosshair", "Spin", function() return Config.Crosshair.Spin end, function(v) Config.Crosshair.Spin = v end),
    toggle("Crosshair", "Arms", function() return Config.Crosshair.Arms end, function(v) Config.Crosshair.Arms = v layoutCrosshair() end),
    toggle("Crosshair", "Center dot", function() return Config.Crosshair.Dot end, function(v) Config.Crosshair.Dot = v layoutCrosshair() end),
    toggle("Silent Aim", "Silent aim", function() return Config.SilentAim.Enabled end, setSilentAim),
    toggle("Silent Aim", "Show FOV ring", function() return Config.SilentAim.ShowFOV end, function(v) Config.SilentAim.ShowFOV = v end),
    toggle("Silent Aim", "Only while Tool equipped", function() return Config.SilentAim.RequireTool end, function(v) Config.SilentAim.RequireTool = v end),
    toggle("Silent Aim", "Mouse.Hit spoof (fallback)", function() return Config.SilentAim.HookMouse end, setMouseHook),
    toggle("Misc", "Rainbow gun", function() return Config.Misc.RainbowGun end, function(v) Config.Misc.RainbowGun = v end),
    toggle("Misc", "Rainbow: viewmodel too", function() return Config.Misc.RainbowViewmodel end, function(v) Config.Misc.RainbowViewmodel = v end),
    toggle("Misc", "Rainbow: neon material", function() return Config.Misc.RainbowNeon end, function(v) Config.Misc.RainbowNeon = v end),
    toggle("Misc", "Log gun calls (diagnostic)", function() return Debug.LogCalls end, setLogCalls),
}

local Sliders = {
    slider("ESP", "Max distance", 100, 2000, 50, function() return Config.Esp.MaxDistance end, function(v) Config.Esp.MaxDistance = v end),
    slider("ESP", "Update rate (Hz)", 10, 60, 5, function() return Config.Esp.UpdateHz end, function(v) Config.Esp.UpdateHz = v end),
    slider("Crosshair", "Spin speed", 30, 720, 30, function() return Config.Crosshair.SpinSpeed end, function(v) Config.Crosshair.SpinSpeed = v end),
    slider("Crosshair", "Size", 4, 40, 2, function() return Config.Crosshair.Size end, function(v) Config.Crosshair.Size = v layoutCrosshair() end),
    slider("Crosshair", "Gap", 0, 20, 1, function() return Config.Crosshair.Gap end, function(v) Config.Crosshair.Gap = v layoutCrosshair() end),
    slider("Crosshair", "Thickness", 1, 5, 1, function() return Config.Crosshair.Thickness end, function(v) Config.Crosshair.Thickness = v layoutCrosshair() end),
    slider("Crosshair", "Dot size", 1, 10, 1, function() return Config.Crosshair.DotSize end, function(v) Config.Crosshair.DotSize = v layoutCrosshair() end),
    slider("Silent Aim", "FOV (px)", 30, 500, 10, function() return Config.SilentAim.FOV end, function(v) Config.SilentAim.FOV = v end),
    slider("Silent Aim", "Caller max angle (deg)", 5, 90, 5, function() return Config.SilentAim.MaxAngleDeg end, function(v) Config.SilentAim.MaxAngleDeg = v end),
    slider("Silent Aim", "Caller max origin dist", 10, 100, 5, function() return Config.SilentAim.MaxOriginDistance end, function(v) Config.SilentAim.MaxOriginDistance = v end),
    slider("Misc", "Rainbow speed", 1, 20, 1, function() return Config.Misc.RainbowSpeed end, function(v) Config.Misc.RainbowSpeed = v end),
}

local Buttons = {
    { tab = "Silent Aim", title = "Silent aim status (print)", run = printAimStatus },
    { tab = "Misc", title = "Scan for bounty", run = scanBounty },
    { tab = "Misc", title = "Unload", run = unload },
}

---------------------------------------------------------------------------
-- WindUI (API written from memory: verify against the current WindUI docs)
---------------------------------------------------------------------------
local function buildWindUI()
    local WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()
    Window = WindUI:CreateWindow({ Title = "Criminality" })
    local tabs = {}
    for _, name in ipairs(TabOrder) do tabs[name] = Window:Tab({ Title = name }) end
    for _, t in ipairs(Toggles) do
        tabs[t.tab]:Toggle({ Title = t.title, Value = t.get(), Callback = t.set })
    end
    for _, s in ipairs(Sliders) do
        tabs[s.tab]:Slider({
            Title = s.title, Value = { Min = s.min, Max = s.max, Default = s.get() },
            Step = s.step, Callback = s.set,
        })
    end
    for _, b in ipairs(Buttons) do
        tabs[b.tab]:Button({ Title = b.title, Callback = b.run })
    end
end

---------------------------------------------------------------------------
-- Fallback touch menu (plain Roblox GUI, works without WindUI)
---------------------------------------------------------------------------
local function buildFallbackMenu()
    local openBtn = make("TextButton", {
        Text = "Crim", Size = UDim2.fromOffset(56, 32), Position = UDim2.fromOffset(8, 8),
        BackgroundColor3 = Color3.fromRGB(35, 35, 45), TextColor3 = Color3.new(1, 1, 1),
        Font = Enum.Font.GothamBold, TextSize = 14, BorderSizePixel = 0,
    }, Gui)
    local panel = make("ScrollingFrame", {
        Size = UDim2.fromOffset(250, 320), Position = UDim2.fromOffset(8, 46),
        BackgroundColor3 = Color3.fromRGB(25, 25, 30), BorderSizePixel = 0,
        CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollBarThickness = 4, Visible = true,
    }, Gui)
    make("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, panel)
    make("UIPadding", { PaddingTop = UDim.new(0, 4), PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4) }, panel)
    openBtn.Activated:Connect(function() panel.Visible = not panel.Visible end)

    local order = 0
    local function nextOrder() order += 1 return order end
    local function button(text)
        return make("TextButton", {
            Text = text, Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = Color3.fromRGB(45, 45, 58),
            TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.Gotham, TextSize = 14,
            BorderSizePixel = 0, LayoutOrder = nextOrder(),
        }, panel)
    end

    for _, t in ipairs(Toggles) do
        local b = button("")
        local function refresh() b.Text = t.title .. ": " .. (t.get() and "ON" or "OFF") end
        refresh()
        b.Activated:Connect(function()
            t.set(not t.get())
            refresh()
        end)
    end
    for _, s in ipairs(Sliders) do
        local row = make("Frame", { Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1, LayoutOrder = nextOrder() }, panel)
        local label = make("TextLabel", {
            Size = UDim2.new(1, -64, 1, 0), BackgroundTransparency = 1, TextColor3 = Color3.new(1, 1, 1),
            Font = Enum.Font.Gotham, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left,
        }, row)
        local function refresh() label.Text = s.title .. ": " .. tostring(s.get()) end
        local function step(dir)
            s.set(math.clamp(s.get() + dir * s.step, s.min, s.max))
            refresh()
        end
        local minus = make("TextButton", { Text = "-", Size = UDim2.fromOffset(28, 28), Position = UDim2.new(1, -62, 0, 1),
            BackgroundColor3 = Color3.fromRGB(45, 45, 58), TextColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0,
            Font = Enum.Font.GothamBold, TextSize = 16 }, row)
        local plus = make("TextButton", { Text = "+", Size = UDim2.fromOffset(28, 28), Position = UDim2.new(1, -30, 0, 1),
            BackgroundColor3 = Color3.fromRGB(45, 45, 58), TextColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0,
            Font = Enum.Font.GothamBold, TextSize = 16 }, row)
        minus.Activated:Connect(function() step(-1) end)
        plus.Activated:Connect(function() step(1) end)
        refresh()
    end
    for _, bt in ipairs(Buttons) do
        local b = button(bt.title)
        b.Activated:Connect(bt.run)
    end
end

local okWind, errWind = pcall(buildWindUI)
if not okWind then
    warn("[Crim] WindUI unavailable (" .. tostring(errWind) .. "). Using the built-in touch menu.")
    if Window and Window.Destroy then pcall(function() Window:Destroy() end) end
    Window = nil
    buildFallbackMenu()
end

--[[
  RECIPE: confirming / fixing the silent aim hit path in Criminality
  1. Enable "Silent aim", fire at a player inside the FOV ring, then tap "Silent aim status (print)".
       - redirected > 0 for some method  -> the hook is catching the gun's cast. Check in game that
         shots now land on the target; if the server still ignores them, the hit result is
         validated server side and needs a remote-based mode (step 3).
       - seen > 0 but redirected = 0 and "rejected" grows -> the caller filter blocks the gun's cast.
         Raise "Caller max angle" / "Caller max origin dist" in steps.
       - seen = 0 for every method -> the gun does not cast through these namecalls
         (different API, called without method syntax, or hit detection happens elsewhere).
  2. Turn on "Log gun calls (diagnostic)" and fire once. Each distinct cast method and each distinct
     RemoteEvent/RemoteFunction prints once with argument types.
  3. Send me the log lines containing the weapon remote (path + argument types, and for the hit
     argument whether it is an Instance or a Vector3). I will add a "Remote" mode for exactly that
     remote. I will not guess names or argument order.
  4. If shots follow the touch point rather than the screen center, target selection must use that
     point instead of the viewport center. Verify by watching where the crosshair/shots go.
  5. "Mouse.Hit spoof" is a fallback for games that read Mouse.Hit/Target. It also affects any game
     script that reads them while a target is locked (interactions), so keep it off unless needed.

  BOUNTY: if no "Bounty:" label shows, tap "Scan for bounty" in Misc. If it prints a path, set
  Config.Esp.BountySource (kind/name) to that value. If it prints "nothing named *bounty*", the
  value is stored under another name or in a GUI/remote; send me the Player's children, attributes
  and the on-screen bounty text path.
]]
