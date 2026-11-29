--[[
    Angelhub - Emergency Hamburg (Roblox) - PC + Mobile (Delta / Arceus X Neo style executors)
    UI library: WindUI (Footagesus)
    Tabs: Aimbot (+ Silent Aim), Gun (mods + hit sounds), Visual, Misc, Settings

    STATUS: written without access to the game or an executor. Untested.

    Aim modes (no on-screen button): Auto / While Touching / Key (PC).
    Gun mods are HEURISTIC: they scan the equipped tool (attributes, Value objects, ModuleScript tables)
    for field names such as recoil/spread/ammo, report what they found, and restore on unequip/unload.
    Client-side only: a server-authoritative game will ignore changes the server does not read from the client.
    Hit sounds are HEURISTIC: played when another player's health drops while you are shooting.
    Safe Mode (default ON) caps aggressive values and blocks the riskiest features. It reduces obvious
    signals; it is NOT a guarantee against bans.
]]

local env = (getgenv and getgenv()) or _G
if env.Angelhub then
    warn("[Angelhub] Already loaded. Use Settings > Unload, then execute again.")
    return
end

--------------------------------------------------------------------------------
-- Services
--------------------------------------------------------------------------------
local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")
local UserInputService  = game:GetService("UserInputService")
local Workspace         = game:GetService("Workspace")
local CoreGui           = game:GetService("CoreGui")
local VirtualUser       = game:GetService("VirtualUser")
local SoundService      = game:GetService("SoundService")
local Debris            = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer
local Mouse       = LocalPlayer:GetMouse()
local Camera      = Workspace.CurrentCamera

local IS_MOBILE = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

--------------------------------------------------------------------------------
-- Executor capability checks
--------------------------------------------------------------------------------
local HAS_DRAWING = false
if type(Drawing) == "table" and type(Drawing.new) == "function" then
    HAS_DRAWING = pcall(function() Drawing.new("Line"):Remove() end)
end

local HAS_CHECKCALLER = type(checkcaller) == "function"
local HAS_HOOK = type(hookmetamethod) == "function" and type(getnamecallmethod) == "function"

local function randName()
    local t = {}
    for i = 1, math.random(8, 14) do
        t[i] = string.char(math.random(0, 1) == 0 and math.random(97, 122) or math.random(65, 90))
    end
    return table.concat(t)
end

local function resolveGuiParent()
    if type(gethui) == "function" then
        local ok, ui = pcall(gethui)
        if ok and typeof(ui) == "Instance" then return ui end
    end
    local okCore = pcall(function()
        local f = Instance.new("Folder")
        f.Parent = CoreGui
        f:Destroy()
    end)
    if okCore then return CoreGui end
    return LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui", 10)
end
local GuiParent = resolveGuiParent()

--------------------------------------------------------------------------------
-- Settings (single source of truth for every feature)
--------------------------------------------------------------------------------
local S = {
    Safe = { Enabled = true },
    Aimbot = {
        Enabled = false,
        Mode = IS_MOBILE and "Auto" or "Key (PC)",
        Key = "Right Mouse",
        Part = "Head",
        Strength = 30,       -- 1..100, share of the remaining angle closed per 1/60 s
        Prediction = 0,      -- milliseconds of target velocity added to the aim point
        Humanize = 25,       -- 0..100: reaction delay + aim wobble
        Sticky = true,
        FOV = 120, ShowFOV = true, FOVColor = Color3.fromRGB(255, 255, 255),
        TeamCheck = false, WallCheck = true, MaxDistance = 500,
    },
    Silent = {
        Enabled = false, Part = "Head", HitChance = 80, Prediction = 0,
        FOV = 120, ShowFOV = false, FOVColor = Color3.fromRGB(255, 80, 80),
        TeamCheck = false, WallCheck = true, MaxDistance = 500,
        MinRayLength = 20,
        LogRemotes = false,
        RemoteRedirect = false,
        RemoteArgIndex = 0,
    },
    Gun = {
        NoRecoil = false, NoSpread = false, FastReload = false, FullAuto = false,
        RapidFire = false, RapidMult = 2, InfAmmo = false,
    },
    Hit = {
        Enabled = false, Preset = "Ping (built-in)", CustomId = "",
        Volume = 3, Pitch = 100, KillPitch = 140,
        OnlyWhenShooting = true, MaxDistance = 500, MinDamage = 1,
        -- headshot sound (CS2 style): plays instead of the normal hit sound on a detected headshot
        HeadshotPreset = "Ping (built-in)", HeadshotCustom = "",
        HeadshotVolume = 5, HeadshotPitch = 170,
        CrosshairHead = true,   -- headshot if the victim's head is the body part nearest the crosshair
        HeadRadius = 40,        -- pixels around the crosshair/cursor that count as "on the head"
        HeadshotDamagePct = 0,  -- also headshot if one hit removes >= this % of max health (0 = off)
    },
    Visual = {
        Enabled = false, Boxes = true, Names = true, Health = true, Distance = true,
        Tracers = false, Chams = false, TeamCheck = false, UseTeamColor = false,
        MaxDistance = 1500, Color = Color3.fromRGB(255, 60, 60),
        ForceGui = false, YOffset = 0,
        BoxStyle = "Corner",     -- "Full" or "Corner" (Drawing mode)
        BoxFill = false, Skeleton = false, HeadDot = false, HeldItem = true,
        TracerOrigin = "Bottom", -- "Bottom", "Center" or "Top"
    },
    Misc = {
        WalkSpeed = false, WalkSpeedValue = 22,
        JumpPower = false, JumpPowerValue = 55,
        InfiniteJump = false, Noclip = false,
        FOV = false, FOVValue = 90,
        AntiAFK = true,
        SpeedMethod = "WalkSpeed", -- "WalkSpeed" or "CFrame"
        RainbowCar = false, RainbowSpeed = 15, RainbowAll = false,
    },
}

-- Caps applied only while Safe Mode is on.
local SAFE = { AimFOV = 160, SilentFOV = 150, Strength = 35, HitChance = 85, WalkSpeed = 24, JumpPower = 60 }

local function eff(v, cap)
    if S.Safe.Enabled then return math.min(v, cap) end
    return v
end

local AimKeys = {
    ["Right Mouse"] = Enum.UserInputType.MouseButton2,
    ["Left Mouse"]  = Enum.UserInputType.MouseButton1,
    ["Q"]           = Enum.KeyCode.Q,
    ["E"]           = Enum.KeyCode.E,
    ["Left Shift"]  = Enum.KeyCode.LeftShift,
    ["Left Alt"]    = Enum.KeyCode.LeftAlt,
}

--------------------------------------------------------------------------------
-- Lifetime bookkeeping + error isolation
--------------------------------------------------------------------------------
local Connections = {}
local Unloaded = false
local Window -- WindUI window, assigned below
local notify = nil -- assigned after WindUI loads

local function track(conn)
    table.insert(Connections, conn)
    return conn
end

-- Runs one feature step; a failure disables nothing else and is reported once.
local warned = {}
local function safe(name, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok and not warned[name] then
        warned[name] = true
        warn("[Angelhub] " .. name .. " error: " .. tostring(err))
        if notify then notify(name .. " error: " .. tostring(err), 8) end
    end
end

--------------------------------------------------------------------------------
-- Targeting helpers
--------------------------------------------------------------------------------
local function isAlive(char)
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    return (hum ~= nil and hum.Health > 0), hum
end

local function isEnemy(plr, teamCheck)
    if plr == LocalPlayer then return false end
    if teamCheck and LocalPlayer.Team ~= nil and plr.Team ~= nil and LocalPlayer.Team == plr.Team then
        return false
    end
    return true
end

local function getPart(char, name)
    if name == "Torso" then
        return char:FindFirstChild("UpperTorso") or char:FindFirstChild("Torso")
    end
    return char:FindFirstChild(name)
end

-- Reference point for "closest to crosshair": cursor on PC, screen center on mobile.
local function getAimPoint()
    if IS_MOBILE then
        local vs = Camera.ViewportSize
        return Vector2.new(vs.X / 2, vs.Y / 2)
    end
    return UserInputService:GetMouseLocation()
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude

local inInternal = false -- true while OUR code raycasts, so the silent-aim hooks never touch it

local function isVisible(part)
    local origin = Camera.CFrame.Position
    local ignore = { Camera }
    if LocalPlayer.Character then table.insert(ignore, LocalPlayer.Character) end
    rayParams.FilterDescendantsInstances = ignore
    inInternal = true
    -- plain call (not ':'), so the __namecall hook is not even involved
    local ok, result = pcall(Workspace.Raycast, Workspace, origin, part.Position - origin, rayParams)
    inInternal = false
    if not ok then return true end
    return result == nil or result.Instance:IsDescendantOf(part.Parent)
end

local function partOf(plr, partName, teamCheck)
    if not isEnemy(plr, teamCheck) then return nil end
    local char = plr.Character
    if not char then return nil end
    if not (isAlive(char)) then return nil end
    local part = getPart(char, partName)
    if part and part:IsA("BasePart") then return part end
    return nil
end

-- Returns pixel distance to `point` when the part is a valid target, else nil.
local function checkPart(part, point, fov, wallCheck, maxDistance)
    local sp, onScreen = Camera:WorldToViewportPoint(part.Position)
    if not onScreen then return nil end
    local d = (Vector2.new(sp.X, sp.Y) - point).Magnitude
    if d > fov then return nil end
    if (part.Position - Camera.CFrame.Position).Magnitude > maxDistance then return nil end
    if wallCheck and not isVisible(part) then return nil end
    return d
end

local function getClosestTarget(point, cfg, fov)
    local best, bestPlr, bestDist = nil, nil, fov
    for _, plr in ipairs(Players:GetPlayers()) do
        local part = partOf(plr, cfg.Part, cfg.TeamCheck)
        if part then
            local d = checkPart(part, point, bestDist, cfg.WallCheck, cfg.MaxDistance)
            if d then best, bestPlr, bestDist = part, plr, d end
        end
    end
    return best, bestPlr
end

-- state = { Player = <locked player or nil> }
local function acquire(state, point, cfg, sticky, fov)
    if sticky and state.Player then
        local part = partOf(state.Player, cfg.Part, cfg.TeamCheck)
        if part and checkPart(part, point, fov * 1.4, cfg.WallCheck, cfg.MaxDistance) then
            return part
        end
        state.Player = nil
    end
    local part, plr = getClosestTarget(point, cfg, fov)
    state.Player = plr
    return part
end

local function predicted(part, ms)
    if ms <= 0 then return part.Position end
    return part.Position + part.AssemblyLinearVelocity * (ms / 1000)
end

--------------------------------------------------------------------------------
-- Overlay ScreenGui (FOV circle fallback)
--------------------------------------------------------------------------------
local Overlay = Instance.new("ScreenGui")
Overlay.Name = randName()
Overlay.ResetOnSpawn = false
Overlay.IgnoreGuiInset = true -- so offsets match viewport coordinates
Overlay.DisplayOrder = 100
Overlay.Parent = GuiParent

local function newFOVCircle()
    -- GUI circle on every executor (Drawing circles were unreliable on mobile)
    local f = Instance.new("Frame")
    f.Name = randName()
    f.AnchorPoint = Vector2.new(0.5, 0.5)
    f.BackgroundTransparency = 1
    f.BorderSizePixel = 0
    f.Visible = false
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = f
    local stroke = Instance.new("UIStroke")
    stroke.Thickness = 2
    stroke.Parent = f
    f.Parent = Overlay
    return {
        Update = function(visible, pos, radius, color)
            f.Visible = visible
            f.Position = UDim2.fromOffset(pos.X, pos.Y)
            f.Size = UDim2.fromOffset(radius * 2, radius * 2)
            stroke.Color = color
        end,
        Remove = function() pcall(function() f:Destroy() end) end,
    }
end

local AimCircle = newFOVCircle()
local SilentCircle = newFOVCircle()

--------------------------------------------------------------------------------
-- Aim activation: Auto / While Touching / Key (PC)   (no on-screen button)
--------------------------------------------------------------------------------
local aimHeld = false
local activeTouches = {} -- [InputObject] = true, only touches the GUI did not consume
local touchCount = 0
local lastFire = 0       -- os.clock() of the last click/tap anywhere (used by hit sounds)

local function matchesAimKey(input)
    local key = AimKeys[S.Aimbot.Key]
    return key ~= nil and (input.UserInputType == key or input.KeyCode == key)
end

local function isAiming()
    local mode = S.Aimbot.Mode
    if mode == "Auto" then return true end
    if mode == "While Touching" then return touchCount > 0 end
    return aimHeld
end

local function releaseAim()
    aimHeld = false
    activeTouches = {}
    touchCount = 0
end

track(UserInputService.InputBegan:Connect(function(input, processed)
    local t = input.UserInputType
    if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
        lastFire = os.clock()
    end
    if processed then return end
    if t == Enum.UserInputType.Touch and not activeTouches[input] then
        activeTouches[input] = true
        touchCount = touchCount + 1
    end
    if matchesAimKey(input) then aimHeld = true end
end))
track(UserInputService.InputEnded:Connect(function(input)
    if activeTouches[input] then
        activeTouches[input] = nil
        touchCount = math.max(touchCount - 1, 0)
    end
    if matchesAimKey(input) then aimHeld = false end
end))
track(UserInputService.WindowFocusReleased:Connect(releaseAim))

--------------------------------------------------------------------------------
-- Silent aim: hooks (installed lazily), remote logger, remote redirect
--------------------------------------------------------------------------------
local SilentTarget = nil  -- BasePart
local SilentPos = nil     -- Vector3 (with prediction applied)
local HOOKS_OK = false
local hooksTried = false
local oldIndex, oldNamecall

local RedirectRemote = nil
local RemoteLog = {}   -- [remote] = { [signature] = entry }
local RemoteList = {}  -- array of entries { Remote, Sig, Count }

local RayMethods = {
    Raycast = true,
    FindPartOnRay = true,
    FindPartOnRayWithIgnoreList = true,
    FindPartOnRayWithWhitelist = true,
}

local function silentRoll()
    local chance = eff(S.Silent.HitChance, SAFE.HitChance)
    return chance >= 100 or math.random(1, 100) <= chance
end

local function isOurCall()
    if inInternal then return true end
    return HAS_CHECKCALLER and checkcaller() or false
end

local function logRemote(remote, args)
    local types = {}
    for i = 1, args.n do types[i] = typeof(args[i]) end
    local sig = table.concat(types, ",")
    local byRemote = RemoteLog[remote]
    if not byRemote then
        byRemote = {}
        RemoteLog[remote] = byRemote
    end
    local e = byRemote[sig]
    if not e then
        if #RemoteList >= 80 then return end
        e = { Remote = remote, Sig = sig, Count = 0 }
        byRemote[sig] = e
        table.insert(RemoteList, e)
    end
    e.Count = e.Count + 1
end

-- Rewrites aim-related arguments in place. Returns true when something changed.
local function redirectArgs(args)
    local idx = S.Silent.RemoteArgIndex
    local first, last = 1, args.n
    if idx > 0 then first, last = idx, math.min(idx, args.n) end
    local changed = false
    for i = first, last do
        local v = args[i]
        local t = typeof(v)
        if t == "Vector3" then
            if v.Magnitude > 1.5 then
                args[i] = SilentPos                       -- looks like a position
                changed = true
            else
                local delta = SilentPos - Camera.CFrame.Position -- looks like a direction
                if delta.Magnitude > 0 then
                    args[i] = delta.Unit
                    changed = true
                end
            end
        elseif t == "CFrame" then
            args[i] = CFrame.new(SilentPos)
            changed = true
        elseif t == "Instance" and idx > 0 and SilentTarget then
            local ok, isPart = pcall(function() return v:IsA("BasePart") end)
            if ok and isPart then
                args[i] = SilentTarget
                changed = true
            else
                local okH, isHum = pcall(function() return v:IsA("Humanoid") end)
                if okH and isHum and SilentTarget.Parent then
                    local hum = SilentTarget.Parent:FindFirstChildOfClass("Humanoid")
                    if hum then
                        args[i] = hum
                        changed = true
                    end
                end
            end
        end
    end
    return changed
end

local function installHooks()
    if hooksTried then return HOOKS_OK end
    hooksTried = true
    if not HAS_HOOK then return false end

    local wrap = (type(newcclosure) == "function") and newcclosure or function(f) return f end

    local function callOld(self, method, ...)
        if type(setnamecallmethod) == "function" then setnamecallmethod(method) end
        return oldNamecall(self, ...)
    end

    local ok, err = pcall(function()
        oldIndex = hookmetamethod(game, "__index", wrap(function(self, key)
            if SilentPos and S.Silent.Enabled and self == Mouse
                and (key == "Hit" or key == "Target" or key == "UnitRay")
                and not isOurCall() and silentRoll() then
                if key == "Hit" then return CFrame.new(SilentPos) end
                if key == "Target" then return SilentTarget end
                local origin = Camera.CFrame.Position
                local delta = SilentPos - origin
                if delta.Magnitude > 0 then return Ray.new(origin, delta.Unit) end
            end
            return oldIndex(self, key)
        end))

        oldNamecall = hookmetamethod(game, "__namecall", wrap(function(self, ...)
            local method = getnamecallmethod()

            -- Remotes: logger + optional redirect of the chosen remote
            if method == "FireServer" or method == "InvokeServer" then
                local wantLog = S.Silent.LogRemotes
                local wantRedirect = S.Silent.RemoteRedirect and SilentPos ~= nil
                    and RedirectRemote ~= nil and self == RedirectRemote
                if (wantLog or wantRedirect) and not isOurCall() then
                    local args = table.pack(...)
                    if wantLog then logRemote(self, args) end
                    if wantRedirect and silentRoll() and redirectArgs(args) then
                        return callOld(self, method, table.unpack(args, 1, args.n))
                    end
                end
                return callOld(self, method, ...)
            end

            if SilentPos and S.Silent.Enabled then
                -- Camera ray helpers (gun scripts that aim from the screen center)
                if self == Camera and (method == "ViewportPointToRay" or method == "ScreenPointToRay")
                    and not isOurCall() and silentRoll() then
                    local r = callOld(self, method, ...)
                    local delta = SilentPos - r.Origin
                    if delta.Magnitude > 0 then
                        return Ray.new(r.Origin, delta.Unit * r.Direction.Magnitude)
                    end
                    return r
                end

                -- Workspace raycasts
                if self == Workspace and RayMethods[method] and not isOurCall() then
                    local args = table.pack(...)
                    local first = args[1]
                    local minLen = S.Silent.MinRayLength
                    local changed = false
                    if method == "Raycast" then
                        local dir = args[2]
                        if typeof(first) == "Vector3" and typeof(dir) == "Vector3"
                            and dir.Magnitude >= minLen and silentRoll() then
                            local delta = SilentPos - first
                            if delta.Magnitude > 0 then
                                args[2] = delta.Unit * dir.Magnitude
                                changed = true
                            end
                        end
                    elseif typeof(first) == "Ray" and first.Direction.Magnitude >= minLen
                        and silentRoll() then
                        local delta = SilentPos - first.Origin
                        if delta.Magnitude > 0 then
                            args[1] = Ray.new(first.Origin, delta.Unit * first.Direction.Magnitude)
                            changed = true
                        end
                    end
                    if changed then
                        return callOld(self, method, table.unpack(args, 1, args.n))
                    end
                end
            end

            return callOld(self, method, ...)
        end))
    end)

    if ok then
        HOOKS_OK = true
    else
        warn("[Angelhub] Hook install failed: " .. tostring(err))
        -- roll back a half-installed hook set
        if oldIndex then pcall(hookmetamethod, game, "__index", oldIndex) end
        if oldNamecall then pcall(hookmetamethod, game, "__namecall", oldNamecall) end
        oldIndex, oldNamecall = nil, nil
    end
    return HOOKS_OK
end

local function remotePath(remote)
    local ok, path = pcall(function() return remote:GetFullName() end)
    if ok and path then return path end
    return tostring(remote)
end

local function buildRemoteLabels()
    local sorted = {}
    for _, e in ipairs(RemoteList) do table.insert(sorted, e) end
    table.sort(sorted, function(a, b) return a.Count > b.Count end)
    local labels, map = {}, {}
    for i = 1, math.min(#sorted, 40) do
        local e = sorted[i]
        local label = string.format("%d) %s (%s) x%d", i, remotePath(e.Remote),
            e.Sig == "" and "no args" or e.Sig, e.Count)
        table.insert(labels, label)
        map[label] = e
    end
    return labels, map
end

--------------------------------------------------------------------------------
-- ESP: Drawing path, GUI-instance fallback path, chams (Highlight)
--------------------------------------------------------------------------------
local ESPObjects = {}   -- Drawing objects per player
local Fallback = {}     -- BillboardGui/SelectionBox per player
local Chams = {}        -- Highlight per player
local lastDrawingMode = nil

-- Standard Roblox rig part names (not game-specific data).
local BONES_R15 = {
    { "Head", "UpperTorso" }, { "UpperTorso", "LowerTorso" },
    { "UpperTorso", "LeftUpperArm" }, { "LeftUpperArm", "LeftLowerArm" }, { "LeftLowerArm", "LeftHand" },
    { "UpperTorso", "RightUpperArm" }, { "RightUpperArm", "RightLowerArm" }, { "RightLowerArm", "RightHand" },
    { "LowerTorso", "LeftUpperLeg" }, { "LeftUpperLeg", "LeftLowerLeg" }, { "LeftLowerLeg", "LeftFoot" },
    { "LowerTorso", "RightUpperLeg" }, { "RightUpperLeg", "RightLowerLeg" }, { "RightLowerLeg", "RightFoot" },
}
local BONES_R6 = {
    { "Head", "Torso" }, { "Torso", "Left Arm" }, { "Torso", "Right Arm" },
    { "Torso", "Left Leg" }, { "Torso", "Right Leg" },
}
local MAX_BONES = 14
local ESP_SINGLE = { "Box", "Fill", "Name", "Info", "Health", "HealthBack", "Tracer", "HeadDot" }
local ESP_ARRAYS = { "Corners", "Bones" }

local function eachDrawing(o, fn)
    for _, k in ipairs(ESP_SINGLE) do
        if o[k] then fn(o[k]) end
    end
    for _, k in ipairs(ESP_ARRAYS) do
        for _, d in ipairs(o[k]) do fn(d) end
    end
end

local function newESP()
    local function line(thickness)
        local l = Drawing.new("Line")
        l.Thickness = thickness
        return l
    end

    local box = Drawing.new("Square")
    box.Thickness = 1
    box.Filled = false

    local fill = Drawing.new("Square")
    fill.Thickness = 1
    fill.Filled = true
    fill.Transparency = 0.15

    local name = Drawing.new("Text")
    name.Size = 13
    name.Center = true
    name.Outline = true

    local info = Drawing.new("Text")
    info.Size = 12
    info.Center = true
    info.Outline = true

    local headDot = Drawing.new("Circle")
    headDot.Thickness = 1
    headDot.Filled = false
    headDot.NumSides = 16

    local o = {
        Box = box, Fill = fill, Name = name, Info = info,
        Health = line(2), HealthBack = line(4), Tracer = line(1), HeadDot = headDot,
        Corners = {}, Bones = {},
    }
    for i = 1, 8 do o.Corners[i] = line(1) end
    for i = 1, MAX_BONES do o.Bones[i] = line(1) end
    eachDrawing(o, function(d) d.Visible = false end)
    return o
end

local function hideESP(o)
    eachDrawing(o, function(d) d.Visible = false end)
end

local function removeESP(o)
    eachDrawing(o, function(d) pcall(function() d:Remove() end) end)
end

local function newFallback()
    local gui = Instance.new("BillboardGui")
    gui.Name = randName()
    gui.AlwaysOnTop = true
    gui.Size = UDim2.fromOffset(140, 40)
    gui.StudsOffset = Vector3.new(0, 2.8, 0)
    gui.Enabled = false
    local label = Instance.new("TextLabel")
    label.BackgroundTransparency = 1
    label.Size = UDim2.fromScale(1, 1)
    label.Font = Enum.Font.GothamBold
    label.TextSize = 13
    label.TextStrokeTransparency = 0.4
    label.Parent = gui
    gui.Parent = GuiParent

    local box = Instance.new("SelectionBox")
    box.Name = randName()
    box.LineThickness = 0.03
    box.SurfaceTransparency = 1
    box.Parent = GuiParent

    return { Gui = gui, Label = label, Box = box }
end

local function hideFallback(f)
    f.Gui.Enabled = false
    f.Box.Adornee = nil
end

local function removeFallback(f)
    pcall(function() f.Gui:Destroy() end)
    pcall(function() f.Box:Destroy() end)
end

local function getESPInfo(plr)
    local V = S.Visual
    if not (V.Enabled and isEnemy(plr, V.TeamCheck)) then return nil end
    local char = plr.Character
    local alive, hum = isAlive(char)
    if not alive then return nil end
    local root = char:FindFirstChild("HumanoidRootPart")
    local head = char:FindFirstChild("Head")
    if not (root and head) then return nil end
    local dist = (root.Position - Camera.CFrame.Position).Magnitude
    if dist > V.MaxDistance then return nil end
    return char, hum, root, head, dist
end

local function drawESP(o, plr, hum, root, head, dist, color, viewport)
    local V = S.Visual
    local off = Vector2.new(0, V.YOffset)
    local top = Camera:WorldToViewportPoint(head.Position + Vector3.new(0, 0.7, 0))
    local bottom = Camera:WorldToViewportPoint(root.Position - Vector3.new(0, 3, 0))
    if top.Z <= 0 or bottom.Z <= 0 then
        hideESP(o)
        return
    end

    local height = math.abs(bottom.Y - top.Y)
    local width = height * 0.55
    local x = top.X - width / 2
    local y = math.min(top.Y, bottom.Y)
    local pos = Vector2.new(x, y) + off
    local size = Vector2.new(width, height)

    -- box: full outline, corner brackets, optional translucent fill
    o.Box.Size = size
    o.Box.Position = pos
    o.Box.Color = color
    o.Box.Visible = V.Boxes and V.BoxStyle == "Full"

    o.Fill.Size = size
    o.Fill.Position = pos
    o.Fill.Color = color
    o.Fill.Visible = V.Boxes and V.BoxFill

    if V.Boxes and V.BoxStyle == "Corner" then
        local cl = math.max(width * 0.25, 4)
        local x1, y1 = pos.X, pos.Y
        local x2, y2 = pos.X + width, pos.Y + height
        local segs = {
            { Vector2.new(x1, y1), Vector2.new(x1 + cl, y1) }, { Vector2.new(x1, y1), Vector2.new(x1, y1 + cl) },
            { Vector2.new(x2, y1), Vector2.new(x2 - cl, y1) }, { Vector2.new(x2, y1), Vector2.new(x2, y1 + cl) },
            { Vector2.new(x1, y2), Vector2.new(x1 + cl, y2) }, { Vector2.new(x1, y2), Vector2.new(x1, y2 - cl) },
            { Vector2.new(x2, y2), Vector2.new(x2 - cl, y2) }, { Vector2.new(x2, y2), Vector2.new(x2, y2 - cl) },
        }
        for i = 1, 8 do
            local l = o.Corners[i]
            l.From, l.To, l.Color, l.Visible = segs[i][1], segs[i][2], color, true
        end
    else
        for i = 1, 8 do o.Corners[i].Visible = false end
    end

    -- name above, distance + held item below
    o.Name.Text = plr.DisplayName
    o.Name.Position = Vector2.new(top.X, y - 16) + off
    o.Name.Color = color
    o.Name.Visible = V.Names

    local infoParts = {}
    if V.Distance then table.insert(infoParts, string.format("%d studs", math.floor(dist))) end
    if V.HeldItem and hum.Parent then
        local tool = hum.Parent:FindFirstChildOfClass("Tool")
        if tool then table.insert(infoParts, tool.Name) end
    end
    o.Info.Text = table.concat(infoParts, " | ")
    o.Info.Position = Vector2.new(top.X, y + height + 2) + off
    o.Info.Color = color
    o.Info.Visible = #infoParts > 0

    -- health bar with dark backing
    local frac = math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
    local bx = x - 5
    o.HealthBack.From = Vector2.new(bx, y + height + 1) + off
    o.HealthBack.To = Vector2.new(bx, y - 1) + off
    o.HealthBack.Color = Color3.new(0, 0, 0)
    o.HealthBack.Visible = V.Health
    o.Health.From = Vector2.new(bx, y + height) + off
    o.Health.To = Vector2.new(bx, y + height - height * frac) + off
    o.Health.Color = Color3.fromRGB(255, 0, 0):Lerp(Color3.fromRGB(0, 255, 0), frac)
    o.Health.Visible = V.Health

    -- tracer
    local origin
    if V.TracerOrigin == "Center" then
        origin = Vector2.new(viewport.X / 2, viewport.Y / 2)
    elseif V.TracerOrigin == "Top" then
        origin = Vector2.new(viewport.X / 2, 0)
    else
        origin = Vector2.new(viewport.X / 2, viewport.Y)
    end
    o.Tracer.From = origin + off
    o.Tracer.To = Vector2.new(bottom.X, bottom.Y) + off
    o.Tracer.Color = color
    o.Tracer.Visible = V.Tracers

    -- head dot
    local hp = Camera:WorldToViewportPoint(head.Position)
    o.HeadDot.Position = Vector2.new(hp.X, hp.Y) + off
    o.HeadDot.Radius = math.max(height * 0.06, 2)
    o.HeadDot.Color = color
    o.HeadDot.Visible = V.HeadDot and hp.Z > 0

    -- skeleton
    if V.Skeleton and hum.Parent then
        local char = hum.Parent
        local bones = char:FindFirstChild("UpperTorso") and BONES_R15 or BONES_R6
        for i = 1, MAX_BONES do
            local l = o.Bones[i]
            local pair = bones[i]
            local visible = false
            if pair then
                local a, b = char:FindFirstChild(pair[1]), char:FindFirstChild(pair[2])
                if a and b and a:IsA("BasePart") and b:IsA("BasePart") then
                    local pa = Camera:WorldToViewportPoint(a.Position)
                    local pb = Camera:WorldToViewportPoint(b.Position)
                    if pa.Z > 0 and pb.Z > 0 then
                        l.From = Vector2.new(pa.X, pa.Y) + off
                        l.To = Vector2.new(pb.X, pb.Y) + off
                        l.Color = color
                        visible = true
                    end
                end
            end
            l.Visible = visible
        end
    else
        for i = 1, MAX_BONES do o.Bones[i].Visible = false end
    end
end

local function updateFallback(plr, char, hum, head, dist, color)
    local f = Fallback[plr]
    if not char then
        if f then hideFallback(f) end
        return
    end
    if not f then
        f = newFallback()
        Fallback[plr] = f
    end
    local V = S.Visual
    local lines = {}
    if V.Names then table.insert(lines, plr.DisplayName) end
    local parts = {}
    if V.Health then table.insert(parts, string.format("HP %d", math.floor(hum.Health))) end
    if V.Distance then table.insert(parts, string.format("%d studs", math.floor(dist))) end
    if V.HeldItem then
        local tool = char:FindFirstChildOfClass("Tool")
        if tool then table.insert(parts, tool.Name) end
    end
    if #parts > 0 then table.insert(lines, table.concat(parts, " | ")) end

    f.Gui.Adornee = head
    f.Gui.Enabled = #lines > 0
    f.Label.Text = table.concat(lines, "\n")
    f.Label.TextColor3 = color
    f.Box.Adornee = V.Boxes and char or nil
    f.Box.Color3 = color
end

local function updateVisuals()
    local V = S.Visual
    local viewport = Camera.ViewportSize
    local usingDrawing = HAS_DRAWING and not V.ForceGui

    if usingDrawing ~= lastDrawingMode then
        lastDrawingMode = usingDrawing
        for _, o in pairs(ESPObjects) do hideESP(o) end
        for _, f in pairs(Fallback) do hideFallback(f) end
    end

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer then
            local char, hum, root, head, dist = getESPInfo(plr)
            local color = V.Color
            if V.UseTeamColor and plr.Team ~= nil then color = plr.TeamColor.Color end

            -- chams
            local h = Chams[plr]
            if char and V.Chams then
                if not h then
                    h = Instance.new("Highlight")
                    h.Name = randName()
                    h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                    h.FillTransparency = 0.5
                    h.Parent = GuiParent
                    Chams[plr] = h
                end
                h.Adornee = char
                h.FillColor = color
                h.OutlineColor = color
                h.Enabled = true
            elseif h then
                h.Enabled = false
            end

            -- labels / boxes / bars
            if usingDrawing then
                local o = ESPObjects[plr]
                if char then
                    if not o then
                        o = newESP()
                        ESPObjects[plr] = o
                    end
                    drawESP(o, plr, hum, root, head, dist, color, viewport)
                elseif o then
                    hideESP(o)
                end
            else
                updateFallback(plr, char, hum, head, dist, color)
            end
        end
    end
end

--------------------------------------------------------------------------------
-- Hit sounds (heuristic: another player's health drops while you are shooting)
--------------------------------------------------------------------------------
-- Built-in client sounds; availability on your client version is UNVERIFIED. Use "Custom ID" otherwise.
local HitPresets = {
    ["Ping (built-in)"]  = "rbxasset://sounds/electronicpingshort.wav",
    ["Click (built-in)"] = "rbxasset://sounds/clickfast.wav",
}

-- Accepts: a number (asset id), an "rbxassetid://..." / "rbxasset://..." string, or the name of an
-- audio file inside the executor workspace folder (needs isfile + getcustomasset).
local function resolveCustom(id)
    if id == nil or id == "" then return nil end
    if tonumber(id) then return "rbxassetid://" .. id end
    if string.sub(id, 1, 3) == "rbx" then return id end
    if type(isfile) == "function" and type(getcustomasset) == "function" then
        local okF, exists = pcall(isfile, id)
        if okF and exists then
            local okA, asset = pcall(getcustomasset, id)
            if okA and asset then return asset end
        end
    end
    return nil
end

local function resolveSoundId()
    local H = S.Hit
    if H.Preset == "Custom ID" then return resolveCustom(H.CustomId) end
    return HitPresets[H.Preset]
end

local function resolveHeadshotId()
    local H = S.Hit
    if H.HeadshotPreset == "Custom ID" then return resolveCustom(H.HeadshotCustom) end
    return HitPresets[H.HeadshotPreset]
end

local function playHit(kill, headshot)
    local H = S.Hit
    local id, volume, pitch
    if headshot then
        id = resolveHeadshotId() or resolveSoundId() -- fall back to the normal sound if no headshot sound resolves
        volume, pitch = H.HeadshotVolume, H.HeadshotPitch
    else
        id = resolveSoundId()
        volume, pitch = H.Volume, (kill and H.KillPitch or H.Pitch)
    end
    if not id then return end
    local snd = Instance.new("Sound")
    snd.Name = randName()
    snd.SoundId = id
    snd.Volume = volume
    snd.PlaybackSpeed = pitch / 100
    snd.Parent = SoundService
    snd:Play()
    Debris:AddItem(snd, 5)
end

local HitConns = {} -- [plr] = { Char = conn, Hum = conn }
local lastHitPlay = 0

-- Heuristic: the game does not tell us which body part was hit, so we infer a headshot from
-- (a) the head being the body part nearest the crosshair, and/or (b) one hit removing a large share of health.
local function isHeadshot(plr, delta, maxHealth)
    local H = S.Hit
    if H.HeadshotDamagePct > 0 and maxHealth > 0 and (delta / maxHealth) * 100 >= H.HeadshotDamagePct then
        return true
    end
    if H.CrosshairHead then
        local char = plr.Character
        local head = char and char:FindFirstChild("Head")
        local root = char and char:FindFirstChild("HumanoidRootPart")
        if head and root and Camera then
            local point = getAimPoint()
            local hp, headOnScreen = Camera:WorldToViewportPoint(head.Position)
            local rp = Camera:WorldToViewportPoint(root.Position)
            if headOnScreen then
                local headDist = (Vector2.new(hp.X, hp.Y) - point).Magnitude
                local rootDist = (Vector2.new(rp.X, rp.Y) - point).Magnitude
                if headDist <= H.HeadRadius and headDist < rootDist then return true end
            end
        end
    end
    return false
end

local function onEnemyDamaged(plr, delta, killed, maxHealth)
    local H = S.Hit
    if not H.Enabled or not Camera then return end
    local now = os.clock()
    if H.OnlyWhenShooting and now - lastFire > 0.6 then return end
    if delta < H.MinDamage then return end
    local char = plr.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if not root or (root.Position - Camera.CFrame.Position).Magnitude > H.MaxDistance then return end
    if now - lastHitPlay < 0.04 then return end
    lastHitPlay = now
    playHit(killed, isHeadshot(plr, delta, maxHealth or 100))
end

local function hookPlayerHealth(plr)
    if plr == LocalPlayer or HitConns[plr] then return end
    local rec = {}
    HitConns[plr] = rec

    local function bindChar(char)
        task.spawn(function()
            local hum = char:WaitForChild("Humanoid", 10)
            if not hum or Unloaded or HitConns[plr] ~= rec then return end
            if rec.Hum then rec.Hum:Disconnect() end
            local last = hum.Health
            rec.Hum = hum.HealthChanged:Connect(function(h)
                local delta = last - h
                last = h
                if delta > 0 then onEnemyDamaged(plr, delta, h <= 0, hum.MaxHealth) end
            end)
        end)
    end

    rec.Char = plr.CharacterAdded:Connect(bindChar)
    if plr.Character then bindChar(plr.Character) end
end

local function unhookPlayerHealth(plr)
    local rec = HitConns[plr]
    if not rec then return end
    HitConns[plr] = nil
    for _, c in pairs(rec) do pcall(function() c:Disconnect() end) end
end

track(Players.PlayerAdded:Connect(hookPlayerHealth))
for _, plr in ipairs(Players:GetPlayers()) do hookPlayerHealth(plr) end

track(Players.PlayerRemoving:Connect(function(plr)
    unhookPlayerHealth(plr)
    local o = ESPObjects[plr]
    if o then removeESP(o) ESPObjects[plr] = nil end
    local f = Fallback[plr]
    if f then removeFallback(f) Fallback[plr] = nil end
    local h = Chams[plr]
    if h then pcall(function() h:Destroy() end) Chams[plr] = nil end
end))

--------------------------------------------------------------------------------
-- Gun mods (heuristic scan of the equipped tool; restores originals)
--------------------------------------------------------------------------------
local GunEntries = {}
local scannedTool = nil

local function norm(s)
    return (string.lower(tostring(s)):gsub("[^%w]", ""))
end

local function has(n, list)
    for _, s in ipairs(list) do
        if string.find(n, s, 1, true) then return true end
    end
    return false
end

local RuleLists = {
    Recoil      = { "recoil" },
    Spread      = { "spread", "inaccuracy", "bloom" },
    Reload      = { "reloadtime", "reloadduration", "reloaddelay" },
    DelayDown   = { "firedelay", "shootdelay", "shotdelay", "cooldown", "timebetweenshots", "firecooldown" },
    RateUp      = { "firerate", "rateoffire", "rpm", "shotspersecond" },
    Ammo        = { "ammo", "clip", "magazine" },
    AmmoExclude = { "type", "damage", "pickup", "box", "cost", "price" },
}
local FullAutoKeys = { auto = true, automatic = true, fullauto = true, isautomatic = true, autofire = true, isauto = true }

local function addEntry(out, kind, container, key, leafName, parentKey, value, label)
    if #out >= 400 then return end
    table.insert(out, {
        Kind = kind, Container = container, Key = key,
        Leaf = norm(leafName), Norm = norm(parentKey .. leafName),
        Orig = value, Applied = false, NoRestore = false, Label = label,
    })
end

local function collectTable(tbl, parentKey, depth, visited, out, label)
    if depth > 3 or visited[tbl] or #out >= 400 then return end
    visited[tbl] = true
    pcall(function()
        for k, v in pairs(tbl) do
            if type(k) == "string" then
                local t = type(v)
                if t == "number" or t == "boolean" then
                    addEntry(out, "table", tbl, k, k, parentKey, v, label .. "." .. k)
                elseif t == "table" then
                    collectTable(v, k, depth + 1, visited, out, label .. "." .. k)
                end
            end
        end
    end)
end

local function collectInstance(inst, out, visited)
    local okA, attrs = pcall(function() return inst:GetAttributes() end)
    if okA and type(attrs) == "table" then
        for name, v in pairs(attrs) do
            local t = type(v)
            if t == "number" or t == "boolean" then
                addEntry(out, "attr", inst, name, name, "", v, inst.Name .. "@" .. name)
            end
        end
    end
    if inst:IsA("NumberValue") or inst:IsA("IntValue") or inst:IsA("BoolValue") then
        addEntry(out, "value", inst, "Value", inst.Name, "", inst.Value, inst:GetFullName())
    elseif inst:IsA("ModuleScript") then
        local ok, mod = pcall(require, inst)
        if ok and type(mod) == "table" then
            collectTable(mod, "", 1, visited, out, inst.Name)
        end
    end
end

local function getEntry(e)
    local ok, v = pcall(function()
        if e.Kind == "attr" then return e.Container:GetAttribute(e.Key) end
        if e.Kind == "value" then return e.Container.Value end
        return e.Container[e.Key]
    end)
    if ok then return v end
    return nil
end

local function setEntry(e, v)
    pcall(function()
        if e.Kind == "attr" then e.Container:SetAttribute(e.Key, v)
        elseif e.Kind == "value" then e.Container.Value = v
        else e.Container[e.Key] = v end
    end)
end

local function matchCategory(e)
    local n, orig = e.Norm, e.Orig
    local isNum = type(orig) == "number"
    if isNum and has(n, RuleLists.Recoil) then return "NoRecoil" end
    if isNum and has(n, RuleLists.Spread) then return "NoSpread" end
    if isNum and has(n, RuleLists.Reload) then return "FastReload" end
    if isNum and (has(n, RuleLists.DelayDown) or has(n, RuleLists.RateUp)) then return "RapidFire" end
    if isNum and has(n, RuleLists.Ammo) and not has(n, RuleLists.AmmoExclude) then return "InfAmmo" end
    if type(orig) == "boolean" and FullAutoKeys[e.Leaf] then return "FullAuto" end
    return nil
end

local function categoryEnabled(cat)
    local G = S.Gun
    if cat == "NoRecoil" then return G.NoRecoil end
    if cat == "NoSpread" then return G.NoSpread end
    if cat == "FastReload" then return G.FastReload end
    if cat == "FullAuto" then return G.FullAuto end
    if cat == "RapidFire" then return G.RapidFire and not S.Safe.Enabled end
    if cat == "InfAmmo" then return G.InfAmmo and not S.Safe.Enabled end
    return false
end

local function valueFor(cat, e)
    local orig = e.Orig
    if cat == "NoRecoil" or cat == "NoSpread" then return 0 end
    if cat == "FastReload" then return orig * 0.1 end
    if cat == "RapidFire" then
        local mult = math.max(S.Gun.RapidMult, 1)
        local isDelay = has(e.Norm, RuleLists.DelayDown)
            or (has(e.Norm, RuleLists.RateUp) and orig < 2 and not string.find(e.Norm, "rpm", 1, true))
        if isDelay then return orig / mult end
        return orig * mult
    end
    if cat == "InfAmmo" then return math.max(orig, 999) end
    if cat == "FullAuto" then return true end
    return nil
end

local function restoreGun()
    for _, e in ipairs(GunEntries) do
        if e.Applied and not e.NoRestore then setEntry(e, e.Orig) end
        e.Applied = false
    end
end

local function applyEntry(e)
    local cat = matchCategory(e)
    if cat and categoryEnabled(cat) then
        local want = valueFor(cat, e)
        if want ~= nil and getEntry(e) ~= want then setEntry(e, want) end
        e.Applied = true
        if cat == "InfAmmo" then e.NoRestore = true end
    elseif e.Applied then
        if not e.NoRestore then setEntry(e, e.Orig) end
        e.Applied = false
    end
end

local function anyGunMod()
    local G = S.Gun
    return G.NoRecoil or G.NoSpread or G.FastReload or G.FullAuto
        or (G.RapidFire and not S.Safe.Enabled) or (G.InfAmmo and not S.Safe.Enabled)
end

local function scanTool(tool)
    local out, visited = {}, {}
    collectInstance(tool, out, visited)
    for _, d in ipairs(tool:GetDescendants()) do
        if #out >= 400 then break end
        collectInstance(d, out, visited)
    end
    local lname = string.lower(tool.Name)
    for _, d in ipairs(ReplicatedStorage:GetDescendants()) do
        if #out >= 400 then break end
        if d:IsA("ModuleScript") and string.lower(d.Name) == lname then
            collectInstance(d, out, visited)
        end
    end
    GunEntries = out
    local matched = 0
    for _, e in ipairs(out) do
        if matchCategory(e) then matched = matched + 1 end
    end
    if notify then
        notify(string.format("Gun scan: %d fields in '%s', %d match mod rules.", #out, tool.Name, matched), 6)
    end
end

local gunAccum = 0
local function stepGun(dt)
    gunAccum = gunAccum + dt
    if gunAccum < 0.25 then return end
    gunAccum = 0

    local char = LocalPlayer.Character
    local tool = char and char:FindFirstChildOfClass("Tool")
    if tool ~= scannedTool then
        restoreGun()
        GunEntries = {}
        scannedTool = nil
    end
    if tool and not scannedTool and anyGunMod() then
        scannedTool = tool
        scanTool(tool)
    end
    for _, e in ipairs(GunEntries) do applyEntry(e) end
end

local function rescanGun()
    restoreGun()
    GunEntries = {}
    scannedTool = nil
end

local function gunFieldLines()
    local lines = {}
    for _, e in ipairs(GunEntries) do
        table.insert(lines, string.format("%s = %s [%s]", e.Label, tostring(e.Orig), matchCategory(e) or "-"))
    end
    return lines
end

--------------------------------------------------------------------------------
-- Frame steps
--------------------------------------------------------------------------------
local aimState = { Player = nil }
local silentState = { Player = nil }
local lastAimPart, aimAcquiredAt = nil, 0

local function stepCircles(point)
    local A, Si = S.Aimbot, S.Silent
    -- shown whenever "Show FOV Circle" is on, even if the feature itself is still off
    AimCircle.Update(A.ShowFOV, point, eff(A.FOV, SAFE.AimFOV), A.FOVColor)
    SilentCircle.Update(Si.ShowFOV, point, eff(Si.FOV, SAFE.SilentFOV), Si.FOVColor)
end

local function stepAimbot(point, dt)
    local A = S.Aimbot
    if not (A.Enabled and isAiming()) then
        aimState.Player = nil
        lastAimPart = nil
        return
    end
    local part = acquire(aimState, point, A, A.Sticky, eff(A.FOV, SAFE.AimFOV))
    if not part then
        lastAimPart = nil
        return
    end

    local now = os.clock()
    if part ~= lastAimPart then
        lastAimPart = part
        aimAcquiredAt = now
    end
    local h = math.clamp(A.Humanize, 0, 100) / 100
    if now - aimAcquiredAt < h * 0.25 then return end -- human-like reaction delay

    local pos = predicted(part, A.Prediction)
    if h > 0 then
        pos = pos + Vector3.new(
            math.noise(now * 2.3, 1.7), math.noise(now * 1.9, 8.1), math.noise(now * 2.7, 4.4)
        ) * (h * 1.2)
    end

    local goal = CFrame.lookAt(Camera.CFrame.Position, pos)
    local s = math.clamp(eff(A.Strength, SAFE.Strength) / 100, 0.01, 1)
    local alpha = 1 - (1 - s) ^ (dt * 60) -- frame-rate independent smoothing
    Camera.CFrame = Camera.CFrame:Lerp(goal, math.clamp(alpha, 0, 1))
end

local function stepSilent(point)
    local Si = S.Silent
    if Si.Enabled and HOOKS_OK then
        SilentTarget = acquire(silentState, point, Si, true, eff(Si.FOV, SAFE.SilentFOV))
        SilentPos = SilentTarget and predicted(SilentTarget, Si.Prediction) or nil
    else
        SilentTarget, SilentPos = nil, nil
        silentState.Player = nil
    end
end

local RENDER_NAME = randName()

local function onFrame(dt)
    if Unloaded then return end
    Camera = Workspace.CurrentCamera
    if not Camera then return end

    local point = getAimPoint()
    safe("fov circles", stepCircles, point)
    safe("aimbot", stepAimbot, point, dt)
    safe("silent aim target", stepSilent, point)
    safe("visuals", updateVisuals)
    if S.Misc.FOV then Camera.FieldOfView = S.Misc.FOVValue end
end

RunService:BindToRenderStep(RENDER_NAME, Enum.RenderPriority.Camera.Value + 1, onFrame)

--------------------------------------------------------------------------------
-- Misc features
--------------------------------------------------------------------------------
local Orig = { WalkSpeed = 16, JumpPower = 50, UseJumpPower = true }

local function getHumanoid()
    local char = LocalPlayer.Character
    return char and char:FindFirstChildOfClass("Humanoid")
end

-- CFrame speed: pushes the root part along the move direction (extra studs/s on top of normal speed).
local function stepCFrameSpeed(dt)
    local M = S.Misc
    if not (M.WalkSpeed and M.SpeedMethod == "CFrame") then return end
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if not hum or not root or hum.Health <= 0 or hum.SeatPart ~= nil then return end -- seated: vehicle handles motion
    local dir = hum.MoveDirection
    if dir.Magnitude < 0.1 then return end
    local extra = math.max(eff(M.WalkSpeedValue, SAFE.WalkSpeed) - Orig.WalkSpeed, 0)
    root.CFrame = root.CFrame + dir * (extra * dt)
end

-- Rainbow car: client-side recolor of the vehicle you are seated in (other players do not see it).
local Car = { Model = nil, Parts = {}, Orig = {} }

local function getVehicleModel()
    local hum = getHumanoid()
    local seat = hum and hum.SeatPart
    if not seat then return nil end
    local m = seat:FindFirstAncestorOfClass("Model")
    if not m then return nil end
    while m.Parent and m.Parent:IsA("Model") do m = m.Parent end
    return m
end

local function carRestore()
    for part, col in pairs(Car.Orig) do
        pcall(function() part.Color = col end)
    end
    Car.Model, Car.Parts, Car.Orig = nil, {}, {}
end

local function carCollect(model)
    Car.Parts, Car.Orig = {}, {}
    for _, d in ipairs(model:GetDescendants()) do
        if #Car.Parts >= 600 then break end
        if d:IsA("BasePart") then
            local skip = false
            if not S.Misc.RainbowAll then
                local mat = d.Material
                skip = d.Transparency >= 0.5 or mat == Enum.Material.Glass or mat == Enum.Material.Neon
                    or mat == Enum.Material.ForceField
                    or has(string.lower(d.Name), { "wheel", "tire", "light", "glass", "window", "siren", "lamp" })
            end
            if not skip then
                Car.Orig[d] = d.Color
                table.insert(Car.Parts, d)
            end
        end
    end
end

local carAccum = 0
local function stepRainbowCar(dt)
    if not S.Misc.RainbowCar then
        if Car.Model then carRestore() end
        return
    end
    carAccum = carAccum + dt
    if carAccum < 0.05 then return end
    carAccum = 0

    local model = getVehicleModel()
    if model ~= Car.Model then
        carRestore()
        if not model then return end
        Car.Model = model
        carCollect(model)
    end
    if not model then return end

    local color = Color3.fromHSV((os.clock() * S.Misc.RainbowSpeed / 20) % 1, 1, 1)
    for _, part in ipairs(Car.Parts) do
        if part.Parent then part.Color = color end
    end
end

track(RunService.Heartbeat:Connect(function(dt)
    if Unloaded then return end
    local M = S.Misc
    local hum = getHumanoid()
    if hum then
        if M.WalkSpeed and M.SpeedMethod == "WalkSpeed" then
            hum.WalkSpeed = eff(M.WalkSpeedValue, SAFE.WalkSpeed)
        end
        if M.JumpPower then
            hum.UseJumpPower = true
            hum.JumpPower = eff(M.JumpPowerValue, SAFE.JumpPower)
        end
    end
    safe("gun mods", stepGun, dt)
    safe("cframe speed", stepCFrameSpeed, dt)
    safe("rainbow car", stepRainbowCar, dt)
end))

track(RunService.Stepped:Connect(function()
    if Unloaded or not S.Misc.Noclip or S.Safe.Enabled then return end
    local char = LocalPlayer.Character
    if not char then return end
    for _, p in ipairs(char:GetDescendants()) do
        if p:IsA("BasePart") and p.CanCollide then p.CanCollide = false end
    end
end))

track(UserInputService.JumpRequest:Connect(function()
    if Unloaded or not S.Misc.InfiniteJump or S.Safe.Enabled then return end
    local hum = getHumanoid()
    if hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
end))

track(LocalPlayer.Idled:Connect(function()
    if Unloaded or not S.Misc.AntiAFK then return end
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
end))

local function setWalkSpeed(on)
    local hum = getHumanoid()
    if on and not S.Misc.WalkSpeed and hum then Orig.WalkSpeed = hum.WalkSpeed end
    S.Misc.WalkSpeed = on
    if not on and hum then hum.WalkSpeed = Orig.WalkSpeed end
    if on and S.Safe.Enabled and S.Misc.WalkSpeedValue > SAFE.WalkSpeed then
        notify(string.format("Safe Mode caps speed at %d. Turn Safe Mode off (Settings) for more.", SAFE.WalkSpeed), 6)
    end
end

local function setSpeedMethod(method)
    S.Misc.SpeedMethod = method
    local hum = getHumanoid()
    if method == "CFrame" and hum then hum.WalkSpeed = Orig.WalkSpeed end -- stop WalkSpeed override
end

local function setJumpPower(on)
    local hum = getHumanoid()
    if on and not S.Misc.JumpPower and hum then
        Orig.JumpPower = hum.JumpPower
        Orig.UseJumpPower = hum.UseJumpPower
    end
    S.Misc.JumpPower = on
    if not on and hum then
        hum.UseJumpPower = Orig.UseJumpPower
        hum.JumpPower = Orig.JumpPower
    end
end

local function setCameraFOV(on)
    S.Misc.FOV = on
    if not on and Camera then Camera.FieldOfView = 70 end
end

--------------------------------------------------------------------------------
-- Unload (single cleanup path)
--------------------------------------------------------------------------------
local function Unload()
    if Unloaded then return end
    Unloaded = true

    S.Aimbot.Enabled = false
    S.Silent.Enabled = false -- hooks stay installed (if they were) but become pass-through
    S.Silent.LogRemotes = false
    S.Silent.RemoteRedirect = false
    S.Hit.Enabled = false
    SilentTarget, SilentPos, RedirectRemote = nil, nil, nil
    releaseAim()

    S.Misc.RainbowCar = false
    pcall(carRestore)
    pcall(restoreGun)
    GunEntries = {}

    pcall(RunService.UnbindFromRenderStep, RunService, RENDER_NAME)
    for _, c in ipairs(Connections) do pcall(function() c:Disconnect() end) end
    for plr in pairs(HitConns) do unhookPlayerHealth(plr) end

    for _, o in pairs(ESPObjects) do removeESP(o) end
    for _, f in pairs(Fallback) do removeFallback(f) end
    for _, h in pairs(Chams) do pcall(function() h:Destroy() end) end
    AimCircle.Remove()
    SilentCircle.Remove()
    pcall(function() Overlay:Destroy() end)

    local hum = getHumanoid()
    if hum then
        if S.Misc.WalkSpeed then hum.WalkSpeed = Orig.WalkSpeed end
        if S.Misc.JumpPower then
            hum.UseJumpPower = Orig.UseJumpPower
            hum.JumpPower = Orig.JumpPower
        end
    end
    if S.Misc.FOV and Camera then Camera.FieldOfView = 70 end

    if Window then pcall(function() Window:Destroy() end) end
    env.Angelhub = nil
end

env.Angelhub = { Unload = Unload }

--------------------------------------------------------------------------------
-- Self test (diagnostics)
--------------------------------------------------------------------------------
local function selfTestLines()
    local guiPath = "?"
    pcall(function() guiPath = GuiParent:GetFullName() end)
    return {
        "Platform: " .. (IS_MOBILE and "mobile" or "PC"),
        "Drawing API: " .. tostring(HAS_DRAWING),
        "hookmetamethod + getnamecallmethod: " .. tostring(HAS_HOOK),
        "checkcaller: " .. tostring(HAS_CHECKCALLER),
        "hooks installed: " .. tostring(HOOKS_OK),
        "gethui: " .. tostring(type(gethui) == "function"),
        "require: " .. tostring(type(require) == "function"),
        "setclipboard: " .. tostring(type(setclipboard) == "function"),
        "GUI parent: " .. guiPath,
        "Camera: " .. tostring(Camera ~= nil),
        "Players in server: " .. #Players:GetPlayers(),
        "Character: " .. tostring(LocalPlayer.Character ~= nil),
        "Scanned tool: " .. (scannedTool and scannedTool.Name or "none"),
        "Gun fields found: " .. #GunEntries,
        "Hit sound id: " .. tostring(resolveSoundId()),
        "Safe Mode: " .. tostring(S.Safe.Enabled),
    }
end

--------------------------------------------------------------------------------
-- WindUI
--------------------------------------------------------------------------------
-- Visible failure message: before WindUI exists there is no other way to tell the user something broke.
local function fatal(msg)
    warn("[Angelhub] " .. msg)
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", { Title = "Angelhub", Text = msg, Duration = 10 })
    end)
end

local WindUI
do
    local urls = {
        "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
        "https://raw.githubusercontent.com/Footagesus/WindUI/main/dist/main.lua",
    }
    local lastErr
    for _, url in ipairs(urls) do
        local ok, lib = pcall(function() return loadstring(game:HttpGet(url))() end)
        if ok and type(lib) == "table" then
            WindUI = lib
            break
        end
        lastErr = lib
    end
    if not WindUI then
        fatal("Could not load WindUI (" .. tostring(lastErr) .. "). Check HttpGet/internet in your executor and run again.")
        Unload()
        return
    end
end

notify = function(content, duration)
    pcall(function()
        WindUI:Notify({ Title = "Angelhub", Content = content, Duration = duration or 4 })
    end)
end

local okWin, winOrErr = pcall(function()
    return WindUI:CreateWindow({
        Title = "Angelhub",
        Icon = "crosshair",
        Author = "Emergency Hamburg",
        Folder = "Angelhub",
        Size = IS_MOBILE and UDim2.fromOffset(480, 320) or UDim2.fromOffset(580, 460),
        Theme = "Dark",
    })
end)
if not okWin or not winOrErr then
    fatal("WindUI CreateWindow failed: " .. tostring(winOrErr))
    Unload()
    return
end
Window = winOrErr

local Config
pcall(function() Config = Window.ConfigManager:CreateConfig("Angelhub") end)

-- UI helpers: one place that touches WindUI element APIs
local function register(flag, element)
    if Config and element then
        pcall(function() Config:Register(flag, element) end)
    end
end

local function section(tab, title)
    pcall(function() tab:Section({ Title = title }) end)
end

local function bind(tbl, key)
    return function(v) tbl[key] = v end
end

-- Every element is created inside a guard: one bad WindUI call must not abort the rest of the menu.
local uiErrors = {}
local function uiGuard(what, fn)
    local ok, res = pcall(fn)
    if not ok then
        table.insert(uiErrors, what .. ": " .. tostring(res))
        warn("[Angelhub] UI element failed (" .. what .. "): " .. tostring(res))
        return nil
    end
    return res
end

-- If a tab cannot be created, hand back a stand-in whose methods do nothing.
local function makeTab(title, icon)
    local tab = uiGuard("tab " .. title, function() return Window:Tab({ Title = title, Icon = icon }) end)
    if tab then return tab end
    return setmetatable({}, { __index = function() return function() return nil end end })
end

local function toggle(tab, flag, title, default, setter)
    local el = uiGuard("toggle " .. title, function()
        return tab:Toggle({
            Title = title, Value = default, Default = default,
            Callback = function(v) setter(v) end,
        })
    end)
    register(flag, el)
    return el
end

-- Toggle for a feature that Safe Mode blocks; tells the user instead of silently doing nothing.
local function riskyToggle(tab, flag, title, tbl, key, onSet)
    return toggle(tab, flag, title, false, function(v)
        tbl[key] = v
        if onSet then onSet(v) end
        if v and S.Safe.Enabled then
            notify(title .. " is blocked while Safe Mode is ON (Settings tab).", 5)
        end
    end)
end

local function slider(tab, flag, title, min, max, default, setter)
    local el = uiGuard("slider " .. title, function()
        return tab:Slider({
            Title = title, Step = 1,
            Value = { Min = min, Max = max, Default = default },
            Callback = function(v)
                v = tonumber(v)
                if v then setter(v) end
            end,
        })
    end)
    register(flag, el)
    return el
end

local function dropdown(tab, flag, title, values, default, setter)
    local el = uiGuard("dropdown " .. title, function()
        return tab:Dropdown({
            Title = title, Values = values, Value = default,
            Callback = function(v)
                if type(v) == "table" then v = v[1] end
                if v ~= nil then setter(v) end
            end,
        })
    end)
    register(flag, el)
    return el
end

local function colorpicker(tab, flag, title, default, setter)
    local el = uiGuard("colorpicker " .. title, function()
        return tab:Colorpicker({
            Title = title, Default = default,
            Callback = function(c) setter(c) end,
        })
    end)
    register(flag, el)
    return el
end

local function input(tab, flag, title, placeholder, default, setter)
    local el = uiGuard("input " .. title, function()
        return tab:Input({
            Title = title, Value = default, Placeholder = placeholder,
            Callback = function(v) setter(tostring(v or "")) end,
        })
    end)
    register(flag, el)
    return el
end

local function button(tab, title, callback)
    uiGuard("button " .. title, function()
        return tab:Button({ Title = title, Callback = callback })
    end)
end

local PartList = { "Head", "Torso", "HumanoidRootPart" }

-- Aimbot tab ------------------------------------------------------------------
local AimTab = makeTab("Aimbot", "crosshair")

section(AimTab, "Aimbot")
toggle(AimTab, "aim_enabled", "Enable Aimbot", false, function(v)
    S.Aimbot.Enabled = v
    if not v then aimState.Player = nil end
end)
dropdown(AimTab, "aim_mode", "Aim Mode (Auto = always, While Touching = finger on screen)",
    { "Auto", "While Touching", "Key (PC)" }, S.Aimbot.Mode, function(v)
        S.Aimbot.Mode = v
        releaseAim()
    end)
dropdown(AimTab, "aim_key", "Aim Key (PC, Key mode)",
    { "Right Mouse", "Left Mouse", "Q", "E", "Left Shift", "Left Alt" },
    S.Aimbot.Key, function(v) S.Aimbot.Key = v aimHeld = false end)
dropdown(AimTab, "aim_part", "Target Part", PartList, S.Aimbot.Part, bind(S.Aimbot, "Part"))
slider(AimTab, "aim_strength", "Strength (higher = snappier)", 1, 100, S.Aimbot.Strength, bind(S.Aimbot, "Strength"))
slider(AimTab, "aim_humanize", "Humanize (reaction delay + wobble)", 0, 100, S.Aimbot.Humanize, bind(S.Aimbot, "Humanize"))
slider(AimTab, "aim_pred", "Prediction (ms)", 0, 300, S.Aimbot.Prediction, bind(S.Aimbot, "Prediction"))
toggle(AimTab, "aim_sticky", "Sticky Target", S.Aimbot.Sticky, bind(S.Aimbot, "Sticky"))
slider(AimTab, "aim_fov", "FOV (pixels; capped at 160 while Safe Mode is ON)", 10, 600, S.Aimbot.FOV, bind(S.Aimbot, "FOV"))
toggle(AimTab, "aim_showfov", "Show FOV Circle", S.Aimbot.ShowFOV, bind(S.Aimbot, "ShowFOV"))
colorpicker(AimTab, "aim_fovcolor", "FOV Circle Color", S.Aimbot.FOVColor, bind(S.Aimbot, "FOVColor"))
toggle(AimTab, "aim_team", "Team Check (skip teammates)", S.Aimbot.TeamCheck, bind(S.Aimbot, "TeamCheck"))
toggle(AimTab, "aim_wall", "Wall Check", S.Aimbot.WallCheck, bind(S.Aimbot, "WallCheck"))
slider(AimTab, "aim_dist", "Max Distance (studs)", 50, 2000, S.Aimbot.MaxDistance, bind(S.Aimbot, "MaxDistance"))

section(AimTab, "Silent Aim")
local silentToggle
silentToggle = toggle(AimTab, "silent_enabled", "Enable Silent Aim", false, function(v)
    if v and not installHooks() then
        S.Silent.Enabled = false
        if silentToggle then pcall(function() silentToggle:Set(false) end) end
        notify("Silent Aim unavailable: hookmetamethod/getnamecallmethod missing or hook install failed.", 7)
        return
    end
    S.Silent.Enabled = v
    if not v then silentState.Player = nil end
end)
dropdown(AimTab, "silent_part", "Target Part", PartList, S.Silent.Part, bind(S.Silent, "Part"))
slider(AimTab, "silent_hit", "Hit Chance (%)", 1, 100, S.Silent.HitChance, bind(S.Silent, "HitChance"))
slider(AimTab, "silent_pred", "Prediction (ms)", 0, 300, S.Silent.Prediction, bind(S.Silent, "Prediction"))
slider(AimTab, "silent_fov", "FOV (pixels)", 10, 600, S.Silent.FOV, bind(S.Silent, "FOV"))
toggle(AimTab, "silent_showfov", "Show FOV Circle", S.Silent.ShowFOV, bind(S.Silent, "ShowFOV"))
colorpicker(AimTab, "silent_fovcolor", "FOV Circle Color", S.Silent.FOVColor, bind(S.Silent, "FOVColor"))
toggle(AimTab, "silent_team", "Team Check (skip teammates)", S.Silent.TeamCheck, bind(S.Silent, "TeamCheck"))
toggle(AimTab, "silent_wall", "Wall Check", S.Silent.WallCheck, bind(S.Silent, "WallCheck"))
slider(AimTab, "silent_dist", "Max Distance (studs)", 50, 2000, S.Silent.MaxDistance, bind(S.Silent, "MaxDistance"))
slider(AimTab, "silent_minray", "Min Ray Length redirected (studs)", 0, 300, S.Silent.MinRayLength, bind(S.Silent, "MinRayLength"))

section(AimTab, "Silent Aim - Remote Finder (use when normal Silent Aim does nothing)")
toggle(AimTab, "silent_log", "1) Log remotes (then shoot a player)", false, function(v)
    if v and not installHooks() then
        S.Silent.LogRemotes = false
        notify("Remote logging needs hookmetamethod/getnamecallmethod.", 6)
        return
    end
    S.Silent.LogRemotes = v
end)

local labelMap = {}
local RemoteDropdown
local NONE_LABEL = "(none - press Refresh first)"

local function refreshRemoteList()
    local labels, map = buildRemoteLabels()
    labelMap = map
    if #labels == 0 then labels = { NONE_LABEL } end
    for _, l in ipairs(labels) do print("[Angelhub remote] " .. l) end
    local ok = RemoteDropdown and pcall(function() RemoteDropdown:Refresh(labels) end)
    notify(string.format("%d remote signature(s) logged%s.", #RemoteList,
        ok and "" or " (dropdown refresh unsupported - see console output)"), 5)
end

button(AimTab, "2) Refresh remote list", refreshRemoteList)
RemoteDropdown = dropdown(AimTab, "silent_remote", "3) Remote to redirect", { NONE_LABEL }, NONE_LABEL, function(label)
    local e = labelMap[label]
    RedirectRemote = e and e.Remote or nil
end)
slider(AimTab, "silent_argidx", "Arg index (0 = all Vector3/CFrame args)", 0, 8, S.Silent.RemoteArgIndex,
    bind(S.Silent, "RemoteArgIndex"))
toggle(AimTab, "silent_redirect", "4) Redirect chosen remote to target", false, function(v)
    if v and not installHooks() then
        S.Silent.RemoteRedirect = false
        notify("Remote redirect needs hookmetamethod/getnamecallmethod.", 6)
        return
    end
    S.Silent.RemoteRedirect = v
end)
button(AimTab, "Copy / print remote log", function()
    local labels = buildRemoteLabels()
    local text = table.concat(labels, "\n")
    print(text)
    if type(setclipboard) == "function" then
        pcall(setclipboard, text)
        notify("Remote log copied and printed.")
    else
        notify("Remote log printed to console.")
    end
end)
button(AimTab, "Clear remote log", function()
    RemoteLog, RemoteList, labelMap, RedirectRemote = {}, {}, {}, nil
    notify("Remote log cleared.")
end)

-- Gun tab ---------------------------------------------------------------------
local GunTab = makeTab("Gun", "target")

section(GunTab, "Gun Mods (heuristic: scans the equipped tool for matching field names)")
toggle(GunTab, "gun_norecoil", "No Recoil", false, bind(S.Gun, "NoRecoil"))
toggle(GunTab, "gun_nospread", "No Spread", false, bind(S.Gun, "NoSpread"))
toggle(GunTab, "gun_reload", "Fast Reload (x0.1 reload time)", false, bind(S.Gun, "FastReload"))
toggle(GunTab, "gun_fullauto", "Full Auto (sets auto/automatic flags)", false, bind(S.Gun, "FullAuto"))
riskyToggle(GunTab, "gun_rapid", "Rapid Fire", S.Gun, "RapidFire")
slider(GunTab, "gun_rapidmult", "Rapid Fire Multiplier", 2, 10, S.Gun.RapidMult, bind(S.Gun, "RapidMult"))
riskyToggle(GunTab, "gun_ammo", "Infinite Ammo (client-side, heuristic)", S.Gun, "InfAmmo")
button(GunTab, "Rescan equipped gun", function()
    rescanGun()
    notify("Rescan queued: equip a gun with a mod enabled.")
end)
button(GunTab, "Print / copy scanned gun fields", function()
    local lines = gunFieldLines()
    if #lines == 0 then
        notify("No fields scanned yet: enable a gun mod and equip a gun first.", 5)
        return
    end
    local text = table.concat(lines, "\n")
    print(text)
    if type(setclipboard) == "function" then pcall(setclipboard, text) end
    notify(string.format("%d gun fields printed to console%s.", #lines,
        type(setclipboard) == "function" and " and copied" or ""), 5)
end)

section(GunTab, "Hit Sounds (heuristic: plays when another player's health drops while you shoot)")
toggle(GunTab, "hit_enabled", "Enable Hit Sound", false, bind(S.Hit, "Enabled"))
dropdown(GunTab, "hit_preset", "Sound", { "Ping (built-in)", "Click (built-in)", "Custom ID" },
    S.Hit.Preset, bind(S.Hit, "Preset"))
input(GunTab, "hit_custom", "Custom Sound ID (number or rbxasset/rbxassetid link)", "e.g. 123456789", S.Hit.CustomId,
    bind(S.Hit, "CustomId"))
slider(GunTab, "hit_volume", "Volume", 1, 10, S.Hit.Volume, bind(S.Hit, "Volume"))
slider(GunTab, "hit_pitch", "Pitch (%)", 50, 200, S.Hit.Pitch, bind(S.Hit, "Pitch"))
slider(GunTab, "hit_killpitch", "Kill Pitch (%)", 50, 250, S.Hit.KillPitch, bind(S.Hit, "KillPitch"))
toggle(GunTab, "hit_shootonly", "Only when I'm shooting (last 0.6s)", S.Hit.OnlyWhenShooting,
    bind(S.Hit, "OnlyWhenShooting"))
slider(GunTab, "hit_dist", "Max Distance (studs)", 50, 1000, S.Hit.MaxDistance, bind(S.Hit, "MaxDistance"))
slider(GunTab, "hit_mindmg", "Min Damage", 1, 50, S.Hit.MinDamage, bind(S.Hit, "MinDamage"))

section(GunTab, "Headshot Sound (CS2 style - you supply the audio)")
dropdown(GunTab, "hs_preset", "Headshot Sound", { "Ping (built-in)", "Click (built-in)", "Custom ID" },
    S.Hit.HeadshotPreset, bind(S.Hit, "HeadshotPreset"))
input(GunTab, "hs_custom", "Headshot Sound: asset ID, rbxassetid link, or audio file name in executor workspace",
    "e.g. 123456789 or headshot.mp3", S.Hit.HeadshotCustom, bind(S.Hit, "HeadshotCustom"))
slider(GunTab, "hs_volume", "Headshot Volume", 1, 10, S.Hit.HeadshotVolume, bind(S.Hit, "HeadshotVolume"))
slider(GunTab, "hs_pitch", "Headshot Pitch (%)", 50, 250, S.Hit.HeadshotPitch, bind(S.Hit, "HeadshotPitch"))
toggle(GunTab, "hs_crosshair", "Headshot = head nearest the crosshair", S.Hit.CrosshairHead,
    bind(S.Hit, "CrosshairHead"))
slider(GunTab, "hs_radius", "Head radius around crosshair (px)", 10, 150, S.Hit.HeadRadius,
    bind(S.Hit, "HeadRadius"))
slider(GunTab, "hs_dmgpct", "Also headshot if one hit >= X% of max health (0 = off)", 0, 100,
    S.Hit.HeadshotDamagePct, bind(S.Hit, "HeadshotDamagePct"))
button(GunTab, "Test headshot sound (reports if it loaded)", function()
    local id = resolveHeadshotId() or resolveSoundId()
    if not id then
        notify("No headshot sound set. Paste an asset ID or a workspace file name.", 6)
        return
    end
    playHit(false, true)
    local snd = Instance.new("Sound")
    snd.Name = randName()
    snd.SoundId = id
    snd.Parent = SoundService
    task.spawn(function()
        local t0 = os.clock()
        while not snd.IsLoaded and os.clock() - t0 < 4 do task.wait(0.1) end
        notify(snd.IsLoaded and "Headshot sound loaded OK." or ("Headshot sound failed to load: " .. id), 6)
        snd:Destroy()
    end)
end)
button(GunTab, "Test hit sound (reports if it loaded)", function()
    local id = resolveSoundId()
    if not id then
        notify("No sound ID set.")
        return
    end
    playHit(false)
    local snd = Instance.new("Sound")
    snd.Name = randName()
    snd.SoundId = id
    snd.Parent = SoundService
    task.spawn(function()
        local t0 = os.clock()
        while not snd.IsLoaded and os.clock() - t0 < 4 do task.wait(0.1) end
        notify(snd.IsLoaded and "Sound loaded OK." or ("Sound failed to load: " .. id), 6)
        snd:Destroy()
    end)
end)

-- Visual tab ------------------------------------------------------------------
local VisTab = makeTab("Visual", "eye")

section(VisTab, "ESP")
toggle(VisTab, "esp_enabled", "Enable ESP (master switch)", false, bind(S.Visual, "Enabled"))
toggle(VisTab, "esp_boxes", "Boxes", S.Visual.Boxes, bind(S.Visual, "Boxes"))
dropdown(VisTab, "esp_boxstyle", "Box Style (Drawing mode)", { "Corner", "Full" }, S.Visual.BoxStyle,
    bind(S.Visual, "BoxStyle"))
toggle(VisTab, "esp_boxfill", "Box Fill (Drawing mode)", S.Visual.BoxFill, bind(S.Visual, "BoxFill"))
toggle(VisTab, "esp_skeleton", "Skeleton (Drawing mode)", S.Visual.Skeleton, bind(S.Visual, "Skeleton"))
toggle(VisTab, "esp_headdot", "Head Dot (Drawing mode)", S.Visual.HeadDot, bind(S.Visual, "HeadDot"))
toggle(VisTab, "esp_helditem", "Held Item Name", S.Visual.HeldItem, bind(S.Visual, "HeldItem"))
dropdown(VisTab, "esp_tracerorigin", "Tracer Origin", { "Bottom", "Center", "Top" }, S.Visual.TracerOrigin,
    bind(S.Visual, "TracerOrigin"))
toggle(VisTab, "esp_names", "Names", S.Visual.Names, bind(S.Visual, "Names"))
toggle(VisTab, "esp_health", "Health", S.Visual.Health, bind(S.Visual, "Health"))
toggle(VisTab, "esp_distance", "Distance", S.Visual.Distance, bind(S.Visual, "Distance"))
toggle(VisTab, "esp_tracers", "Tracers (Drawing API only)", S.Visual.Tracers, bind(S.Visual, "Tracers"))
toggle(VisTab, "esp_chams", "Chams (Highlight)", S.Visual.Chams, bind(S.Visual, "Chams"))
toggle(VisTab, "esp_team", "Team Check (hide teammates)", S.Visual.TeamCheck, bind(S.Visual, "TeamCheck"))
toggle(VisTab, "esp_teamcolor", "Use Team Color", S.Visual.UseTeamColor, bind(S.Visual, "UseTeamColor"))
colorpicker(VisTab, "esp_color", "ESP Color", S.Visual.Color, bind(S.Visual, "Color"))
slider(VisTab, "esp_dist", "Max Distance (studs)", 100, 5000, S.Visual.MaxDistance, bind(S.Visual, "MaxDistance"))

section(VisTab, "Troubleshooting")
toggle(VisTab, "esp_forcegui", "Force GUI ESP (if Drawing ESP is invisible/broken)", S.Visual.ForceGui,
    bind(S.Visual, "ForceGui"))
slider(VisTab, "esp_yoff", "Drawing Y Offset (if boxes are shifted)", -100, 100, S.Visual.YOffset,
    bind(S.Visual, "YOffset"))

-- Misc tab --------------------------------------------------------------------
local MiscTab = makeTab("Misc", "wrench")

section(MiscTab, "Movement (capped while Safe Mode is ON)")
toggle(MiscTab, "misc_ws", "Speed Hack", false, setWalkSpeed)
dropdown(MiscTab, "misc_wsmethod", "Speed Method (try CFrame if WalkSpeed gets reset by the game)",
    { "WalkSpeed", "CFrame" }, S.Misc.SpeedMethod, setSpeedMethod)
slider(MiscTab, "misc_wsval", "Speed Value (Safe Mode caps at 24)", 16, 200, S.Misc.WalkSpeedValue,
    bind(S.Misc, "WalkSpeedValue"))
toggle(MiscTab, "misc_jp", "JumpPower", false, setJumpPower)
slider(MiscTab, "misc_jpval", "JumpPower Value", 50, 300, S.Misc.JumpPowerValue, bind(S.Misc, "JumpPowerValue"))
riskyToggle(MiscTab, "misc_infjump", "Infinite Jump", S.Misc, "InfiniteJump")
riskyToggle(MiscTab, "misc_noclip", "Noclip", S.Misc, "Noclip")

section(MiscTab, "Camera / Utility")
toggle(MiscTab, "misc_fov", "Camera FOV", false, setCameraFOV)
slider(MiscTab, "misc_fovval", "Camera FOV Value", 40, 120, S.Misc.FOVValue, bind(S.Misc, "FOVValue"))
toggle(MiscTab, "misc_afk", "Anti-AFK", S.Misc.AntiAFK, bind(S.Misc, "AntiAFK"))

section(MiscTab, "Vehicle")
toggle(MiscTab, "misc_rainbow", "Rainbow Car Color (client-side, sit in a car)", false, function(v)
    S.Misc.RainbowCar = v
    if not v then carRestore() end
end)
slider(MiscTab, "misc_rainbowspeed", "Rainbow Speed", 1, 50, S.Misc.RainbowSpeed, bind(S.Misc, "RainbowSpeed"))
toggle(MiscTab, "misc_rainbowall", "Also paint glass / wheels / lights", S.Misc.RainbowAll, function(v)
    S.Misc.RainbowAll = v
    carRestore() -- rebuild the part list on the next tick
end)

-- Settings tab ----------------------------------------------------------------
local SetTab = makeTab("Settings", "settings")

section(SetTab, "Safe Mode (reduces obvious signals, no ban guarantee)")
toggle(SetTab, "safe_mode",
    "Safe Mode (caps aim/speed values; blocks Noclip, Inf Jump, Rapid Fire, Inf Ammo)",
    S.Safe.Enabled, bind(S.Safe, "Enabled"))

section(SetTab, "Interface")
local MenuKeys = { "RightShift", "RightControl", "Insert", "Delete", "End", "H", "K" }
local function applyToggleKey(name)
    local code = Enum.KeyCode[name]
    if code then pcall(function() Window:SetToggleKey(code) end) end
end
applyToggleKey("RightShift")
dropdown(SetTab, "menu_key", "Menu Toggle Key (PC only)", MenuKeys, "RightShift", applyToggleKey)

local themeNames = {}
pcall(function()
    for name in pairs(WindUI:GetThemes()) do table.insert(themeNames, name) end
end)
table.sort(themeNames)
if #themeNames == 0 then themeNames = { "Dark", "Light" } end
dropdown(SetTab, "menu_theme", "Theme", themeNames, "Dark", function(name)
    pcall(function() WindUI:SetTheme(name) end)
end)

section(SetTab, "Config")
button(SetTab, "Save Config", function()
    local ok = Config and pcall(function() Config:Save() end)
    notify(ok and "Config saved." or "Config manager unavailable in this WindUI build.")
end)
button(SetTab, "Load Config", function()
    local ok = Config and pcall(function() Config:Load() end)
    notify(ok and "Config loaded." or "Config not found or config manager unavailable.")
end)

section(SetTab, "Diagnostics")
button(SetTab, "Run self test (prints + copies)", function()
    local text = table.concat(selfTestLines(), "\n")
    print(text)
    if type(setclipboard) == "function" then pcall(setclipboard, text) end
    notify("Self test printed to console" .. (type(setclipboard) == "function" and " and copied." or "."), 5)
end)

section(SetTab, "Script")
button(SetTab, "Unload Angelhub", Unload)

pcall(function() Window:SelectTab(1) end)

if #uiErrors > 0 then
    local report = table.concat(uiErrors, "\n")
    print("[Angelhub] " .. #uiErrors .. " UI element(s) failed to build:\n" .. report)
    if type(setclipboard) == "function" then pcall(setclipboard, report) end
    notify(string.format("%d menu element(s) failed to build (WindUI API mismatch). Details printed%s.", #uiErrors,
        type(setclipboard) == "function" and " and copied" or ""), 10)
end

notify("Angelhub loaded" .. (IS_MOBILE and " (mobile mode)." or "."))
notify("Safe Mode is ON: it caps values and blocks Noclip, Inf Jump, Rapid Fire, Inf Ammo. Toggle in Settings.", 8)
if IS_MOBILE then
    notify("Mobile: aim point is the screen center. Aim Mode 'Auto' needs no button.", 7)
end
if not HAS_DRAWING then
    notify("No Drawing API: using GUI fallbacks (no tracers, no health bar).", 7)
end
if not HAS_HOOK then
    notify("hookmetamethod/getnamecallmethod missing: Silent Aim and Remote Finder are unavailable.", 7)
end
