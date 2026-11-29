--[[
    Angelhub - Emergency Hamburg (Roblox) - PC + Mobile (Arceus X Neo) build
    UI library: WindUI (Footagesus)
    Tabs: Aimbot (with Silent Aim), Visual, Misc, Settings

    STATUS: written without access to the game or an executor. Untested.

    Mobile changes:
      * No mouse: aim reference point is the screen center, aim is triggered by an on-screen AIM button
        (Hold or Toggle) or by "Always Aim".
      * FOV circles fall back to UI frames when the executor has no Drawing API.
      * ESP falls back to BillboardGui text + SelectionBox boxes + Highlight chams when there is no
        Drawing API (no tracers or health bar in that mode).
      * GUIs are parented to gethui()/CoreGui, or PlayerGui if neither is writable.
      * Silent Aim still needs hookmetamethod + newcclosure + checkcaller + getnamecallmethod.
        If the executor lacks them, the toggle is refused with a notification.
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

local HAS_HOOK = type(hookmetamethod) == "function"
    and type(newcclosure) == "function"
    and type(checkcaller) == "function"
    and type(getnamecallmethod) == "function"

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

-- Silent aim only redirects rays at least this long (studs). Heuristic: gun rays are long,
-- ground/ledge checks made by game scripts are short. UNCALIBRATED for Emergency Hamburg.
local MIN_SILENT_RAY_LENGTH = 50

--------------------------------------------------------------------------------
-- Settings (single source of truth for every feature)
--------------------------------------------------------------------------------
local S = {
    Aimbot = {
        Enabled = false, Key = "Right Mouse", Part = "Head", AlwaysOn = false,
        Strength = 35,          -- 1..100, share of the angle closed per frame
        FOV = 120, ShowFOV = true, FOVColor = Color3.fromRGB(255, 255, 255),
        TeamCheck = true, WallCheck = true, MaxDistance = 500,
    },
    Silent = {
        Enabled = false, Part = "Head", HitChance = 100,
        FOV = 150, ShowFOV = true, FOVColor = Color3.fromRGB(255, 80, 80),
        TeamCheck = true, WallCheck = true, MaxDistance = 500,
    },
    Visual = {
        Enabled = false, Boxes = true, Names = true, Health = true, Distance = true,
        Tracers = false, Chams = false, TeamCheck = true, UseTeamColor = false,
        MaxDistance = 1000, Color = Color3.fromRGB(255, 60, 60),
    },
    Misc = {
        WalkSpeed = false, WalkSpeedValue = 24,
        JumpPower = false, JumpPowerValue = 60,
        InfiniteJump = false, Noclip = false,
        FOV = false, FOVValue = 90,
        AntiAFK = true,
    },
    Mobile = {
        AimButton = IS_MOBILE, Mode = "Hold", -- "Hold" or "Toggle"
        X = 85, Y = 50,                       -- button position, percent of screen
        Size = 72,                            -- pixels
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
-- Lifetime bookkeeping
--------------------------------------------------------------------------------
local Connections = {}
local Unloaded = false
local Window -- WindUI window, assigned below

local function track(conn)
    table.insert(Connections, conn)
    return conn
end

--------------------------------------------------------------------------------
-- Helpers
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

local function isVisible(part)
    local origin = Camera.CFrame.Position
    local ignore = { Camera }
    if LocalPlayer.Character then table.insert(ignore, LocalPlayer.Character) end
    rayParams.FilterDescendantsInstances = ignore
    local result = Workspace:Raycast(origin, part.Position - origin, rayParams)
    return result == nil or result.Instance:IsDescendantOf(part.Parent)
end

-- Returns the target BasePart closest to `point` inside `fov` pixels, or nil.
local function getClosestTarget(point, fov, partName, wallCheck, teamCheck, maxDistance)
    local best, bestDist = nil, fov
    local camPos = Camera.CFrame.Position
    for _, plr in ipairs(Players:GetPlayers()) do
        if isEnemy(plr, teamCheck) then
            local char = plr.Character
            local alive = isAlive(char)
            local part = alive and getPart(char, partName)
            if part and part:IsA("BasePart") then
                local sp, onScreen = Camera:WorldToViewportPoint(part.Position)
                if onScreen then
                    local d = (Vector2.new(sp.X, sp.Y) - point).Magnitude
                    if d < bestDist
                        and (part.Position - camPos).Magnitude <= maxDistance
                        and (not wallCheck or isVisible(part)) then
                        best, bestDist = part, d
                    end
                end
            end
        end
    end
    return best
end

--------------------------------------------------------------------------------
-- Overlay ScreenGui (FOV circle fallback + mobile AIM button)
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
                c.Position = pos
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
-- Aim input state: keyboard/mouse key, on-screen button, latch, always-on
--------------------------------------------------------------------------------
local aimHeld = false       -- PC key held
local buttonHeld = false    -- on-screen button held (Hold mode)
local aimLatched = false    -- on-screen button toggled on (Toggle mode)
local buttonInput = nil     -- the input object that is holding the button

local function isAiming()
    return aimHeld or buttonHeld or aimLatched or S.Aimbot.AlwaysOn
end

local function releaseAim()
    aimHeld, buttonHeld, aimLatched, buttonInput = false, false, false, nil
end

local function matchesAimKey(input)
    local key = AimKeys[S.Aimbot.Key]
    return key ~= nil and (input.UserInputType == key or input.KeyCode == key)
end

track(UserInputService.InputBegan:Connect(function(input, processed)
    if not processed and matchesAimKey(input) then aimHeld = true end
end))
track(UserInputService.InputEnded:Connect(function(input)
    if matchesAimKey(input) then aimHeld = false end
    if buttonInput ~= nil and input == buttonInput then
        buttonHeld = false
        buttonInput = nil
    end
end))
track(UserInputService.WindowFocusReleased:Connect(function()
    aimHeld, buttonHeld, buttonInput = false, false, nil
end))

local AimButton = Instance.new("TextButton")
AimButton.Name = "AimButton"
AimButton.AnchorPoint = Vector2.new(0.5, 0.5)
AimButton.AutoButtonColor = false
AimButton.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
AimButton.BackgroundTransparency = 0.25
AimButton.Font = Enum.Font.GothamBold
AimButton.Text = "AIM"
AimButton.TextSize = 18
AimButton.TextColor3 = Color3.fromRGB(255, 255, 255)
AimButton.Visible = false
do
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = AimButton
    local stroke = Instance.new("UIStroke")
    stroke.Thickness = 2
    stroke.Color = Color3.fromRGB(255, 255, 255)
    stroke.Parent = AimButton
end
AimButton.Parent = Overlay

track(AimButton.InputBegan:Connect(function(input)
    local t = input.UserInputType
    if t ~= Enum.UserInputType.Touch and t ~= Enum.UserInputType.MouseButton1 then return end
    if S.Mobile.Mode == "Toggle" then
        aimLatched = not aimLatched
    else
        buttonHeld = true
        buttonInput = input
    end
end))

local function updateAimButton()
    local M = S.Mobile
    AimButton.Visible = M.AimButton and S.Aimbot.Enabled
    AimButton.Position = UDim2.fromScale(M.X / 100, M.Y / 100)
    AimButton.Size = UDim2.fromOffset(M.Size, M.Size)
    local active = buttonHeld or aimLatched
    AimButton.BackgroundColor3 = active and Color3.fromRGB(200, 40, 40) or Color3.fromRGB(30, 30, 30)
end

--------------------------------------------------------------------------------
-- Silent aim (metamethod hooks, gated by S.Silent.Enabled and SilentTarget)
--------------------------------------------------------------------------------
local SilentTarget = nil
local HOOKS_OK = false
local oldIndex, oldNamecall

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

if HAS_HOOK then
    local ok, err = pcall(function()
        oldIndex = hookmetamethod(game, "__index", newcclosure(function(self, key)
            if SilentTarget and S.Silent.Enabled and self == Mouse
                and (key == "Hit" or key == "Target" or key == "UnitRay")
                and not checkcaller() and silentRoll() then
                if key == "Hit" then return SilentTarget.CFrame end
                if key == "Target" then return SilentTarget end
                local origin = Camera.CFrame.Position
                local delta = SilentTarget.Position - origin
                if delta.Magnitude > 0 then return Ray.new(origin, delta.Unit) end
            end
            return oldIndex(self, key)
        end))

        oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
            local method = getnamecallmethod()

            -- Camera ray helpers (common on mobile: gun scripts aim from the screen center)
            if SilentTarget and S.Silent.Enabled and self == Camera
                and (method == "ViewportPointToRay" or method == "ScreenPointToRay")
                and not checkcaller() and silentRoll() then
                local r = oldNamecall(self, ...)
                local delta = SilentTarget.Position - r.Origin
                if delta.Magnitude > 0 then
                    return Ray.new(r.Origin, delta.Unit * r.Direction.Magnitude)
                end
                return r
            end

            if SilentTarget and S.Silent.Enabled and self == Workspace and RayMethods[method]
                and not checkcaller() then
                local args = table.pack(...)
                local first = args[1]
                local changed = false
                if method == "Raycast" then
                    local dir = args[2]
                    if typeof(first) == "Vector3" and typeof(dir) == "Vector3"
                        and dir.Magnitude >= MIN_SILENT_RAY_LENGTH and silentRoll() then
                        local delta = SilentTarget.Position - first
                        if delta.Magnitude > 0 then
                            args[2] = delta.Unit * dir.Magnitude
                            changed = true
                        end
                    end
                elseif typeof(first) == "Ray" and first.Direction.Magnitude >= MIN_SILENT_RAY_LENGTH
                    and silentRoll() then
                    local delta = SilentTarget.Position - first.Origin
                    if delta.Magnitude > 0 then
                        args[1] = Ray.new(first.Origin, delta.Unit * first.Direction.Magnitude)
                        changed = true
                    end
                end
                if changed then
                    return oldNamecall(self, table.unpack(args, 1, args.n))
                end
            end
            return oldNamecall(self, ...)
        end))
    end)

    if ok then
        HOOKS_OK = true
    else
        warn("[Angelhub] Silent aim hooks failed: " .. tostring(err))
        -- roll back a half-installed hook set
        if oldIndex then pcall(hookmetamethod, game, "__index", oldIndex) end
        if oldNamecall then pcall(hookmetamethod, game, "__namecall", oldNamecall) end
    end
end

--------------------------------------------------------------------------------
-- ESP: Drawing path, GUI-instance fallback path, and chams (Highlight)
--------------------------------------------------------------------------------
local ESPObjects = {}   -- Drawing objects per player
local Fallback = {}     -- BillboardGui/SelectionBox per player (no-Drawing mode)
local Chams = {}        -- Highlight per player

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
    o.Box.Position = Vector2.new(x, y)
    o.Box.Color = color
    o.Box.Visible = V.Boxes

    o.Name.Text = plr.DisplayName
    o.Name.Position = Vector2.new(top.X, y - 16)
    o.Name.Color = color
    o.Name.Visible = V.Names

    o.Info.Text = string.format("%d studs", math.floor(dist))
    o.Info.Position = Vector2.new(top.X, y + height + 2)
    o.Info.Color = color
    o.Info.Visible = V.Distance

    local frac = math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
    o.Health.From = Vector2.new(x - 4, y + height)
    o.Health.To = Vector2.new(x - 4, y + height - height * frac)
    o.Health.Color = Color3.fromRGB(255, 0, 0):Lerp(Color3.fromRGB(0, 255, 0), frac)
    o.Health.Visible = V.Health

    o.Tracer.From = Vector2.new(viewport.X / 2, viewport.Y)
    o.Tracer.To = Vector2.new(bottom.X, bottom.Y)
    o.Tracer.Color = color
    o.Tracer.Visible = V.Tracers
end

local function updateFallback(plr, char, hum, head, dist, color)
    local f = Fallback[plr]
    if not char then
        if f then
            f.Gui.Enabled = false
            f.Box.Adornee = nil
        end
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

            -- labels / boxes
            if HAS_DRAWING then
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
-- Main frame function (runs just after the default camera update)
--------------------------------------------------------------------------------
local RENDER_NAME = "Angelhub_Main"

local function onFrame()
    if Unloaded then return end
    Camera = Workspace.CurrentCamera
    if not Camera then return end

    local point = getAimPoint()
    local A, Si, M = S.Aimbot, S.Silent, S.Misc

    AimCircle.Update(A.Enabled and A.ShowFOV, point, A.FOV, A.FOVColor)
    SilentCircle.Update(Si.Enabled and Si.ShowFOV, point, Si.FOV, Si.FOVColor)
    updateAimButton()

    -- Aimbot: smooth camera rotation toward the target while aiming is active
    if A.Enabled and isAiming() then
        local part = getClosestTarget(point, A.FOV, A.Part, A.WallCheck, A.TeamCheck, A.MaxDistance)
        if part then
            local goal = CFrame.lookAt(Camera.CFrame.Position, part.Position)
            Camera.CFrame = Camera.CFrame:Lerp(goal, math.clamp(A.Strength / 100, 0.01, 1))
        end
    end

    -- Silent aim target selection (consumed by the hooks)
    if Si.Enabled and HOOKS_OK then
        SilentTarget = getClosestTarget(point, Si.FOV, Si.Part, Si.WallCheck, Si.TeamCheck, Si.MaxDistance)
    else
        SilentTarget = nil
    end

    if M.FOV then Camera.FieldOfView = M.FOVValue end

    updateVisuals()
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
    S.Silent.Enabled = false -- hooks stay installed but become pass-through
    SilentTarget = nil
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

--------------------------------------------------------------------------------
-- WindUI
--------------------------------------------------------------------------------
local okUI, WindUI = pcall(function()
    return loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()
end)
if not okUI or type(WindUI) ~= "table" then
    warn("[Angelhub] Could not load WindUI: " .. tostring(WindUI))
    Unload()
    return
end

local function notify(content, duration)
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
    if not v then releaseAim() end
end)
toggle(AimTab, "aim_always", "Always Aim (no key / button needed)", false, bind(S.Aimbot, "AlwaysOn"))
dropdown(AimTab, "aim_key", "Aim Key (PC only, hold)",
    { "Right Mouse", "Left Mouse", "Q", "E", "Left Shift", "Left Alt" },
    S.Aimbot.Key, function(v) S.Aimbot.Key = v aimHeld = false end)
dropdown(AimTab, "aim_part", "Target Part", PartList, S.Aimbot.Part, bind(S.Aimbot, "Part"))
slider(AimTab, "aim_strength", "Strength (higher = snappier)", 1, 100, S.Aimbot.Strength, bind(S.Aimbot, "Strength"))
slider(AimTab, "aim_fov", "FOV (pixels)", 10, 600, S.Aimbot.FOV, bind(S.Aimbot, "FOV"))
toggle(AimTab, "aim_showfov", "Show FOV Circle", S.Aimbot.ShowFOV, bind(S.Aimbot, "ShowFOV"))
colorpicker(AimTab, "aim_fovcolor", "FOV Circle Color", S.Aimbot.FOVColor, bind(S.Aimbot, "FOVColor"))
toggle(AimTab, "aim_team", "Team Check", S.Aimbot.TeamCheck, bind(S.Aimbot, "TeamCheck"))
toggle(AimTab, "aim_wall", "Wall Check", S.Aimbot.WallCheck, bind(S.Aimbot, "WallCheck"))
slider(AimTab, "aim_dist", "Max Distance (studs)", 50, 2000, S.Aimbot.MaxDistance, bind(S.Aimbot, "MaxDistance"))

section(AimTab, "Mobile AIM Button")
toggle(AimTab, "mob_button", "Show AIM Button (when Aimbot is on)", S.Mobile.AimButton, function(v)
    S.Mobile.AimButton = v
    if not v then buttonHeld, aimLatched, buttonInput = false, false, nil end
end)
dropdown(AimTab, "mob_mode", "Button Mode", { "Hold", "Toggle" }, S.Mobile.Mode, function(v)
    S.Mobile.Mode = v
    buttonHeld, aimLatched, buttonInput = false, false, nil
end)
slider(AimTab, "mob_x", "Button X (% of screen)", 5, 95, S.Mobile.X, bind(S.Mobile, "X"))
slider(AimTab, "mob_y", "Button Y (% of screen)", 5, 95, S.Mobile.Y, bind(S.Mobile, "Y"))
slider(AimTab, "mob_size", "Button Size (px)", 40, 140, S.Mobile.Size, bind(S.Mobile, "Size"))

section(AimTab, "Silent Aim")
toggle(AimTab, "silent_enabled", "Enable Silent Aim", false, function(v)
    if v and not HOOKS_OK then
        S.Silent.Enabled = false
        notify("Silent Aim is unavailable: executor has no usable hookmetamethod/newcclosure/checkcaller.", 6)
        return
    end
    S.Silent.Enabled = v
end)
dropdown(AimTab, "silent_part", "Target Part", PartList, S.Silent.Part, bind(S.Silent, "Part"))
slider(AimTab, "silent_hit", "Hit Chance (%)", 1, 100, S.Silent.HitChance, bind(S.Silent, "HitChance"))
slider(AimTab, "silent_fov", "FOV (pixels)", 10, 600, S.Silent.FOV, bind(S.Silent, "FOV"))
toggle(AimTab, "silent_showfov", "Show FOV Circle", S.Silent.ShowFOV, bind(S.Silent, "ShowFOV"))
colorpicker(AimTab, "silent_fovcolor", "FOV Circle Color", S.Silent.FOVColor, bind(S.Silent, "FOVColor"))
toggle(AimTab, "silent_team", "Team Check", S.Silent.TeamCheck, bind(S.Silent, "TeamCheck"))
toggle(AimTab, "silent_wall", "Wall Check", S.Silent.WallCheck, bind(S.Silent, "WallCheck"))
slider(AimTab, "silent_dist", "Max Distance (studs)", 50, 2000, S.Silent.MaxDistance, bind(S.Silent, "MaxDistance"))

-- Visual tab ------------------------------------------------------------------
local VisTab = Window:Tab({ Title = "Visual", Icon = "eye" })

section(VisTab, "ESP")
toggle(VisTab, "esp_enabled", "Enable ESP", false, bind(S.Visual, "Enabled"))
toggle(VisTab, "esp_boxes", "Boxes", S.Visual.Boxes, bind(S.Visual, "Boxes"))
toggle(VisTab, "esp_names", "Names", S.Visual.Names, bind(S.Visual, "Names"))
toggle(VisTab, "esp_health", "Health", S.Visual.Health, bind(S.Visual, "Health"))
toggle(VisTab, "esp_distance", "Distance", S.Visual.Distance, bind(S.Visual, "Distance"))
toggle(VisTab, "esp_tracers", "Tracers (needs Drawing API)", S.Visual.Tracers, bind(S.Visual, "Tracers"))
toggle(VisTab, "esp_chams", "Chams (Highlight)", S.Visual.Chams, bind(S.Visual, "Chams"))
toggle(VisTab, "esp_team", "Team Check (hide teammates)", S.Visual.TeamCheck, bind(S.Visual, "TeamCheck"))
toggle(VisTab, "esp_teamcolor", "Use Team Color", S.Visual.UseTeamColor, bind(S.Visual, "UseTeamColor"))
colorpicker(VisTab, "esp_color", "ESP Color", S.Visual.Color, bind(S.Visual, "Color"))
slider(VisTab, "esp_dist", "Max Distance (studs)", 100, 5000, S.Visual.MaxDistance, bind(S.Visual, "MaxDistance"))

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

env.Angelhub = { Unload = Unload }

notify("Angelhub loaded" .. (IS_MOBILE and " (mobile mode)." or "."))
if IS_MOBILE then
    notify("Mobile: aim uses the screen center. Enable Aimbot, then use the AIM button or Always Aim.", 7)
end
if not HAS_DRAWING then
    notify("No Drawing API: using GUI fallbacks (no tracers, no health bar).", 7)
end
if not HOOKS_OK then
    notify("Silent Aim hooks unavailable on this executor.", 6)
end
