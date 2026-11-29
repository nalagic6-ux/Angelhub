--[[
    Angelhub - Emergency Hamburg (Roblox) - PC + Mobile (Delta / Arceus X Neo style executors)
    UI library: WindUI (Footagesus)
    Tabs: Aimbot (+ Silent Aim), Visual, Misc, Settings

    STATUS: written without access to the game or an executor. Untested.

    Aimbot has NO on-screen button. Aim modes:
      Auto           - aims whenever a valid target is inside the FOV circle (default on mobile)
      While Touching - aims only while a finger is on the game view (camera drag / fire touch)
      Key (PC)       - hold a key (default on PC)

    Silent Aim redirects Mouse.Hit/Target/UnitRay, Camera ray helpers, Workspace rays, and (optionally)
    one RemoteEvent/RemoteFunction you pick from the built-in remote logger. The game's real hit
    path is unknown, so the logger exists to find it. Hooks are installed lazily on first use.
]]

local env = (getgenv and getgenv()) or _G
if env.Angelhub then
    warn("[Angelhub] Already loaded. Use Settings > Unload, then execute again.")
    return
end

--------------------------------------------------------------------------------
-- Services
--------------------------------------------------------------------------------
local Players          = game:GetService("Players")
local RunService       = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace        = game:GetService("Workspace")
local CoreGui          = game:GetService("CoreGui")
local VirtualUser      = game:GetService("VirtualUser")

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
    Aimbot = {
        Enabled = false,
        Mode = IS_MOBILE and "Auto" or "Key (PC)",
        Key = "Right Mouse",
        Part = "Head",
        Strength = 35,       -- 1..100, share of the remaining angle closed per 1/60 s
        Prediction = 0,      -- milliseconds of target velocity added to the aim point
        Sticky = true,       -- keep the current target until it leaves 1.4x FOV / dies / is hidden
        FOV = 120, ShowFOV = true, FOVColor = Color3.fromRGB(255, 255, 255),
        TeamCheck = false, WallCheck = true, MaxDistance = 500,
    },
    Silent = {
        Enabled = false, Part = "Head", HitChance = 100, Prediction = 0,
        FOV = 150, ShowFOV = true, FOVColor = Color3.fromRGB(255, 80, 80),
        TeamCheck = false, WallCheck = true, MaxDistance = 500,
        MinRayLength = 20,   -- studs; shorter Workspace rays are left alone (UNCALIBRATED)
        LogRemotes = false,
        RemoteRedirect = false,
        RemoteArgIndex = 0,  -- 0 = every Vector3/CFrame argument, N = only argument N (also handles Instances)
    },
    Visual = {
        Enabled = false, Boxes = true, Names = true, Health = true, Distance = true,
        Tracers = false, Chams = false, TeamCheck = false, UseTeamColor = false,
        MaxDistance = 1500, Color = Color3.fromRGB(255, 60, 60),
        ForceGui = false,    -- use BillboardGui/SelectionBox even if Drawing exists
        YOffset = 0,         -- pixel shift for Drawing objects if they render offset on your executor
    },
    Misc = {
        WalkSpeed = false, WalkSpeedValue = 24,
        JumpPower = false, JumpPowerValue = 60,
        InfiniteJump = false, Noclip = false,
        FOV = false, FOVValue = 90,
        AntiAFK = true,
    },
}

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

local function getClosestTarget(point, cfg)
    local best, bestPlr, bestDist = nil, nil, cfg.FOV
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
local function acquire(state, point, cfg, sticky)
    if sticky and state.Player then
        local part = partOf(state.Player, cfg.Part, cfg.TeamCheck)
        if part and checkPart(part, point, cfg.FOV * 1.4, cfg.WallCheck, cfg.MaxDistance) then
            return part
        end
        state.Player = nil
    end
    local part, plr = getClosestTarget(point, cfg)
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
Overlay.Name = "AngelhubOverlay"
Overlay.ResetOnSpawn = false
Overlay.IgnoreGuiInset = true -- so offsets match viewport coordinates
Overlay.DisplayOrder = 100
Overlay.Parent = GuiParent

local function newFOVCircle()
    if HAS_DRAWING then
        local c = Drawing.new("Circle")
        c.Thickness = 1
        c.NumSides = 64
        c.Filled = false
        c.Visible = false
        return {
            Update = function(visible, pos, radius, color)
                c.Visible = visible
                c.Position = pos + Vector2.new(0, S.Visual.YOffset)
                c.Radius = radius
                c.Color = color
            end,
            Remove = function() pcall(function() c:Remove() end) end,
        }
    end

    local f = Instance.new("Frame")
    f.AnchorPoint = Vector2.new(0.5, 0.5)
    f.BackgroundTransparency = 1
    f.BorderSizePixel = 0
    f.Visible = false
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = f
    local stroke = Instance.new("UIStroke")
    stroke.Thickness = 1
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
    if processed then return end
    if input.UserInputType == Enum.UserInputType.Touch and not activeTouches[input] then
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
    local chance = S.Silent.HitChance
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

local function newESP()
    local box = Drawing.new("Square")
    box.Thickness = 1
    box.Filled = false

    local name = Drawing.new("Text")
    name.Size = 13
    name.Center = true
    name.Outline = true

    local info = Drawing.new("Text")
    info.Size = 12
    info.Center = true
    info.Outline = true

    local health = Drawing.new("Line")
    health.Thickness = 2

    local tracer = Drawing.new("Line")
    tracer.Thickness = 1

    local o = { Box = box, Name = name, Info = info, Health = health, Tracer = tracer }
    for _, d in pairs(o) do d.Visible = false end
    return o
end

local function hideESP(o)
    for _, d in pairs(o) do d.Visible = false end
end

local function removeESP(o)
    for _, d in pairs(o) do pcall(function() d:Remove() end) end
end

local function newFallback()
    local gui = Instance.new("BillboardGui")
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

    o.Box.Size = Vector2.new(width, height)
    o.Box.Position = Vector2.new(x, y) + off
    o.Box.Color = color
    o.Box.Visible = V.Boxes

    o.Name.Text = plr.DisplayName
    o.Name.Position = Vector2.new(top.X, y - 16) + off
    o.Name.Color = color
    o.Name.Visible = V.Names

    o.Info.Text = string.format("%d studs", math.floor(dist))
    o.Info.Position = Vector2.new(top.X, y + height + 2) + off
    o.Info.Color = color
    o.Info.Visible = V.Distance

    local frac = math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
    o.Health.From = Vector2.new(x - 4, y + height) + off
    o.Health.To = Vector2.new(x - 4, y + height - height * frac) + off
    o.Health.Color = Color3.fromRGB(255, 0, 0):Lerp(Color3.fromRGB(0, 255, 0), frac)
    o.Health.Visible = V.Health

    o.Tracer.From = Vector2.new(viewport.X / 2, viewport.Y) + off
    o.Tracer.To = Vector2.new(bottom.X, bottom.Y) + off
    o.Tracer.Color = color
    o.Tracer.Visible = V.Tracers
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

track(Players.PlayerRemoving:Connect(function(plr)
    local o = ESPObjects[plr]
    if o then removeESP(o) ESPObjects[plr] = nil end
    local f = Fallback[plr]
    if f then removeFallback(f) Fallback[plr] = nil end
    local h = Chams[plr]
    if h then pcall(function() h:Destroy() end) Chams[plr] = nil end
end))

--------------------------------------------------------------------------------
-- Frame steps
--------------------------------------------------------------------------------
local aimState = { Player = nil }
local silentState = { Player = nil }

local function stepCircles(point)
    local A, Si = S.Aimbot, S.Silent
    AimCircle.Update(A.Enabled and A.ShowFOV, point, A.FOV, A.FOVColor)
    SilentCircle.Update(Si.Enabled and Si.ShowFOV, point, Si.FOV, Si.FOVColor)
end

local function stepAimbot(point, dt)
    local A = S.Aimbot
    if not (A.Enabled and isAiming()) then
        aimState.Player = nil
        return
    end
    local part = acquire(aimState, point, A, A.Sticky)
    if not part then return end
    local goal = CFrame.lookAt(Camera.CFrame.Position, predicted(part, A.Prediction))
    local s = math.clamp(A.Strength / 100, 0.01, 1)
    local alpha = 1 - (1 - s) ^ (dt * 60) -- frame-rate independent smoothing
    Camera.CFrame = Camera.CFrame:Lerp(goal, math.clamp(alpha, 0, 1))
end

local function stepSilent(point)
    local Si = S.Silent
    if Si.Enabled and HOOKS_OK then
        SilentTarget = acquire(silentState, point, Si, true)
        SilentPos = SilentTarget and predicted(SilentTarget, Si.Prediction) or nil
    else
        SilentTarget, SilentPos = nil, nil
        silentState.Player = nil
    end
end

local RENDER_NAME = "Angelhub_Main"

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

track(RunService.Heartbeat:Connect(function()
    if Unloaded then return end
    local M = S.Misc
    local hum = getHumanoid()
    if hum then
        if M.WalkSpeed then hum.WalkSpeed = M.WalkSpeedValue end
        if M.JumpPower then
            hum.UseJumpPower = true
            hum.JumpPower = M.JumpPowerValue
        end
    end
end))

track(RunService.Stepped:Connect(function()
    if Unloaded or not S.Misc.Noclip then return end
    local char = LocalPlayer.Character
    if not char then return end
    for _, p in ipairs(char:GetDescendants()) do
        if p:IsA("BasePart") and p.CanCollide then p.CanCollide = false end
    end
end))

track(UserInputService.JumpRequest:Connect(function()
    if Unloaded or not S.Misc.InfiniteJump then return end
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
    SilentTarget, SilentPos, RedirectRemote = nil, nil, nil
    releaseAim()

    pcall(RunService.UnbindFromRenderStep, RunService, RENDER_NAME)
    for _, c in ipairs(Connections) do pcall(function() c:Disconnect() end) end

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
-- WindUI
--------------------------------------------------------------------------------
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
        warn("[Angelhub] Could not load WindUI: " .. tostring(lastErr))
        Unload()
        return
    end
end

notify = function(content, duration)
    pcall(function()
        WindUI:Notify({ Title = "Angelhub", Content = content, Duration = duration or 4 })
    end)
end

Window = WindUI:CreateWindow({
    Title = "Angelhub",
    Icon = "crosshair",
    Author = "Emergency Hamburg",
    Folder = "Angelhub",
    Size = IS_MOBILE and UDim2.fromOffset(480, 320) or UDim2.fromOffset(580, 460),
    Theme = "Dark",
})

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

local function toggle(tab, flag, title, default, setter)
    local el = tab:Toggle({
        Title = title, Value = default, Default = default,
        Callback = function(v) setter(v) end,
    })
    register(flag, el)
    return el
end

local function slider(tab, flag, title, min, max, default, setter)
    local el = tab:Slider({
        Title = title, Step = 1,
        Value = { Min = min, Max = max, Default = default },
        Callback = function(v)
            v = tonumber(v)
            if v then setter(v) end
        end,
    })
    register(flag, el)
    return el
end

local function dropdown(tab, flag, title, values, default, setter)
    local el = tab:Dropdown({
        Title = title, Values = values, Value = default,
        Callback = function(v)
            if type(v) == "table" then v = v[1] end
            if v ~= nil then setter(v) end
        end,
    })
    register(flag, el)
    return el
end

local function colorpicker(tab, flag, title, default, setter)
    local el = tab:Colorpicker({
        Title = title, Default = default,
        Callback = function(c) setter(c) end,
    })
    register(flag, el)
    return el
end

local function button(tab, title, callback)
    tab:Button({ Title = title, Callback = callback })
end

local PartList = { "Head", "Torso", "HumanoidRootPart" }

-- Aimbot tab ------------------------------------------------------------------
local AimTab = Window:Tab({ Title = "Aimbot", Icon = "crosshair" })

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
slider(AimTab, "aim_pred", "Prediction (ms)", 0, 300, S.Aimbot.Prediction, bind(S.Aimbot, "Prediction"))
toggle(AimTab, "aim_sticky", "Sticky Target", S.Aimbot.Sticky, bind(S.Aimbot, "Sticky"))
slider(AimTab, "aim_fov", "FOV (pixels)", 10, 600, S.Aimbot.FOV, bind(S.Aimbot, "FOV"))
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

-- Visual tab ------------------------------------------------------------------
local VisTab = Window:Tab({ Title = "Visual", Icon = "eye" })

section(VisTab, "ESP")
toggle(VisTab, "esp_enabled", "Enable ESP (master switch)", false, bind(S.Visual, "Enabled"))
toggle(VisTab, "esp_boxes", "Boxes", S.Visual.Boxes, bind(S.Visual, "Boxes"))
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
local MiscTab = Window:Tab({ Title = "Misc", Icon = "wrench" })

section(MiscTab, "Movement")
toggle(MiscTab, "misc_ws", "WalkSpeed", false, setWalkSpeed)
slider(MiscTab, "misc_wsval", "WalkSpeed Value", 16, 200, S.Misc.WalkSpeedValue, bind(S.Misc, "WalkSpeedValue"))
toggle(MiscTab, "misc_jp", "JumpPower", false, setJumpPower)
slider(MiscTab, "misc_jpval", "JumpPower Value", 50, 300, S.Misc.JumpPowerValue, bind(S.Misc, "JumpPowerValue"))
toggle(MiscTab, "misc_infjump", "Infinite Jump", false, bind(S.Misc, "InfiniteJump"))
toggle(MiscTab, "misc_noclip", "Noclip", false, bind(S.Misc, "Noclip"))

section(MiscTab, "Camera / Utility")
toggle(MiscTab, "misc_fov", "Camera FOV", false, setCameraFOV)
slider(MiscTab, "misc_fovval", "Camera FOV Value", 40, 120, S.Misc.FOVValue, bind(S.Misc, "FOVValue"))
toggle(MiscTab, "misc_afk", "Anti-AFK", S.Misc.AntiAFK, bind(S.Misc, "AntiAFK"))

-- Settings tab ----------------------------------------------------------------
local SetTab = Window:Tab({ Title = "Settings", Icon = "settings" })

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

section(SetTab, "Script")
button(SetTab, "Unload Angelhub", Unload)

pcall(function() Window:SelectTab(1) end)

notify("Angelhub loaded" .. (IS_MOBILE and " (mobile mode)." or "."))
if IS_MOBILE then
    notify("Mobile: aim point is the screen center. Aim Mode 'Auto' needs no button.", 7)
end
if not HAS_DRAWING then
    notify("No Drawing API: using GUI fallbacks (no tracers, no health bar).", 7)
end
if not HAS_HOOK then
    notify("hookmetamethod/getnamecallmethod missing: Silent Aim and Remote Finder are unavailable.", 7)
end
