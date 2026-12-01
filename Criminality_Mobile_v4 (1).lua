--[[
  Criminality mobile build v4: ESP, silent aim, CAMERA AIM, target selection, crosshair,
  rainbow gun, FOV changer. Criminality only (checked by place name at runtime).

  Status: NOT run in-game by the author. Not compiled here.

  New in v4 (mobile focus):
    - Camera aim: turns the camera toward the selected target. It needs NO hooks, so it works on
      executors that lack hookmetamethod. Modes: "Hold button" (floating AIM button, hold it with a
      finger) or "Always". Strength slider = how hard the camera is pulled per frame.
    - Silent aim: now also catches casts made without method syntax (workspace.Raycast(...)) via an
      optional "Deep cast hook" (slower, off by default). Status print shows what was seen.
    - Errors show on screen as a toast (once per distinct error) so you do not need a console.
    - Per-frame work is isolated: one failing part (e.g. ESP) no longer stops aim/camera/rainbow.
    - Buttons moved off the Roblox top-left icons, touch targets enlarged.
    - Everything runs from one render step placed right after the default camera script.

  Unconfirmed game facts (nothing below is verified for Criminality):
    - That the gun hit path goes through Raycast / FindPartOnRay* (see recipe at the bottom).
    - That Criminality uses the default Roblox camera script (camera aim assumes it).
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
local MarketplaceService = game:GetService("MarketplaceService")
local UserInputService = game:GetService("UserInputService")

---------------------------------------------------------------------------
-- Criminality-only guard
---------------------------------------------------------------------------
do
    -- Shown on screen because most mobile executors have no visible console.
    local function blockedNotice(text)
        warn("[Crim] " .. text)
        pcall(function()
            local g = Instance.new("ScreenGui")
            g.ResetOnSpawn = false
            g.IgnoreGuiInset = true
            g.DisplayOrder = 100000
            local parent
            if type(gethui) == "function" then
                local okh, h = pcall(gethui)
                if okh then parent = h end
            end
            parent = parent or Players.LocalPlayer:WaitForChild("PlayerGui")
            g.Parent = parent
            local l = Instance.new("TextLabel")
            l.Size = UDim2.new(0.92, 0, 0, 90)
            l.Position = UDim2.new(0.04, 0, 0, 70)
            l.BackgroundColor3 = Color3.fromRGB(120, 25, 25)
            l.TextColor3 = Color3.new(1, 1, 1)
            l.TextWrapped = true
            l.TextSize = 15
            l.Font = Enum.Font.GothamBold
            l.Text = text
            l.Parent = g
            task.delay(12, function() g:Destroy() end)
        end)
    end

    local ok, info = pcall(function() return MarketplaceService:GetProductInfo(game.PlaceId) end)
    if ok and type(info) == "table" and type(info.Name) == "string" then
        if not string.find(string.lower(info.Name), "criminality", 1, true) and not env.__CRIM_FORCE then
            blockedNotice("Crim stopped: this place is \"" .. info.Name
                .. "\", not Criminality. Run getgenv().__CRIM_FORCE = true first to override.")
            return
        end
    else
        warn("[Crim] Could not read the place name; running without the Criminality check.")
    end
end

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
        Weapon = true,
        Tracers = false,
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
        DotSize = 3,
        Spin = true,
        SpinSpeed = 180,
        Size = 10,
        Gap = 4,
        Thickness = 2,
        Color = Color3.fromRGB(255, 255, 255),
    },
    -- Target selection shared by silent aim and camera aim.
    SilentAim = {
        Enabled = false,
        ShowFOV = true,
        ShowTargetHud = true,
        ShowTracer = true,
        ShowLockButton = true,
        FOV = 150,               -- pixels from the screen center
        TargetPart = "Head",     -- Head | Torso | Root | Nearest | Random
        Priority = "Crosshair",  -- Crosshair | Distance | Health
        MaxDistance = 600,
        WallCheck = false,
        HitChance = 100,         -- percent of casts that get redirected
        LeadMs = 0,              -- target velocity * LeadMs/1000. UNCALIBRATED
        Mode = "Auto",           -- nil = disabled. UNCONFIRMED for this game.
        HookMouse = false,       -- spoof Mouse.Hit / Mouse.Target
        HookIndexCasts = false,  -- also catch workspace.Raycast(...) calls without method syntax. Slower.
        -- Caller filter. UNCALIBRATED: tune with the sliders if "rejected" climbs in the status print.
        MaxOriginDistance = 40,
        MaxAngleDeg = 35,
        RequireTool = false,
    },
    CameraAim = {
        Enabled = false,
        Mode = "Hold button",    -- "Hold button" | "Always"
        Strength = 35,           -- percent pull per 1/60 s. 100 = snap. UNCALIBRATED
        RequireTool = false,
        ShowButton = true,
    },
    Misc = {
        RainbowGun = false,
        RainbowSpeed = 5,
        RainbowViewmodel = true,
        RainbowNeon = false,
        CustomFov = false,
        FovValue = 90,
    },
}

local PART_VALUES = { "Head", "Torso", "Root", "Nearest", "Random" }
local PRIORITY_VALUES = { "Crosshair", "Distance", "Health" }
local CAMMODE_VALUES = { "Hold button", "Always" }

local ACCENT = Color3.fromRGB(120, 100, 255)
local TARGET_COLOR = Color3.fromRGB(255, 70, 70)
local LOCK_COLOR = Color3.fromRGB(255, 215, 0)

local HAS_HOOKMETA = type(hookmetamethod) == "function"
    and type(getnamecallmethod) == "function"
    and type(newcclosure) == "function"
    and type(checkcaller) == "function"

-- Runtime state shared by ESP, aim and UI
local lockedPlayer = nil
local currentTarget = nil     -- table from findTarget() while silent aim or camera aim is enabled
local currentTargetPos, currentTargetPart = nil, nil
local aimHeld, aimInput = false, nil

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

-- Toast (also used to surface errors on screen)
local toastLabel = make("TextLabel", {
    AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 104),
    Size = UDim2.fromOffset(300, 28), BackgroundColor3 = Color3.fromRGB(18, 18, 24),
    BackgroundTransparency = 0.1, TextColor3 = Color3.new(1, 1, 1), TextWrapped = true,
    Font = Enum.Font.GothamBold, TextSize = 13, BorderSizePixel = 0, Visible = false,
}, Gui)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, toastLabel)
local toastToken = 0
local function notify(msg, seconds)
    print("[Crim] " .. msg)
    toastToken += 1
    local token = toastToken
    toastLabel.Text = msg
    toastLabel.Visible = true
    task.delay(seconds or 2.5, function()
        if toastToken == token and toastLabel.Parent then toastLabel.Visible = false end
    end)
end

-- A line between two screen points drawn with a rotated Frame
local function newLine(color, parent)
    return make("Frame", {
        BackgroundColor3 = color, BorderSizePixel = 0, AnchorPoint = Vector2.new(0.5, 0.5), Visible = false,
    }, parent)
end

local function setLine(frame, a, b, thickness)
    local delta = b - a
    local len = delta.Magnitude
    if len < 1 or len ~= len or len > 20000 then
        frame.Visible = false
        return
    end
    frame.Size = UDim2.fromOffset(len, thickness)
    frame.Position = UDim2.fromOffset((a.X + b.X) / 2, (a.Y + b.Y) / 2)
    frame.Rotation = math.deg(math.atan2(delta.Y, delta.X))
    frame.Visible = true
end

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

local function oneOf(list, v)
    for _, x in ipairs(list) do
        if x == v then return true end
    end
    return false
end

-- Runs fn; the first time a distinct error appears it is shown on screen.
local seenErrors = {}
local function safe(label, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        local msg = label .. ": " .. tostring(err)
        if not seenErrors[msg] then
            seenErrors[msg] = true
            warn("[Crim][error] " .. msg)
            notify("ERR " .. string.sub(msg, 1, 90), 6)
        end
    end
end

---------------------------------------------------------------------------
-- Bounty: per-player runtime resolver (works for players who join later)
---------------------------------------------------------------------------
local bountyState = {}       -- [Player] = { read = fn|nil, failures = n, nextScan = t }
local bountyAnnounced = false

local function nameMatches(name)
    return string.find(string.lower(name), "bounty", 1, true) ~= nil
end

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
        st.read = nil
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
    notify("Bounty scan done: " .. found .. " hit(s), see console")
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
        tracer = newLine(Color3.new(1, 1, 1), espFolder),
        hpText = makeLabel({
            Size = UDim2.fromOffset(34, 12), AnchorPoint = Vector2.new(1, 0.5), TextSize = 10,
            TextXAlignment = Enum.TextXAlignment.Right,
        }),
        name = makeLabel({ AnchorPoint = Vector2.new(0.5, 1) }),
        weapon = makeLabel({ AnchorPoint = Vector2.new(0.5, 0), TextSize = 11, TextColor3 = Color3.fromRGB(200, 200, 210) }),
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
    obj.tracer.Visible = false
    obj.hpText.Visible = false
    obj.name.Visible = false
    obj.weapon.Visible = false
    obj.bounty.Visible = false
end

local function destroyEsp(player)
    bountyState[player] = nil
    if lockedPlayer == player then lockedPlayer = nil end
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
    obj.tracer:Destroy()
    obj.hpText:Destroy()
    obj.name:Destroy()
    obj.weapon:Destroy()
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

    local rp = root.Position
    local head = char:FindFirstChild("Head")
    local topY = (head and head:IsA("BasePart")) and (head.Position.Y + head.Size.Y / 2 + 0.25) or (rp.Y + 2.75)
    local hip = hum.HipHeight > 0 and hum.HipHeight or 2
    local botY = rp.Y - (root.Size.Y / 2 + hip)

    local top = Camera:WorldToViewportPoint(Vector3.new(rp.X, topY, rp.Z))
    local bottom = Camera:WorldToViewportPoint(Vector3.new(rp.X, botY, rp.Z))
    if top.Z <= 0 or bottom.Z <= 0 then hideEsp(obj) return end

    local vp = Camera.ViewportSize
    local height = bottom.Y - top.Y
    if height < 4 or height > 4000 then hideEsp(obj) return end
    local w = math.floor(height * 0.6)
    local h = math.floor(height)
    local x = math.floor(top.X - w / 2)
    local y = math.floor(top.Y)
    if x > vp.X or x + w < 0 or y > vp.Y or y + h < 0 then hideEsp(obj) return end

    local isLocked = lockedPlayer == player
    local isTarget = currentTarget ~= nil and currentTarget.player == player
    local boxColor = cfg.BoxColor
    if isLocked then boxColor = LOCK_COLOR elseif isTarget then boxColor = TARGET_COLOR end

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
        obj.stroke.Color = boxColor
    end

    if cfg.Tracers then
        obj.tracer.BackgroundColor3 = boxColor
        setLine(obj.tracer, Vector2.new(vp.X / 2, vp.Y), Vector2.new(top.X, bottom.Y), 1)
    else
        obj.tracer.Visible = false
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
    if isLocked then parts[#parts + 1] = "[LOCK]" end
    if cfg.Name then parts[#parts + 1] = player.DisplayName end
    if cfg.Distance then parts[#parts + 1] = string.format("[%dm]", math.floor(dist)) end
    obj.name.Visible = #parts > 0
    if #parts > 0 then
        obj.name.Text = table.concat(parts, " ")
        obj.name.TextColor3 = isLocked and LOCK_COLOR or Color3.new(1, 1, 1)
        obj.name.Position = UDim2.fromOffset(math.floor(top.X), y - 3)
    end

    local yOff = y + h + 2
    local tool = cfg.Weapon and char:FindFirstChildOfClass("Tool") or nil
    obj.weapon.Visible = tool ~= nil
    if tool then
        obj.weapon.Text = tool.Name
        obj.weapon.Position = UDim2.fromOffset(math.floor(top.X), yOff)
        yOff += 13
    end

    local bounty = cfg.Bounty and readBounty(player) or nil
    obj.bounty.Visible = bounty ~= nil
    if bounty then
        obj.bounty.Text = "Bounty: " .. formatNumber(bounty)
        obj.bounty.Position = UDim2.fromOffset(math.floor(top.X), yOff)
    end
end

local accEsp = 0
local function updateEspAll(dt)
    accEsp += dt
    if accEsp < 1 / Config.Esp.UpdateHz then return end
    local step = accEsp
    accEsp = 0
    if Config.Esp.Enabled then
        for player, obj in pairs(espObjects) do updateEspFor(player, obj, step) end
    else
        for _, obj in pairs(espObjects) do hideEsp(obj) end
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

---------------------------------------------------------------------------
-- Aim visuals: FOV ring, target card, line to target, LOCK and AIM buttons
---------------------------------------------------------------------------
local fovRing = make("Frame", {
    BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5), Visible = false,
}, Gui)
make("UICorner", { CornerRadius = UDim.new(1, 0) }, fovRing)
local ringStroke = make("UIStroke", {
    Thickness = 1.5, Color = Color3.new(1, 1, 1), Transparency = 0.35,
    ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
}, fovRing)

local aimLine = newLine(TARGET_COLOR, Gui)

local hud = make("Frame", {
    AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 52), Size = UDim2.fromOffset(200, 46),
    BackgroundColor3 = Color3.fromRGB(18, 18, 24), BackgroundTransparency = 0.12, BorderSizePixel = 0, Visible = false,
}, Gui)
make("UICorner", { CornerRadius = UDim.new(0, 8) }, hud)
local hudStroke = make("UIStroke", { Thickness = 1.5, Color = TARGET_COLOR, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, hud)
local hudName = make("TextLabel", {
    BackgroundTransparency = 1, Position = UDim2.fromOffset(8, 3), Size = UDim2.fromOffset(184, 18),
    Font = Enum.Font.GothamBold, TextSize = 14, TextColor3 = Color3.new(1, 1, 1),
    TextXAlignment = Enum.TextXAlignment.Left, Text = "",
}, hud)
local hudSub = make("TextLabel", {
    BackgroundTransparency = 1, Position = UDim2.fromOffset(8, 20), Size = UDim2.fromOffset(184, 14),
    Font = Enum.Font.Gotham, TextSize = 11, TextColor3 = Color3.fromRGB(190, 190, 205),
    TextXAlignment = Enum.TextXAlignment.Left, Text = "",
}, hud)
local hudBarBg = make("Frame", {
    Position = UDim2.fromOffset(8, 37), Size = UDim2.fromOffset(184, 5),
    BackgroundColor3 = Color3.fromRGB(45, 45, 55), BorderSizePixel = 0,
}, hud)
make("UICorner", { CornerRadius = UDim.new(1, 0) }, hudBarBg)
local hudBarFill = make("Frame", { Size = UDim2.fromScale(1, 1), BorderSizePixel = 0 }, hudBarBg)
make("UICorner", { CornerRadius = UDim.new(1, 0) }, hudBarFill)

-- LOCK button: left side, above the movement thumbstick area
local lockBtn = make("TextButton", {
    AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 10, 0.36, 0), Size = UDim2.fromOffset(76, 40),
    BackgroundColor3 = Color3.fromRGB(30, 30, 40), TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold, TextSize = 14, Text = "LOCK", BorderSizePixel = 0, Visible = false,
}, Gui)
make("UICorner", { CornerRadius = UDim.new(0, 10) }, lockBtn)
local lockStroke = make("UIStroke", { Thickness = 1.5, Color = ACCENT, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, lockBtn)

-- AIM button: right side. Hold it with a finger for "Hold button" camera aim.
local aimBtn = make("TextButton", {
    AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -16, 0.34, 0), Size = UDim2.fromOffset(68, 68),
    BackgroundColor3 = Color3.fromRGB(30, 30, 40), TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold, TextSize = 15, Text = "AIM", BorderSizePixel = 0, Visible = false,
}, Gui)
make("UICorner", { CornerRadius = UDim.new(1, 0) }, aimBtn)
local aimStroke = make("UIStroke", { Thickness = 2, Color = ACCENT, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, aimBtn)

aimBtn.InputBegan:Connect(function(input)
    local t = input.UserInputType
    if t == Enum.UserInputType.Touch or t == Enum.UserInputType.MouseButton1 then
        aimHeld = true
        aimInput = input
    end
end)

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
-- Target selection (shared by silent aim and camera aim)
---------------------------------------------------------------------------
local toolEquipped = false
local stats = { seen = {}, redirected = {}, rejected = 0, mouse = 0, missedRoll = 0, camSteps = 0 }
local CAST_METHODS = {
    Raycast = true,
    FindPartOnRay = true,
    FindPartOnRayWithIgnoreList = true,
    FindPartOnRayWithWhitelist = true,
}

local wallParams = RaycastParams.new()
wallParams.FilterType = Enum.RaycastFilterType.Exclude

local function isVisible(worldPos, targetChar)
    local ignore = { Camera }
    if LocalPlayer.Character then ignore[2] = LocalPlayer.Character end
    wallParams.FilterDescendantsInstances = ignore
    local origin = Camera.CFrame.Position
    local result = Workspace:Raycast(origin, worldPos - origin, wallParams)
    return result == nil or result.Instance:IsDescendantOf(targetChar)
end

local function asPart(inst, fallback)
    if inst and inst:IsA("BasePart") then return inst end
    return fallback
end

local randomChoice, randomUntil = "Head", 0
local function pickPart(char, root, cfg, center)
    local mode = cfg.TargetPart
    local head = asPart(char:FindFirstChild("Head"), root)
    local torso = asPart(char:FindFirstChild("UpperTorso") or char:FindFirstChild("Torso"), root)

    if mode == "Head" then return head end
    if mode == "Torso" then return torso end
    if mode == "Root" then return root end
    if mode == "Random" then
        local now = os.clock()
        if now >= randomUntil then
            randomUntil = now + 0.5
            randomChoice = ({ "Head", "Torso", "Root" })[math.random(1, 3)]
        end
        if randomChoice == "Head" then return head end
        if randomChoice == "Torso" then return torso end
        return root
    end

    -- Nearest: the candidate part closest to the screen center
    local best, bestD = root, math.huge
    for _, p in ipairs({ head, torso, root }) do
        local sp = Camera:WorldToViewportPoint(p.Position)
        local d = (Vector2.new(sp.X, sp.Y) - center).Magnitude
        if sp.Z > 0 and d < bestD then
            best, bestD = p, d
        end
    end
    return best
end

local function evaluate(player, center, cfg)
    local char, hum, root = getAlive(player)
    if not char then return nil end
    local worldDist = (Camera.CFrame.Position - root.Position).Magnitude
    if worldDist > cfg.MaxDistance then return nil end

    local part = pickPart(char, root, cfg, center)
    local pos = part.Position
    if cfg.LeadMs > 0 then
        local vel = root.AssemblyLinearVelocity
        if isFiniteVector(vel) then pos = pos + vel * (cfg.LeadMs / 1000) end
    end
    local sp = Camera:WorldToViewportPoint(pos)
    local screen = Vector2.new(sp.X, sp.Y)
    return {
        player = player, char = char, hum = hum, root = root, part = part, pos = pos,
        screen = screen, onScreen = sp.Z > 0, dist = worldDist, centerDist = (screen - center).Magnitude,
    }
end

local function findTarget()
    local cfg = Config.SilentAim
    local vp = Camera.ViewportSize
    local center = Vector2.new(vp.X / 2, vp.Y / 2)

    -- A locked player ignores the FOV ring; if they are dead/invalid the normal selection runs.
    if lockedPlayer then
        if lockedPlayer.Parent ~= Players then
            lockedPlayer = nil
        else
            local t = evaluate(lockedPlayer, center, cfg)
            if t and (not cfg.WallCheck or isVisible(t.pos, t.char)) then return t end
        end
    end

    local best, bestScore = nil, math.huge
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            local t = evaluate(player, center, cfg)
            if t and t.onScreen and t.centerDist <= cfg.FOV then
                local score
                if cfg.Priority == "Distance" then
                    score = t.dist
                elseif cfg.Priority == "Health" then
                    score = t.hum.Health
                else
                    score = t.centerDist
                end
                if score < bestScore and (not cfg.WallCheck or isVisible(t.pos, t.char)) then
                    best, bestScore = t, score
                end
            end
        end
    end
    return best
end

local function lockCurrentTarget()
    local t = currentTarget
    if not t then
        local ok, found = pcall(findTarget)
        t = ok and found or nil
    end
    if not t then
        notify("No target to lock (aim at a player inside the FOV ring)")
        return
    end
    lockedPlayer = t.player
    notify("Locked: " .. t.player.DisplayName)
end

local function clearLock()
    if lockedPlayer then
        notify("Lock cleared")
    end
    lockedPlayer = nil
end

local function cyclePlayer()
    local list = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LocalPlayer then list[#list + 1] = p end
    end
    table.sort(list, function(a, b) return a.Name < b.Name end)
    if #list == 0 then
        notify("No other players")
        return
    end
    local idx = 0
    for i, p in ipairs(list) do
        if p == lockedPlayer then idx = i break end
    end
    lockedPlayer = list[(idx % #list) + 1]
    notify("Locked: " .. lockedPlayer.DisplayName)
end

lockBtn.Activated:Connect(function()
    if lockedPlayer then clearLock() else lockCurrentTarget() end
end)

---------------------------------------------------------------------------
-- Camera aim (no hooks needed)
---------------------------------------------------------------------------
local function stepCameraAim(dt)
    local ca = Config.CameraAim
    if not ca.Enabled or not currentTarget then return end
    if ca.Mode == "Hold button" and not aimHeld then return end
    if ca.RequireTool and not toolEquipped then return end

    local cf = Camera.CFrame
    local toTarget = currentTarget.pos - cf.Position
    if toTarget.Magnitude < 1e-3 then return end
    local goal = CFrame.lookAt(cf.Position, currentTarget.pos)
    -- Frame-rate independent: strength is the fraction closed per 1/60 s.
    local strength = math.clamp(ca.Strength / 100, 0.01, 1)
    local alpha = 1 - (1 - strength) ^ (math.clamp(dt, 0, 0.1) * 60)
    Camera.CFrame = cf:Lerp(goal, alpha)
    stats.camSteps += 1
end

---------------------------------------------------------------------------
-- Silent aim: cast redirection
---------------------------------------------------------------------------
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

    if sa.HitChance < 100 and math.random(1, 100) > sa.HitChance then
        stats.missedRoll += 1
        return nil
    end

    local toTarget = currentTargetPos - origin
    local dist = toTarget.Magnitude
    if dist < 1e-3 then return nil end
    return toTarget.Unit * math.max(mag, dist + 5)
end

-- a1/a2 are the first two cast arguments. Returns didRedirect, newA1, newA2.
local function tryRedirect(method, a1, a2)
    if method == "Raycast" then
        if typeof(a1) == "Vector3" and typeof(a2) == "Vector3" then
            local nd = redirectedDirection(a1, a2)
            if nd then return true, a1, nd end
        end
    elseif typeof(a1) == "Ray" then
        local nd = redirectedDirection(a1.Origin, a1.Direction)
        if nd then return true, Ray.new(a1.Origin, nd), a2 end
    end
    return false
end

local dead = false
local oldNamecall, oldIndex = nil, nil
local namecallInstalled, indexInstalled = false, false
local mouseObj = nil
local castWrappers = {}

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
                    local a1, a2 = ...
                    local did, n1, n2 = tryRedirect(method, a1, a2)
                    if did then
                        stats.redirected[method] = (stats.redirected[method] or 0) + 1
                        if method == "Raycast" then
                            return oldNamecall(self, n1, n2, select(3, ...))
                        end
                        return oldNamecall(self, n1, select(2, ...))
                    end
                end
            end
        end
        return oldNamecall(self, ...)
    end))
    namecallInstalled = true
    return true
end

local function makeCastWrapper(method, orig)
    local key = method .. "/idx"
    return newcclosure(function(s, a1, a2, ...)
        if not dead and s == Workspace and not checkcaller() then
            stats.seen[key] = (stats.seen[key] or 0) + 1
            local sa = Config.SilentAim
            if sa.Enabled and sa.Mode and sa.HookIndexCasts then
                local did, n1, n2 = tryRedirect(method, a1, a2)
                if did then
                    stats.redirected[key] = (stats.redirected[key] or 0) + 1
                    return orig(s, n1, n2, ...)
                end
            end
        end
        return orig(s, a1, a2, ...)
    end)
end

-- __index is hit by every property read in the game: it stays off unless a toggle needs it.
local function ensureIndexHook()
    if indexInstalled then return true end
    if not HAS_HOOKMETA then return false end
    local ok, m = pcall(function() return LocalPlayer:GetMouse() end)
    mouseObj = ok and m or nil
    oldIndex = hookmetamethod(game, "__index", newcclosure(function(self, key)
        if dead then return oldIndex(self, key) end
        local sa = Config.SilentAim
        if sa.HookMouse and (key == "Hit" or key == "Target") and self == mouseObj
            and currentTargetPos and sa.Enabled and not checkcaller() then
            if key == "Hit" then
                stats.mouse += 1
                return CFrame.new(currentTargetPos)
            elseif currentTargetPart then
                stats.mouse += 1
                return currentTargetPart
            end
        elseif sa.HookIndexCasts and sa.Enabled and CAST_METHODS[key] and self == Workspace and not checkcaller() then
            local wrapped = castWrappers[key]
            if not wrapped then
                local orig = oldIndex(self, key)
                if type(orig) == "function" then
                    wrapped = makeCastWrapper(key, orig)
                    castWrappers[key] = wrapped
                end
            end
            if wrapped then return wrapped end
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
            notify("Silent aim needs hookmetamethod/newcclosure/checkcaller. Use Camera aim instead.", 4)
            return
        end
    end
    Config.SilentAim.Enabled = v
end

local function setMouseHook(v)
    if v and not ensureIndexHook() then
        notify("Could not install the Mouse.Hit/Target hook")
        return
    end
    Config.SilentAim.HookMouse = v
end

local function setIndexCasts(v)
    if v and not ensureIndexHook() then
        notify("Could not install the deep cast hook")
        return
    end
    Config.SilentAim.HookIndexCasts = v
end

local function setLogCalls(v)
    if v then
        if not ensureNamecallHook() then
            notify("Logging needs hookmetamethod/newcclosure/checkcaller")
            return
        end
        logSeen, logBudget = {}, 80
        print("[Crim][log] logging on: fire a gun now. Each distinct cast method / remote prints once (max 80).")
    end
    Debug.LogCalls = v
end

local function printAimStatus()
    local sa, ca = Config.SilentAim, Config.CameraAim
    print(string.format("[Crim][aim] hooks=%s silent=%s mode=%s target=%s locked=%s mouseSpoof=%s deepCast=%s",
        tostring(HAS_HOOKMETA), tostring(sa.Enabled), tostring(sa.Mode),
        currentTarget and currentTarget.player.Name or "none",
        lockedPlayer and lockedPlayer.Name or "none", tostring(sa.HookMouse), tostring(sa.HookIndexCasts)))
    for key, n in pairs(stats.seen) do
        print(string.format("[Crim][aim] %s: seen=%d redirected=%d", key, n, stats.redirected[key] or 0))
    end
    print(string.format("[Crim][aim] rejected by caller filter=%d, skipped by hit chance=%d, Mouse.Hit/Target spoofed=%d",
        stats.rejected, stats.missedRoll, stats.mouse))
    print(string.format("[Crim][cam] enabled=%s mode=%s held=%s steps=%d",
        tostring(ca.Enabled), ca.Mode, tostring(aimHeld), stats.camSteps))
    notify("Aim status printed to console")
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
-- Camera FOV changer
---------------------------------------------------------------------------
local origFov = nil
local function updateFov()
    if not Camera then return end
    local m = Config.Misc
    if m.CustomFov then
        if not origFov then origFov = Camera.FieldOfView end
        if Camera.FieldOfView ~= m.FovValue then Camera.FieldOfView = m.FovValue end
    elseif origFov then
        Camera.FieldOfView = origFov
        origFov = nil
    end
end

---------------------------------------------------------------------------
-- Aim visuals update
---------------------------------------------------------------------------
local function updateAimVisuals()
    local sa, ca = Config.SilentAim, Config.CameraAim
    local active = sa.Enabled or ca.Enabled
    local t = currentTarget
    local vp = Camera.ViewportSize
    local center = Vector2.new(vp.X / 2, vp.Y / 2)

    lockBtn.Visible = active and sa.ShowLockButton
    if lockBtn.Visible then
        lockBtn.Text = lockedPlayer and "UNLOCK" or "LOCK"
        lockStroke.Color = lockedPlayer and LOCK_COLOR or ACCENT
    end

    aimBtn.Visible = ca.Enabled and ca.ShowButton and ca.Mode == "Hold button"
    if aimBtn.Visible then
        aimBtn.BackgroundColor3 = aimHeld and Color3.fromRGB(110, 90, 240) or Color3.fromRGB(30, 30, 40)
        aimStroke.Color = (aimHeld and t) and TARGET_COLOR or ACCENT
    end

    fovRing.Visible = active and sa.ShowFOV
    if fovRing.Visible then
        fovRing.Size = UDim2.fromOffset(sa.FOV * 2, sa.FOV * 2)
        ringStroke.Color = t and TARGET_COLOR or Color3.new(1, 1, 1)
        ringStroke.Transparency = t and 0.1 or 0.35
    end

    if active and sa.ShowTracer and t and t.onScreen then
        setLine(aimLine, center, t.screen, 1.5)
    else
        aimLine.Visible = false
    end

    hud.Visible = active and sa.ShowTargetHud and t ~= nil
    if hud.Visible then
        local locked = lockedPlayer == t.player
        local frac = t.hum.MaxHealth > 0 and math.clamp(t.hum.Health / t.hum.MaxHealth, 0, 1) or 0
        hudName.Text = (locked and "[LOCK] " or "") .. t.player.DisplayName
        hudSub.Text = string.format("%dm  |  %s  |  %d HP", math.floor(t.dist), t.part.Name, math.floor(t.hum.Health + 0.5))
        hudBarFill.Size = UDim2.fromScale(frac, 1)
        hudBarFill.BackgroundColor3 = lerpColor(RED, GREEN, frac)
        hudStroke.Color = locked and LOCK_COLOR or TARGET_COLOR
    end
end

---------------------------------------------------------------------------
-- Main step: one render step right after the default camera script
---------------------------------------------------------------------------
local connections = {}
local STEP_NAME = "CrimStep_" .. HttpService:GenerateGUID(false)
local stepBound = false

local function computeTarget()
    local sa, ca = Config.SilentAim, Config.CameraAim
    if (sa.Enabled and sa.Mode) or ca.Enabled then
        local char = LocalPlayer.Character
        toolEquipped = char ~= nil and char:FindFirstChildOfClass("Tool") ~= nil
        currentTarget = findTarget()
    else
        currentTarget = nil
    end
    currentTargetPos = currentTarget and currentTarget.pos or nil
    currentTargetPart = currentTarget and currentTarget.part or nil
end

local function onStep(dt)
    Camera = Workspace.CurrentCamera or Camera
    safe("target", computeTarget)
    safe("camera aim", stepCameraAim, dt)
    safe("crosshair", updateCrosshair, dt)
    safe("esp", updateEspAll, dt)
    safe("aim visuals", updateAimVisuals)
    safe("rainbow", updateRainbow)
    safe("fov", updateFov)
end

RunService:BindToRenderStep(STEP_NAME, Enum.RenderPriority.Camera.Value + 1, onStep)
stepBound = true

connections[#connections + 1] = UserInputService.InputEnded:Connect(function(input)
    if aimInput and input == aimInput then
        aimHeld = false
        aimInput = nil
    end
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
    Config.CameraAim.Enabled = false
    Config.Misc.RainbowGun = false
    Config.Misc.CustomFov = false
    Debug.LogCalls = false
    lockedPlayer, currentTarget, currentTargetPos, currentTargetPart = nil, nil, nil, nil
    aimHeld, aimInput = false, nil
    if stepBound then
        pcall(function() RunService:UnbindFromRenderStep(STEP_NAME) end)
        stepBound = false
    end
    pcall(updateFov)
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
local function choice(tab, title, values, get, set)
    return { tab = tab, title = title, values = values, get = get, set = set }
end

local TabOrder = { "ESP", "Crosshair", "Silent Aim", "Misc" }
local TabLabels = { ["ESP"] = "ESP", ["Crosshair"] = "Cross", ["Silent Aim"] = "Aim", ["Misc"] = "Misc" }

local Toggles = {
    toggle("ESP", "Enable ESP", function() return Config.Esp.Enabled end, function(v) Config.Esp.Enabled = v end),
    toggle("ESP", "Box", function() return Config.Esp.Box end, function(v) Config.Esp.Box = v end),
    toggle("ESP", "Health bar", function() return Config.Esp.Health end, function(v) Config.Esp.Health = v end),
    toggle("ESP", "Health number", function() return Config.Esp.HealthText end, function(v) Config.Esp.HealthText = v end),
    toggle("ESP", "Name", function() return Config.Esp.Name end, function(v) Config.Esp.Name = v end),
    toggle("ESP", "Distance", function() return Config.Esp.Distance end, function(v) Config.Esp.Distance = v end),
    toggle("ESP", "Weapon (held Tool)", function() return Config.Esp.Weapon end, function(v) Config.Esp.Weapon = v end),
    toggle("ESP", "Tracers", function() return Config.Esp.Tracers end, function(v) Config.Esp.Tracers = v end),
    toggle("ESP", "Bounty", function() return Config.Esp.Bounty end, function(v) Config.Esp.Bounty = v end),
    toggle("Crosshair", "Crosshair", function() return Config.Crosshair.Enabled end, function(v) Config.Crosshair.Enabled = v end),
    toggle("Crosshair", "Spin", function() return Config.Crosshair.Spin end, function(v) Config.Crosshair.Spin = v end),
    toggle("Crosshair", "Arms", function() return Config.Crosshair.Arms end, function(v) Config.Crosshair.Arms = v layoutCrosshair() end),
    toggle("Crosshair", "Center dot", function() return Config.Crosshair.Dot end, function(v) Config.Crosshair.Dot = v layoutCrosshair() end),
    toggle("Silent Aim", "CAMERA AIM", function() return Config.CameraAim.Enabled end, function(v) Config.CameraAim.Enabled = v end),
    toggle("Silent Aim", "AIM button on screen", function() return Config.CameraAim.ShowButton end, function(v) Config.CameraAim.ShowButton = v end),
    toggle("Silent Aim", "Camera aim: Tool equipped only", function() return Config.CameraAim.RequireTool end, function(v) Config.CameraAim.RequireTool = v end),
    toggle("Silent Aim", "SILENT AIM", function() return Config.SilentAim.Enabled end, setSilentAim),
    toggle("Silent Aim", "Wall check (visible only)", function() return Config.SilentAim.WallCheck end, function(v) Config.SilentAim.WallCheck = v end),
    toggle("Silent Aim", "Show FOV ring", function() return Config.SilentAim.ShowFOV end, function(v) Config.SilentAim.ShowFOV = v end),
    toggle("Silent Aim", "Target card", function() return Config.SilentAim.ShowTargetHud end, function(v) Config.SilentAim.ShowTargetHud = v end),
    toggle("Silent Aim", "Line to target", function() return Config.SilentAim.ShowTracer end, function(v) Config.SilentAim.ShowTracer = v end),
    toggle("Silent Aim", "LOCK button", function() return Config.SilentAim.ShowLockButton end, function(v) Config.SilentAim.ShowLockButton = v end),
    toggle("Silent Aim", "Silent: Tool equipped only", function() return Config.SilentAim.RequireTool end, function(v) Config.SilentAim.RequireTool = v end),
    toggle("Silent Aim", "Deep cast hook (slower)", function() return Config.SilentAim.HookIndexCasts end, setIndexCasts),
    toggle("Silent Aim", "Mouse.Hit spoof (fallback)", function() return Config.SilentAim.HookMouse end, setMouseHook),
    toggle("Misc", "Rainbow gun", function() return Config.Misc.RainbowGun end, function(v) Config.Misc.RainbowGun = v end),
    toggle("Misc", "Rainbow: viewmodel too", function() return Config.Misc.RainbowViewmodel end, function(v) Config.Misc.RainbowViewmodel = v end),
    toggle("Misc", "Rainbow: neon material", function() return Config.Misc.RainbowNeon end, function(v) Config.Misc.RainbowNeon = v end),
    toggle("Misc", "Custom FOV", function() return Config.Misc.CustomFov end, function(v) Config.Misc.CustomFov = v end),
    toggle("Misc", "Log gun calls (diagnostic)", function() return Debug.LogCalls end, setLogCalls),
}

local Choices = {
    choice("Silent Aim", "Camera aim mode", CAMMODE_VALUES,
        function() return Config.CameraAim.Mode end,
        function(v) if oneOf(CAMMODE_VALUES, v) then Config.CameraAim.Mode = v end end),
    choice("Silent Aim", "Target part", PART_VALUES,
        function() return Config.SilentAim.TargetPart end,
        function(v) if oneOf(PART_VALUES, v) then Config.SilentAim.TargetPart = v end end),
    choice("Silent Aim", "Priority", PRIORITY_VALUES,
        function() return Config.SilentAim.Priority end,
        function(v) if oneOf(PRIORITY_VALUES, v) then Config.SilentAim.Priority = v end end),
}

local Sliders = {
    slider("ESP", "Max distance", 100, 2000, 50, function() return Config.Esp.MaxDistance end, function(v) Config.Esp.MaxDistance = v end),
    slider("ESP", "Update rate (Hz)", 10, 60, 5, function() return Config.Esp.UpdateHz end, function(v) Config.Esp.UpdateHz = v end),
    slider("Crosshair", "Spin speed", 30, 720, 30, function() return Config.Crosshair.SpinSpeed end, function(v) Config.Crosshair.SpinSpeed = v end),
    slider("Crosshair", "Size", 4, 40, 2, function() return Config.Crosshair.Size end, function(v) Config.Crosshair.Size = v layoutCrosshair() end),
    slider("Crosshair", "Gap", 0, 20, 1, function() return Config.Crosshair.Gap end, function(v) Config.Crosshair.Gap = v layoutCrosshair() end),
    slider("Crosshair", "Thickness", 1, 5, 1, function() return Config.Crosshair.Thickness end, function(v) Config.Crosshair.Thickness = v layoutCrosshair() end),
    slider("Crosshair", "Dot size", 1, 10, 1, function() return Config.Crosshair.DotSize end, function(v) Config.Crosshair.DotSize = v layoutCrosshair() end),
    slider("Silent Aim", "Camera strength (%)", 5, 100, 5, function() return Config.CameraAim.Strength end, function(v) Config.CameraAim.Strength = v end),
    slider("Silent Aim", "FOV (px)", 30, 500, 10, function() return Config.SilentAim.FOV end, function(v) Config.SilentAim.FOV = v end),
    slider("Silent Aim", "Max target distance", 50, 1500, 50, function() return Config.SilentAim.MaxDistance end, function(v) Config.SilentAim.MaxDistance = v end),
    slider("Silent Aim", "Hit chance (%)", 5, 100, 5, function() return Config.SilentAim.HitChance end, function(v) Config.SilentAim.HitChance = v end),
    slider("Silent Aim", "Lead (ms)", 0, 300, 10, function() return Config.SilentAim.LeadMs end, function(v) Config.SilentAim.LeadMs = v end),
    slider("Silent Aim", "Caller max angle (deg)", 5, 90, 5, function() return Config.SilentAim.MaxAngleDeg end, function(v) Config.SilentAim.MaxAngleDeg = v end),
    slider("Silent Aim", "Caller max origin dist", 10, 100, 5, function() return Config.SilentAim.MaxOriginDistance end, function(v) Config.SilentAim.MaxOriginDistance = v end),
    slider("Misc", "Rainbow speed", 1, 20, 1, function() return Config.Misc.RainbowSpeed end, function(v) Config.Misc.RainbowSpeed = v end),
    slider("Misc", "FOV value", 40, 120, 5, function() return Config.Misc.FovValue end, function(v) Config.Misc.FovValue = v end),
}

local Buttons = {
    { tab = "Silent Aim", title = "Lock current target", run = lockCurrentTarget },
    { tab = "Silent Aim", title = "Cycle locked player", run = cyclePlayer },
    { tab = "Silent Aim", title = "Clear lock", run = clearLock },
    { tab = "Silent Aim", title = "Aim status (print)", run = printAimStatus },
    { tab = "Misc", title = "Scan for bounty", run = scanBounty },
    { tab = "Misc", title = "Unload", run = unload },
}

local function cycleChoice(c)
    local values, cur, idx = c.values, c.get(), 0
    for i, v in ipairs(values) do
        if v == cur then idx = i break end
    end
    local nextValue = values[(idx % #values) + 1]
    c.set(nextValue)
    notify(c.title .. ": " .. tostring(c.get()))
end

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
    for _, c in ipairs(Choices) do
        local ok = pcall(function()
            tabs[c.tab]:Dropdown({
                Title = c.title, Values = c.values, Value = c.get(),
                Callback = function(v)
                    if type(v) == "table" then v = v[1] end
                    c.set(v)
                end,
            })
        end)
        if not ok then
            tabs[c.tab]:Button({ Title = c.title .. " (tap to cycle)", Callback = function() cycleChoice(c) end })
        end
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
-- Fallback touch menu (plain Roblox GUI with tabs, works without WindUI)
---------------------------------------------------------------------------
local function buildFallbackMenu()
    -- Placed below the Roblox top-left icons so it does not cover them.
    local openBtn = make("TextButton", {
        Text = "Crim", Size = UDim2.fromOffset(64, 38), Position = UDim2.fromOffset(8, 70),
        BackgroundColor3 = Color3.fromRGB(35, 35, 45), TextColor3 = Color3.new(1, 1, 1),
        Font = Enum.Font.GothamBold, TextSize = 15, BorderSizePixel = 0,
    }, Gui)
    make("UICorner", { CornerRadius = UDim.new(0, 8) }, openBtn)

    local panel = make("Frame", {
        Size = UDim2.fromOffset(300, 360), Position = UDim2.fromOffset(8, 114),
        BackgroundColor3 = Color3.fromRGB(22, 22, 28), BorderSizePixel = 0, Visible = true,
    }, Gui)
    make("UICorner", { CornerRadius = UDim.new(0, 10) }, panel)
    openBtn.Activated:Connect(function() panel.Visible = not panel.Visible end)

    local tabBar = make("Frame", { Size = UDim2.new(1, -8, 0, 36), Position = UDim2.fromOffset(4, 4), BackgroundTransparency = 1 }, panel)
    local pages, tabButtons = {}, {}
    local function showTab(name)
        for n, page in pairs(pages) do page.Visible = (n == name) end
        for n, b in pairs(tabButtons) do
            b.BackgroundColor3 = (n == name) and Color3.fromRGB(85, 72, 170) or Color3.fromRGB(45, 45, 58)
        end
    end

    for i, name in ipairs(TabOrder) do
        local count = #TabOrder
        local tb = make("TextButton", {
            Text = TabLabels[name] or name, Size = UDim2.new(1 / count, -3, 1, 0),
            Position = UDim2.new((i - 1) / count, 0, 0, 0), BackgroundColor3 = Color3.fromRGB(45, 45, 58),
            TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold, TextSize = 14, BorderSizePixel = 0,
        }, tabBar)
        make("UICorner", { CornerRadius = UDim.new(0, 6) }, tb)
        tabButtons[name] = tb

        local page = make("ScrollingFrame", {
            Size = UDim2.new(1, -8, 1, -48), Position = UDim2.fromOffset(4, 44),
            BackgroundTransparency = 1, BorderSizePixel = 0, CanvasSize = UDim2.new(),
            AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollBarThickness = 5, Visible = false,
        }, panel)
        make("UIListLayout", { Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder }, page)
        pages[name] = page
        tb.Activated:Connect(function() showTab(name) end)

        local order = 0
        local function nextOrder() order += 1 return order end
        local function button(text)
            local b = make("TextButton", {
                Text = text, Size = UDim2.new(1, -10, 0, 38), BackgroundColor3 = Color3.fromRGB(45, 45, 58),
                TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.Gotham, TextSize = 14,
                BorderSizePixel = 0, LayoutOrder = nextOrder(),
            }, page)
            make("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
            return b
        end

        for _, t in ipairs(Toggles) do
            if t.tab == name then
                local b = button("")
                local function refresh() b.Text = t.title .. ": " .. (t.get() and "ON" or "OFF") end
                refresh()
                b.Activated:Connect(function()
                    t.set(not t.get())
                    refresh()
                end)
            end
        end
        for _, c in ipairs(Choices) do
            if c.tab == name then
                local b = button("")
                local function refresh() b.Text = c.title .. ": " .. tostring(c.get()) .. "  (tap)" end
                refresh()
                b.Activated:Connect(function()
                    cycleChoice(c)
                    refresh()
                end)
            end
        end
        for _, s in ipairs(Sliders) do
            if s.tab == name then
                local row = make("Frame", { Size = UDim2.new(1, -10, 0, 38), BackgroundTransparency = 1, LayoutOrder = nextOrder() }, page)
                local label = make("TextLabel", {
                    Size = UDim2.new(1, -84, 1, 0), BackgroundTransparency = 1, TextColor3 = Color3.new(1, 1, 1),
                    Font = Enum.Font.Gotham, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left, TextWrapped = true,
                }, row)
                local function refresh() label.Text = s.title .. ": " .. tostring(s.get()) end
                local function step(dir)
                    s.set(math.clamp(s.get() + dir * s.step, s.min, s.max))
                    refresh()
                end
                local minus = make("TextButton", { Text = "-", Size = UDim2.fromOffset(38, 36), Position = UDim2.new(1, -80, 0, 1),
                    BackgroundColor3 = Color3.fromRGB(45, 45, 58), TextColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0,
                    Font = Enum.Font.GothamBold, TextSize = 18 }, row)
                local plus = make("TextButton", { Text = "+", Size = UDim2.fromOffset(38, 36), Position = UDim2.new(1, -40, 0, 1),
                    BackgroundColor3 = Color3.fromRGB(45, 45, 58), TextColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0,
                    Font = Enum.Font.GothamBold, TextSize = 18 }, row)
                make("UICorner", { CornerRadius = UDim.new(0, 6) }, minus)
                make("UICorner", { CornerRadius = UDim.new(0, 6) }, plus)
                minus.Activated:Connect(function() step(-1) end)
                plus.Activated:Connect(function() step(1) end)
                refresh()
            end
        end
        for _, bt in ipairs(Buttons) do
            if bt.tab == name then
                local b = button(bt.title)
                b.Activated:Connect(bt.run)
            end
        end
    end
    showTab(TabOrder[1])
end

local okWind, errWind = pcall(buildWindUI)
if not okWind then
    warn("[Crim] WindUI unavailable (" .. tostring(errWind) .. "). Using the built-in touch menu.")
    if Window and Window.Destroy then pcall(function() Window:Destroy() end) end
    Window = nil
    buildFallbackMenu()
end

--[[
  CAMERA AIM (works without hooks)
  - Aim tab -> CAMERA AIM on. Default mode is "Hold button": hold the round AIM button (right side)
    with one finger and the camera turns toward the selected target. "Always" pulls without a button.
  - Camera strength is the percent of the turn closed every 1/60 s. 100 snaps instantly. Lower is
    smoother and less obvious. UNCALIBRATED: tune in game.
  - Target part / Priority / FOV ring / LOCK all apply to camera aim as well.
  - If the camera does not move: Criminality may use its own camera script that overwrites the camera
    after this one. Tap "Aim status (print)": steps > 0 means the aim ran but something overwrote it.

  RECIPE: confirming / fixing the silent aim hit path in Criminality
  1. Enable "SILENT AIM", fire at a player inside the FOV ring, then tap "Aim status (print)".
       - redirected > 0 for some method  -> the hook is catching the gun's cast. Check in game that
         shots now land on the target; if the server still ignores them, the hit result is
         validated server side and needs a remote-based mode (step 3).
       - seen > 0 but redirected = 0 and "rejected" grows -> the caller filter blocks the gun's cast.
         Raise "Caller max angle" / "Caller max origin dist" in steps.
       - seen = 0 for every method -> turn on "Deep cast hook (slower)" and try again. If it is still 0,
         the gun does not cast through these APIs.
  2. Turn on "Log gun calls (diagnostic)" and fire once. Each distinct cast method and each distinct
     RemoteEvent/RemoteFunction prints once with argument types.
  3. Send me the log lines containing the weapon remote (path + argument types, and for the hit
     argument whether it is an Instance or a Vector3). I will add a "Remote" mode for exactly that
     remote. I will not guess names or argument order.
  4. If shots follow the touch point rather than the screen center, target selection must use that
     point instead of the viewport center.
  5. "Mouse.Hit spoof" is a fallback for games that read Mouse.Hit/Target. It also affects any game
     script that reads them while a target is locked, so keep it off unless needed.

  BOUNTY: if no "Bounty:" label shows, tap "Scan for bounty" in Misc. If it prints a path, set
  Config.Esp.BountySource (kind/name) to that value.
]]
