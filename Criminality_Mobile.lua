--[[
  Criminality mobile build: ESP (box, health, name, distance, bounty), spinning crosshair + dot,
  silent aim (gated), WindUI menu with a built-in touch fallback menu.

  Status: NOT run in-game by the author.

  Mobile design:
    - Rendering uses Roblox GUI objects (Frame/TextLabel/UIStroke), NOT the Drawing API,
      so ESP and the crosshair do not depend on executor Drawing support.
    - GUI parent is gethui() if present, then CoreGui, then PlayerGui.
    - If WindUI fails to load or errors, a small tap-friendly fallback menu is built instead.
    - Silent aim still needs hookmetamethod/getnamecallmethod/newcclosure/checkcaller.
      Without them it stays disabled and says so.

  Unset game values:
    - Config.SilentAim.Mode (nil until the hit path is confirmed, see recipe at the bottom)
    - Config.Esp.BountySource (nil until the Scan button finds the real key)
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
        Health = true,
        Name = true,
        Distance = true,
        Bounty = true,
        -- kind: "leaderstats" | "attribute" | "playerchild". UNSET until confirmed by the scan.
        BountySource = { kind = nil, name = nil },
        MaxDistance = 800,
        UpdateHz = 30,       -- lower default for phones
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
        Mode = nil,          -- nil = redirection disabled. "Raycast" supported, unconfirmed for this game.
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

---------------------------------------------------------------------------
-- Bounty (source unset until scanned)
---------------------------------------------------------------------------
local function readBounty(player)
    local src = Config.Esp.BountySource
    if not src.kind or not src.name then return nil end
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
    if type(value) == "number" and value == value then return value end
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
    local function matches(name)
        return string.find(string.lower(name), "bounty", 1, true) ~= nil
    end
    for _, p in ipairs(Players:GetPlayers()) do
        local roots = { p }
        if p.Character then roots[#roots + 1] = p.Character end
        for _, root in ipairs(roots) do
            for k, v in pairs(root:GetAttributes()) do
                if matches(k) then report(root:GetFullName() .. " @attribute " .. k .. " = " .. tostring(v)) end
            end
            for _, d in ipairs(root:GetDescendants()) do
                if matches(d.Name) then
                    local val = d:IsA("ValueBase") and (" = " .. tostring(d.Value)) or ""
                    report(d:GetFullName() .. " (" .. d.ClassName .. ")" .. val)
                end
                for k, v in pairs(d:GetAttributes()) do
                    if matches(k) then report(d:GetFullName() .. " @attribute " .. k .. " = " .. tostring(v)) end
                end
            end
        end
    end
    if found == 0 then
        print("[Crim][bounty scan] nothing named *bounty* on players or characters. It may live in a GUI, a ReplicatedStorage table, or a remote.")
    end
end

---------------------------------------------------------------------------
-- ESP (GUI objects, pooled per player, throttled)
---------------------------------------------------------------------------
local espObjects = {}

local function makeLabel(color, anchor)
    return make("TextLabel", {
        BackgroundTransparency = 1,
        Size = UDim2.fromOffset(220, 16),
        AnchorPoint = anchor,
        Font = Enum.Font.GothamBold,
        TextSize = 13,
        TextColor3 = color,
        TextStrokeTransparency = 0,
        Visible = false,
    }, espFolder)
end

local function createEsp(player)
    if player == LocalPlayer or espObjects[player] then return end
    local box = make("Frame", { BackgroundTransparency = 1, BorderSizePixel = 0, Visible = false }, espFolder)
    local stroke = make("UIStroke", { Thickness = 1.5, Color = Color3.new(1, 1, 1) }, box)
    local barBg = make("Frame", {
        BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.4,
        BorderSizePixel = 0, Visible = false,
    }, espFolder)
    local barFill = make("Frame", {
        BorderSizePixel = 0, AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 0, 1, 0), Size = UDim2.fromScale(1, 1),
    }, barBg)
    espObjects[player] = {
        box = box, stroke = stroke, barBg = barBg, barFill = barFill,
        name = makeLabel(Color3.new(1, 1, 1), Vector2.new(0.5, 1)),
        bounty = makeLabel(Color3.fromRGB(255, 200, 40), Vector2.new(0.5, 0)),
    }
end

local function hideEsp(obj)
    obj.box.Visible = false
    obj.barBg.Visible = false
    obj.name.Visible = false
    obj.bounty.Visible = false
end

local function destroyEsp(player)
    local obj = espObjects[player]
    if not obj then return end
    obj.box:Destroy()
    obj.barBg:Destroy()
    obj.name:Destroy()
    obj.bounty:Destroy()
    espObjects[player] = nil
end

local function updateEspFor(player, obj)
    local cfg = Config.Esp
    local char, hum, root = getAlive(player)
    if not char then hideEsp(obj) return end

    local dist = (Camera.CFrame.Position - root.Position).Magnitude
    if dist > cfg.MaxDistance then hideEsp(obj) return end

    local top = Camera:WorldToViewportPoint(root.Position + Vector3.new(0, 3, 0))
    local bottom = Camera:WorldToViewportPoint(root.Position - Vector3.new(0, 3.5, 0))
    if top.Z <= 0 or bottom.Z <= 0 then hideEsp(obj) return end -- behind the camera

    local vp = Camera.ViewportSize
    local height = bottom.Y - top.Y
    if height < 2 or height > 4000 then hideEsp(obj) return end
    local width = height / 1.8
    local x = top.X - width / 2
    local y = top.Y
    if x > vp.X or x + width < 0 or y > vp.Y or bottom.Y < 0 then hideEsp(obj) return end

    local hpFrac = hum.MaxHealth > 0 and math.clamp(hum.Health / hum.MaxHealth, 0, 1) or 0
    local hpColor = lerpColor(Color3.fromRGB(255, 40, 40), Color3.fromRGB(40, 255, 60), hpFrac)

    obj.box.Visible = cfg.Box
    if cfg.Box then
        obj.box.Position = UDim2.fromOffset(math.floor(x), math.floor(y))
        obj.box.Size = UDim2.fromOffset(math.floor(width), math.floor(height))
        obj.stroke.Color = hpColor
    end

    obj.barBg.Visible = cfg.Health
    if cfg.Health then
        obj.barBg.Position = UDim2.fromOffset(math.floor(x) - 5, math.floor(y))
        obj.barBg.Size = UDim2.fromOffset(3, math.floor(height))
        obj.barFill.Size = UDim2.fromScale(1, hpFrac)
        obj.barFill.BackgroundColor3 = hpColor
    end

    local showText = cfg.Name or cfg.Distance or cfg.Health
    obj.name.Visible = showText
    if showText then
        local parts = {}
        if cfg.Name then parts[#parts + 1] = player.DisplayName end
        if cfg.Distance then parts[#parts + 1] = string.format("[%dm]", math.floor(dist)) end
        if cfg.Health then parts[#parts + 1] = string.format("%d HP", math.floor(hum.Health)) end
        obj.name.Text = table.concat(parts, " ")
        obj.name.Position = UDim2.fromOffset(math.floor(top.X), math.floor(y) - 2)
    end

    local bounty = cfg.Bounty and readBounty(player) or nil
    obj.bounty.Visible = bounty ~= nil
    if bounty then
        obj.bounty.Text = "Bounty: " .. tostring(math.floor(bounty))
        obj.bounty.Position = UDim2.fromOffset(math.floor(top.X), math.floor(bottom.Y) + 2)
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

-- Optional ring showing the silent aim FOV
local fovRing = make("Frame", {
    BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5), Visible = false,
}, Gui)
make("UICorner", { CornerRadius = UDim.new(1, 0) }, fovRing)
make("UIStroke", { Thickness = 1, Color = Color3.new(1, 1, 1), Transparency = 0.4 }, fovRing)

---------------------------------------------------------------------------
-- Silent aim: cached target (30 Hz) + gated Raycast redirection
---------------------------------------------------------------------------
local currentTargetPos = nil

local function findTarget()
    local cfg = Config.SilentAim
    local viewport = Camera.ViewportSize
    local center = Vector2.new(viewport.X / 2, viewport.Y / 2)
    local bestPos, bestDist = nil, cfg.FOV

    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            local char, _, root = getAlive(player)
            if char then
                local part = char:FindFirstChild(cfg.TargetPart) or root
                local world = part.Position
                if (Camera.CFrame.Position - world).Magnitude <= cfg.MaxDistance then
                    local screen, onScreen = Camera:WorldToViewportPoint(world)
                    if onScreen and screen.Z > 0 then
                        local d = (Vector2.new(screen.X, screen.Y) - center).Magnitude
                        if d < bestDist then
                            bestDist = d
                            bestPos = world
                        end
                    end
                end
            end
        end
    end
    return bestPos
end

local oldNamecall = nil
local function installRaycastHook()
    if oldNamecall then return true end
    if not HAS_HOOKMETA then return false end
    oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
        local method = getnamecallmethod()
        local sa = Config.SilentAim
        if sa.Enabled and sa.Mode == "Raycast" and method == "Raycast"
            and self == Workspace and currentTargetPos and not checkcaller() then
            local origin, direction = ...
            if typeof(origin) == "Vector3" and typeof(direction) == "Vector3" then
                local mag = direction.Magnitude
                if mag > 0 then
                    local newDir = (currentTargetPos - origin).Unit * mag
                    return oldNamecall(self, origin, newDir, select(3, ...))
                end
            end
        end
        return oldNamecall(self, ...)
    end))
    return true
end

local function removeRaycastHook()
    if oldNamecall then
        pcall(function() hookmetamethod(game, "__namecall", oldNamecall) end)
        oldNamecall = nil
    end
end

local function setSilentAim(v)
    if v and not Config.SilentAim.Mode then
        warn("[Crim] Silent aim Mode is nil (unset). Confirm the hit path first, see the recipe at the bottom of the script.")
    end
    if v and Config.SilentAim.Mode == "Raycast" and not installRaycastHook() then
        warn("[Crim] This executor lacks hookmetamethod/getnamecallmethod/newcclosure/checkcaller. Silent aim stays off.")
        return
    end
    Config.SilentAim.Enabled = v
end

---------------------------------------------------------------------------
-- Main loop
---------------------------------------------------------------------------
local connections = {}
local accEsp, accAim = 0, 0

connections[#connections + 1] = RunService.RenderStepped:Connect(function(dt)
    Camera = Workspace.CurrentCamera or Camera
    updateCrosshair(dt)

    accEsp += dt
    if accEsp >= 1 / Config.Esp.UpdateHz then
        accEsp = 0
        if Config.Esp.Enabled then
            for player, obj in pairs(espObjects) do updateEspFor(player, obj) end
        else
            for _, obj in pairs(espObjects) do hideEsp(obj) end
        end
    end

    accAim += dt
    if accAim >= 1 / 30 then
        accAim = 0
        local sa = Config.SilentAim
        currentTargetPos = (sa.Enabled and sa.Mode) and findTarget() or nil
        fovRing.Visible = sa.Enabled and sa.ShowFOV
        if fovRing.Visible then fovRing.Size = UDim2.fromOffset(sa.FOV * 2, sa.FOV * 2) end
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
    for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
    table.clear(connections)
    removeRaycastHook()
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
    toggle("ESP", "Health", function() return Config.Esp.Health end, function(v) Config.Esp.Health = v end),
    toggle("ESP", "Name", function() return Config.Esp.Name end, function(v) Config.Esp.Name = v end),
    toggle("ESP", "Distance", function() return Config.Esp.Distance end, function(v) Config.Esp.Distance = v end),
    toggle("ESP", "Bounty", function() return Config.Esp.Bounty end, function(v)
        Config.Esp.Bounty = v
        local s = Config.Esp.BountySource
        if v and not (s.kind and s.name) then
            warn("[Crim] Bounty source is unset. Run 'Scan for bounty' in Misc, then set Config.Esp.BountySource.")
        end
    end),
    toggle("Crosshair", "Crosshair", function() return Config.Crosshair.Enabled end, function(v) Config.Crosshair.Enabled = v end),
    toggle("Crosshair", "Spin", function() return Config.Crosshair.Spin end, function(v) Config.Crosshair.Spin = v end),
    toggle("Crosshair", "Arms", function() return Config.Crosshair.Arms end, function(v) Config.Crosshair.Arms = v layoutCrosshair() end),
    toggle("Crosshair", "Center dot", function() return Config.Crosshair.Dot end, function(v) Config.Crosshair.Dot = v layoutCrosshair() end),
    toggle("Silent Aim", "Silent aim", function() return Config.SilentAim.Enabled end, setSilentAim),
    toggle("Silent Aim", "Show FOV ring", function() return Config.SilentAim.ShowFOV end, function(v) Config.SilentAim.ShowFOV = v end),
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
}

local Buttons = {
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
        Size = UDim2.fromOffset(230, 320), Position = UDim2.fromOffset(8, 46),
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
  RECIPE: confirming the silent aim hit path in Criminality (do this once, then set Mode)
  1. Fire a gun while logging both of these (via a hookmetamethod __namecall logger):
       a) any Workspace:Raycast / FindPartOnRay* call made by the game's local scripts,
       b) any RemoteEvent:FireServer call and its arguments.
  2. If the weapon LocalScript calls Workspace:Raycast with a direction toward the aim point,
     set Config.SilentAim.Mode = "Raycast" (implemented above).
  3. If a RemoteEvent carries the hit part/position, send me the remote's path and the logged
     arguments and I will add a "Remote" mode. I will not guess names or argument order.
  4. Assumption to verify on mobile: the aim point is the screen center. If Criminality aims
     toward the touch point instead, the target selection must use that point.
]]
