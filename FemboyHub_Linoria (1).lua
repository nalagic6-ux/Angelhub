--[[
    Femboy Hub | Criminality | mobile-first
    Single file: LinoriaLib menu + ESP (box, health bar, name, bounty).
    No Drawing library needed: ESP is built from BillboardGui instances.
]]

local Players          = game:GetService("Players")
local RunService       = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService     = game:GetService("TweenService")
local HttpService      = game:GetService("HttpService")

local LocalPlayer = Players.LocalPlayer

--------------------------------------------------------------------------------
-- Config: every game-dependent value lives here.
-- Bounty: UNSET until you find where the game stores it (see recipe in notes).
--   Source = "Leaderstats" | "PlayerValue" | "Attribute" | "CharacterAttribute"
--   Name   = name of the leaderstat / child Value / attribute
-- nil means "unknown", never 0.
--------------------------------------------------------------------------------
local Config = {
    Bounty = {
        Source = nil,
        Name   = nil,
        BarMax = nil, -- number: bounty amount that fills the yellow bar. UNSET = bar drawn full
    },

    -- Silent aim: "Auto" redirects Mouse.Hit/Target and any workspace ray that
    -- looks like a shot (long, roughly along the camera). A heuristic, not a
    -- confirmed gun format for this build. Or force one method:
    --   "Raycast" | "FindPartOnRay" | "FindPartOnRayWithIgnoreList"
    --   "FindPartOnRayWithWhitelist" | "MouseHit"
    --   CallerName = optional script Name; only calls from that script are redirected.
    SilentAim = {
        Method     = "Auto",
        CallerName = nil,
    },

    -- Loading screen banner: optional direct link to a PNG/JPG. UNSET = built-in
    -- pink loading screen without the banner. Needs HttpGet, writefile and getcustomasset.
    LoadingScreen = {
        BannerUrl = nil,
    },

    -- Bullet track: no confirmed bullet format for this build, so detection is a
    -- heuristic (fast-moving BasePart), not a real signature. NamePattern/ClassName
    -- narrow it once you know the real instance (see the bullet probe in Misc).
    BulletTrack = {
        NamePattern = nil, -- Lua pattern matched against the part's Name; nil = any name
        ClassName   = nil, -- exact ClassName to require; nil = any BasePart
    },
}

--------------------------------------------------------------------------------
-- Shared helpers
--------------------------------------------------------------------------------
-- The hub's own pink, applied over LinoriaLib's default colors.
local Theme = {
    Bg      = Color3.fromRGB(15, 12, 22),
    Panel   = Color3.fromRGB(24, 19, 34),
    Panel2  = Color3.fromRGB(32, 25, 45),
    Box     = Color3.fromRGB(20, 16, 28),
    Off     = Color3.fromRGB(54, 45, 72),
    Accent  = Color3.fromRGB(255, 130, 200),
    Text    = Color3.fromRGB(245, 238, 252),
    Dim     = Color3.fromRGB(160, 148, 182),
    Green   = Color3.fromRGB(80, 255, 120),
    Yellow  = Color3.fromRGB(255, 215, 90),
}

local function New(class, props, children)
    local obj = Instance.new(class)
    local parent = props.Parent
    for key, value in pairs(props) do
        if key ~= "Parent" then
            obj[key] = value
        end
    end
    for _, child in ipairs(children or {}) do
        child.Parent = obj
    end
    obj.Parent = parent
    return obj
end

local function Corner(radius)
    return New("UICorner", { CornerRadius = UDim.new(0, radius) })
end

local function Stroke(color, thickness, transparency)
    return New("UIStroke", {
        Color = color,
        Thickness = thickness,
        Transparency = transparency or 0,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    })
end

local function Tween(obj, seconds, props)
    TweenService:Create(obj, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props):Play()
end

local function ResolveGuiParent()
    local okHui, hui = pcall(function()
        return gethui and gethui() or nil
    end)
    if okHui and hui then
        return hui
    end
    local okCore, core = pcall(function()
        local service = game:GetService("CoreGui")
        local probe = Instance.new("Folder")
        probe.Parent = service
        probe:Destroy()
        return service
    end)
    if okCore and core then
        return core
    end
    return LocalPlayer:WaitForChild("PlayerGui")
end

local function IsPointer(input)
    return input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseButton1
end

local function IsPointerMove(input)
    return input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseMovement
end

--------------------------------------------------------------------------------
-- UI library: LinoriaLib, pinned commit, patched in memory for touch input.
-- Needs HttpGet and loadstring. Each patch must match an exact number of times.
--------------------------------------------------------------------------------
local LINORIA_URL = "https://raw.githubusercontent.com/violin-suzutsuki/LinoriaLib/"
    .. "1be38aa599bb1f6a7c28f47e6fc13ade52dd0acd/Library.lua"
local CONFIG_FILE = "FemboyHub.json" -- same file and keys as the old menu

-- Runs inside the library. Touches are read from the InputObject, which updates
-- while the finger moves; a second finger is ignored while the first is down.
local TOUCH_SHIM = [==[
local RealMouse = LocalPlayer:GetMouse();
local Finger = nil;

local function FingerDown()
    return Finger ~= nil
        and Finger.UserInputState ~= Enum.UserInputState.End
        and Finger.UserInputState ~= Enum.UserInputState.Cancel;
end;

local Mouse = setmetatable({}, {
    __index = function(_, Key)
        if Finger and (Key == 'X' or Key == 'Y') then
            return Finger.Position[Key];
        end;
        return RealMouse[Key];
    end;
});

local function IsPress(Input)
    if Input.UserInputType == Enum.UserInputType.MouseButton1 then
        Finger = nil;
        return true;
    end;
    if Input.UserInputType == Enum.UserInputType.Touch then
        if Finger ~= Input and FingerDown() then
            return false;
        end;
        Finger = Input;
        return true;
    end;
    return false;
end;

local function IsHeld()
    if Finger then
        return FingerDown();
    end;
    return InputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1);
end;
]==]

-- { exact text, replacement, expected count }
local TOUCH_PATCHES = {
    { "local Mouse = LocalPlayer:GetMouse();", TOUCH_SHIM, 1 },
    { "InputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)", "IsHeld()", 6 },
    { "Input.UserInputType == Enum.UserInputType.MouseButton1", "IsPress(Input)", 18 },
    { "Input.UserInputType ~= Enum.UserInputType.MouseButton1", "not IsPress(Input)", 2 },
    -- no drawn mouse cursor on touch-only devices
    { "-- TODO: add cursor fade?", "if InputService.TouchEnabled and not InputService.MouseEnabled then return end;", 1 },
    -- sliders assume a 232px track; use the real width so narrow screens work
    { "local X = math.ceil(Library:MapValue(Slider.Value",
      "if SliderInner.AbsoluteSize.X > 0 then Slider.MaxSize = SliderInner.AbsoluteSize.X; end; local X = math.ceil(Library:MapValue(Slider.Value", 1 },
    { "SliderInner.InputBegan:Connect(function(Input)",
      "SliderInner:GetPropertyChangedSignal('AbsoluteSize'):Connect(function() Slider:Display(); end); SliderInner.InputBegan:Connect(function(Input)", 1 },
}

local function ReplacePlain(source, find, replacement)
    local parts, position, count = {}, 1, 0
    while true do
        local first, last = string.find(source, find, position, true)
        if not first then
            break
        end
        table.insert(parts, string.sub(source, position, first - 1))
        table.insert(parts, replacement)
        position, count = last + 1, count + 1
    end
    table.insert(parts, string.sub(source, position))
    return table.concat(parts), count
end

local function LoadLinoria()
    local ok, result = pcall(function()
        local source = game:HttpGet(LINORIA_URL)
        -- applied last to first: the shim goes in last, so no later patch can rewrite it
        for index = #TOUCH_PATCHES, 1, -1 do
            local patch = TOUCH_PATCHES[index]
            local patched, count = ReplacePlain(source, patch[1], patch[2])
            assert(count == patch[3], "touch patch " .. index .. " matched " .. count .. " times")
            source = patched
        end
        local chunk, compileError = loadstring(source)
        assert(chunk, compileError)
        return chunk()
    end)
    if ok and type(result) == "table" then
        return result
    end
    return nil, tostring(result)
end

-- Linoria-style Open/Close button: Linoria only toggles by key, phones need
-- something to tap. Draggable; returns setOpen(bool) and destroy().
local function CreateLauncher(guiParent, onTap)
    local gui = New("ScreenGui", {
        Name = "FemboyHubLauncher",
        ResetOnSpawn = false,
        DisplayOrder = 51,
        Parent = guiParent,
    })
    -- black outer edge, inset outline and accent line, like a Linoria window
    local button = New("TextButton", {
        Parent = gui,
        Position = UDim2.new(0, 12, 0.5, -15),
        Size = UDim2.fromOffset(80, 30),
        BackgroundColor3 = Color3.new(0, 0, 0),
        BorderSizePixel = 0,
        Text = "",
        AutoButtonColor = false,
    })
    local inner = New("Frame", {
        Parent = button,
        Position = UDim2.fromOffset(1, 1),
        Size = UDim2.new(1, -2, 1, -2),
        BackgroundColor3 = Theme.Panel,
        BorderColor3 = Theme.Off,
        BorderMode = Enum.BorderMode.Inset,
    })
    New("Frame", {
        Parent = inner,
        Size = UDim2.new(1, 0, 0, 2),
        BackgroundColor3 = Theme.Accent,
        BorderSizePixel = 0,
    })
    local label = New("TextLabel", {
        Parent = inner,
        Position = UDim2.fromOffset(0, 2),
        Size = UDim2.new(1, 0, 1, -2),
        BackgroundTransparency = 1,
        Text = "Close",
        TextColor3 = Theme.Text,
        TextStrokeTransparency = 0,
        Font = Enum.Font.Code,
        TextSize = 14,
    })

    local dragInput, startPointer, startPosition
    local moved = false
    local connections = {}

    button.InputBegan:Connect(function(input)
        if IsPointer(input) then
            dragInput, moved = input, false
            startPointer, startPosition = input.Position, button.Position
        end
    end)
    table.insert(connections, UserInputService.InputChanged:Connect(function(input)
        if not dragInput or not IsPointerMove(input) then
            return
        end
        local delta = input.Position - startPointer
        if delta.Magnitude > 6 then
            moved = true
        end
        if moved then
            button.Position = UDim2.new(
                startPosition.X.Scale, startPosition.X.Offset + delta.X,
                startPosition.Y.Scale, startPosition.Y.Offset + delta.Y
            )
        end
    end))
    table.insert(connections, UserInputService.InputEnded:Connect(function(input)
        if dragInput == input then
            dragInput = nil
            if not moved then
                onTap()
            end
        end
    end))

    local function setOpen(open)
        label.Text = open and "Close" or "Open"
    end
    local function destroy()
        for _, connection in ipairs(connections) do
            connection:Disconnect()
        end
        gui:Destroy()
    end
    return setOpen, destroy
end

--------------------------------------------------------------------------------
-- ESP
--------------------------------------------------------------------------------
local Settings = {
    ESP         = true,
    Box         = true,
    Health      = true,
    Name        = true,
    Bounty      = true,
    MaxDistance = 1500,
}

local function ReadBounty(player)
    local source, name = Config.Bounty.Source, Config.Bounty.Name
    if not source or not name then
        return nil
    end

    local value
    if source == "Attribute" then
        value = player:GetAttribute(name)
    elseif source == "CharacterAttribute" then
        local character = player.Character
        value = character and character:GetAttribute(name)
    elseif source == "Leaderstats" then
        local stats = player:FindFirstChild("leaderstats")
        local object = stats and stats:FindFirstChild(name)
        value = object and object.Value
    elseif source == "PlayerValue" then
        local object = player:FindFirstChild(name)
        value = object and object.Value
    end

    if type(value) == "number" and value == value and math.abs(value) < math.huge then
        return value
    end
    return nil
end

local function FormatMoney(amount)
    local text = tostring(math.floor(amount + 0.5))
    local negative = string.sub(text, 1, 1) == "-"
    if negative then
        text = string.sub(text, 2)
    end
    local formatted = string.reverse(string.gsub(string.reverse(text), "(%d%d%d)", "%1,"))
    if string.sub(formatted, 1, 1) == "," then
        formatted = string.sub(formatted, 2)
    end
    return (negative and "-$" or "$") .. formatted
end

local Esp = {
    _entries = {},
    _folder = nil,
    _connection = nil,
}

-- Pixel margins: a BillboardGui clips what is drawn outside its own size.
local ESP_PAD_X = 120 -- half of the 240px name and bounty labels
local ESP_PAD_Y = 30  -- bounty text ends 28px under the box

local function CreateEntry(player)
    local gui = New("BillboardGui", {
        Name = player.Name,
        Parent = Esp._folder,
        AlwaysOnTop = true,
        LightInfluence = 0,
        ResetOnSpawn = false,
        -- scale = studs (the box), offset = pixel margin for everything drawn around it
        Size = UDim2.new(4.5, ESP_PAD_X * 2, 6, ESP_PAD_Y * 2),
        MaxDistance = Settings.MaxDistance,
        Enabled = false,
    })

    -- the player-sized area; bars and labels hang off it but stay inside the gui
    local body = New("Frame", {
        Parent = gui,
        Position = UDim2.fromOffset(ESP_PAD_X, ESP_PAD_Y),
        Size = UDim2.new(1, -ESP_PAD_X * 2, 1, -ESP_PAD_Y * 2),
        BackgroundTransparency = 1,
    })

    local box = New("Frame", {
        Parent = body,
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
    }, { Stroke(Theme.Accent, 1.5, 0) })

    -- health: green vertical bar left of the box, number beside it
    local healthBack = New("Frame", {
        Parent = body,
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(0, -5, 0, 0),
        Size = UDim2.new(0, 6, 1, 0),
        BackgroundColor3 = Color3.new(0, 0, 0),
        BackgroundTransparency = 0.35,
        BorderSizePixel = 0,
    })

    local healthFill = New("Frame", {
        Parent = healthBack,
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.fromScale(0, 1),
        Size = UDim2.fromScale(1, 1),
        BackgroundColor3 = Theme.Green,
        BorderSizePixel = 0,
    })

    local healthText = New("TextLabel", {
        Parent = body,
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(0, -12, 0.5, 0),
        Size = UDim2.fromOffset(36, 14),
        BackgroundTransparency = 1,
        TextColor3 = Theme.Green,
        TextStrokeTransparency = 0.4,
        TextXAlignment = Enum.TextXAlignment.Right,
        Font = Enum.Font.GothamBold,
        TextSize = 12,
    })

    local nameLabel = New("TextLabel", {
        Parent = body,
        AnchorPoint = Vector2.new(0.5, 1),
        Position = UDim2.new(0.5, 0, 0, -3),
        Size = UDim2.fromOffset(240, 16),
        BackgroundTransparency = 1,
        TextColor3 = Theme.Text,
        TextStrokeTransparency = 0.4,
        Font = Enum.Font.GothamBold,
        TextSize = 13,
    })

    -- bounty: yellow horizontal bar under the box, number below it
    local bountyBack = New("Frame", {
        Parent = body,
        Position = UDim2.new(0, 0, 1, 4),
        Size = UDim2.new(1, 0, 0, 5),
        BackgroundColor3 = Color3.new(0, 0, 0),
        BackgroundTransparency = 0.35,
        BorderSizePixel = 0,
        Visible = false,
    })

    local bountyFill = New("Frame", {
        Parent = bountyBack,
        Size = UDim2.fromScale(1, 1),
        BackgroundColor3 = Theme.Yellow,
        BorderSizePixel = 0,
    })

    local bountyText = New("TextLabel", {
        Parent = body,
        AnchorPoint = Vector2.new(0.5, 0),
        Position = UDim2.new(0.5, 0, 1, 12),
        Size = UDim2.fromOffset(240, 16),
        BackgroundTransparency = 1,
        TextColor3 = Theme.Yellow,
        TextStrokeTransparency = 0.4,
        Font = Enum.Font.GothamBold,
        TextSize = 13,
        Visible = false,
    })

    return {
        Last = {},            -- last value written per property, to skip redundant writes
        LastSeen = os.clock(),
        Dirty = true,         -- forces a full label/health refresh on the next update
        Gui = gui,
        Box = box,
        HealthBack = healthBack,
        HealthFill = healthFill,
        HealthText = healthText,
        NameLabel = nameLabel,
        BountyBack = bountyBack,
        BountyFill = bountyFill,
        BountyText = bountyText,
    }
end

-- Tuning: uncalibrated starting values.
local ESP_GRACE_SECONDS = 0.35  -- keep the box through brief streaming gaps instead of flickering
local ESP_SLOW_INTERVAL = 0.1  -- seconds between text, health and bounty refreshes

local function SetIfChanged(entry, key, object, property, value)
    if entry.Last[key] ~= value then
        entry.Last[key] = value
        object[property] = value
    end
end

local function UpdateEntry(player, entry, now, refreshSlow)
    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local root = character and character:FindFirstChild("HumanoidRootPart")
    local alive = humanoid ~= nil and root ~= nil and root:IsA("BasePart") and humanoid.Health > 0

    if not (Settings.ESP and alive) then
        local dead = humanoid ~= nil and humanoid.Health <= 0
        if not Settings.ESP or dead or now - entry.LastSeen > ESP_GRACE_SECONDS then
            SetIfChanged(entry, "Enabled", entry.Gui, "Enabled", false)
        end
        return
    end

    entry.LastSeen = now
    if entry.Gui.Adornee ~= root then
        entry.Gui.Adornee = root
        entry.Dirty = true
    end
    SetIfChanged(entry, "Enabled", entry.Gui, "Enabled", true)
    SetIfChanged(entry, "MaxDistance", entry.Gui, "MaxDistance", Settings.MaxDistance)

    if not (refreshSlow or entry.Dirty) then
        return
    end
    entry.Dirty = false

    SetIfChanged(entry, "Box", entry.Box, "Visible", Settings.Box)

    local ratio = 0
    if humanoid.MaxHealth > 0 then
        ratio = math.clamp(humanoid.Health / humanoid.MaxHealth, 0, 1)
        if ratio ~= ratio then
            ratio = 0
        end
    end
    ratio = math.floor(ratio * 100 + 0.5) / 100
    SetIfChanged(entry, "HealthVisible", entry.HealthBack, "Visible", Settings.Health)
    SetIfChanged(entry, "HealthSize", entry.HealthFill, "Size", UDim2.fromScale(1, ratio))
    SetIfChanged(entry, "HealthTextVisible", entry.HealthText, "Visible", Settings.Health)
    if Settings.Health then
        SetIfChanged(entry, "HealthText", entry.HealthText, "Text", tostring(math.floor(humanoid.Health + 0.5)))
    end

    SetIfChanged(entry, "NameVisible", entry.NameLabel, "Visible", Settings.Name)
    if Settings.Name then
        SetIfChanged(entry, "NameText", entry.NameLabel, "Text", player.DisplayName)
    end

    local bounty = Settings.Bounty and ReadBounty(player) or nil
    local showBounty = bounty ~= nil
    SetIfChanged(entry, "BountyBarVisible", entry.BountyBack, "Visible", showBounty)
    SetIfChanged(entry, "BountyTextVisible", entry.BountyText, "Visible", showBounty)
    if showBounty then
        local barMax = Config.Bounty.BarMax
        local bountyRatio = 1
        if type(barMax) == "number" and barMax > 0 then
            bountyRatio = math.floor(math.clamp(bounty / barMax, 0, 1) * 100 + 0.5) / 100
        end
        SetIfChanged(entry, "BountySize", entry.BountyFill, "Size", UDim2.fromScale(bountyRatio, 1))
        SetIfChanged(entry, "BountyText", entry.BountyText, "Text", FormatMoney(bounty))
    end
end

function Esp.RecordError(err)
    local text = tostring(err)
    if Esp.LastError ~= text then
        Esp.LastError = text
        warn("[FemboyHub] ESP error: " .. text)
    end
end

-- Readback of what the ESP actually holds right now, for checking in game.
function Esp.Diagnose()
    local total, enabled, sample = 0, 0, nil
    for _, entry in pairs(Esp._entries) do
        total = total + 1
        if entry.Gui.Enabled then
            enabled = enabled + 1
            sample = sample or entry
        end
    end
    local lines = { string.format("entries %d, enabled %d", total, enabled) }
    if sample then
        table.insert(lines, "health bar visible=" .. tostring(sample.HealthBack.Visible)
            .. " size=" .. tostring(sample.HealthBack.AbsoluteSize))
        table.insert(lines, "fill color=" .. tostring(sample.HealthFill.BackgroundColor3)
            .. " size=" .. tostring(sample.HealthFill.Size))
        table.insert(lines, "health text='" .. sample.HealthText.Text .. "'")
    end
    table.insert(lines, "last error: " .. (Esp.LastError or "none"))
    return table.concat(lines, "\n")
end

function Esp.Start(guiParent)
    Esp._folder = New("Folder", { Name = "FemboyHubEsp", Parent = guiParent })
    Esp._lastSlow = 0

    -- Heartbeat, not RenderStepped: billboards follow their Adornee on their own,
    -- so this loop only manages state and must not sit in the render path.
    Esp._connection = RunService.Heartbeat:Connect(function()
        local now = os.clock()
        local refreshSlow = now - Esp._lastSlow >= ESP_SLOW_INTERVAL
        if refreshSlow then
            Esp._lastSlow = now
        end

        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer then
                local entry = Esp._entries[player]
                if not entry then
                    local created, result = pcall(CreateEntry, player)
                    if created then
                        entry = result
                        Esp._entries[player] = entry
                    else
                        Esp.RecordError(result)
                    end
                end
                if entry then
                    local updated, err = pcall(UpdateEntry, player, entry, now, refreshSlow)
                    if not updated then
                        Esp.RecordError(err)
                    end
                end
            end
        end
    end)

    Esp._removing = Players.PlayerRemoving:Connect(function(player)
        local entry = Esp._entries[player]
        if entry then
            entry.Gui:Destroy()
            Esp._entries[player] = nil
        end
    end)
end

function Esp.Stop()
    if Esp._connection then
        Esp._connection:Disconnect()
        Esp._connection = nil
    end
    if Esp._removing then
        Esp._removing:Disconnect()
        Esp._removing = nil
    end
    table.clear(Esp._entries)
    if Esp._folder then
        Esp._folder:Destroy()
        Esp._folder = nil
    end
end

--------------------------------------------------------------------------------
-- Aim: pure math (checkable without the game)
-- Units: screen distances in pixels, smoothing unitless (1 = snap), dt in seconds.
--------------------------------------------------------------------------------
local AimMath = {}

-- Framerate independent smoothing, reference rate 60 Hz.
function AimMath.SmoothAlpha(smoothing, dt)
    if smoothing <= 1 then
        return 1
    end
    local perFrame = 1 / smoothing
    local frames = math.clamp(dt, 0, 0.1) * 60
    return 1 - (1 - perFrame) ^ frames
end

function AimMath.IsSaneVector(v)
    return v.X == v.X and v.Y == v.Y and v.Z == v.Z
        and math.abs(v.X) < 1e6 and math.abs(v.Y) < 1e6 and math.abs(v.Z) < 1e6
end

-- Same length as the original ray, pointed at the target. nil if degenerate.
function AimMath.Redirect(origin, direction, targetPosition)
    local toTarget = targetPosition - origin
    if toTarget.Magnitude < 1e-3 then
        return nil
    end
    return toTarget.Unit * direction.Magnitude
end

--------------------------------------------------------------------------------
-- Aimbot (camera aim) + shared target selection
-- FOV is a pixel radius around the screen center. Smoothing, FOV and range
-- defaults are UNCALIBRATED starting values, tune them in game.
--------------------------------------------------------------------------------
local AimSettings = {
    Aimbot      = false,
    HoldButton  = false,  -- true: aim only while the AIM button is held; false: always aim
    ShowFov     = true,
    FovRadius   = 150,
    Smoothing   = 6,
    AimDistance = 500,
    WallCheck   = true,
    TargetPart  = "Head",
    TeamCheck   = true,       -- shared with Punch aura: skip players on your own Team
    Priority    = "Screen",   -- "Screen" (closest to FOV center) | "Distance" (closest in studs) | "Health" (lowest HP)
}

-- Silent aim has its own settings. Field names match AimSettings so both can
-- use FindTarget. FOV, range and hit chance are UNCALIBRATED starting values.
local SilentSettings = {
    Enabled     = false,
    ShowFov     = true,
    FovRadius   = 120,
    AimDistance = 500,
    TeamCheck   = true,
    WallCheck   = true,
    TargetPart  = "Head",
    Priority    = "Distance",  -- nearest in studs | "Screen" (closest to crosshair)
    HitChance   = 100,         -- percent of shots that get redirected
}
local SILENT_SCAN_INTERVAL = 1 / 30 -- seconds between target scans
local SILENT_ROLL_WINDOW = 0.1      -- MouseHit: one roll covers the Hit and Target reads of a shot

-- Auto mode filter, UNCALIBRATED: camera and floor checks are short or point elsewhere.
local AUTO_MIN_LENGTH = 50                        -- studs
local AUTO_MIN_DOT = math.cos(math.rad(15))       -- max angle from the camera direction

function AimMath.LooksLikeShot(direction, look)
    local length = direction.Magnitude
    return length >= AUTO_MIN_LENGTH and direction:Dot(look) / length >= AUTO_MIN_DOT
end

-- chance in percent, roll in [0, 1)
function AimMath.HitRoll(chance, roll)
    return roll * 100 < chance
end

local function IsEnemy(player, teamCheck)
    if teamCheck == nil then
        teamCheck = AimSettings.TeamCheck
    end
    if not teamCheck then
        return true
    end
    local myTeam = LocalPlayer.Team
    return myTeam == nil or player.Team ~= myTeam
end

local Aim = {
    Held = false,
    Target = nil,
    SilentCache = nil, -- plain values only: { Position, Part, Time }
    Overlay = nil,
    Circle = nil,
    Button = nil,
    _connections = {},
}

local SILENT_MAX_AGE = 0.15 -- seconds a cached target stays usable by the hooks
local Workspace = game:GetService("Workspace")
local WallParams = RaycastParams.new()
WallParams.FilterType = Enum.RaycastFilterType.Exclude

local function IsVisible(camera, targetCharacter, position)
    local localCharacter = LocalPlayer.Character
    WallParams.FilterDescendantsInstances = localCharacter and { localCharacter } or {}
    local origin = camera.CFrame.Position
    local result = Workspace:Raycast(origin, position - origin, WallParams)
    return result == nil or result.Instance:IsDescendantOf(targetCharacter)
end

local function FindTarget(camera, settings)
    local viewport = camera.ViewportSize
    local center = Vector2.new(viewport.X / 2, viewport.Y / 2)
    local cameraPosition = camera.CFrame.Position
    -- range is measured from the local character when it exists, since the camera
    -- can sit well behind or beside the player in third person
    local localRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    local rangeOrigin = (localRoot and localRoot.Position) or cameraPosition
    local candidates = {}

    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer and IsEnemy(player, settings.TeamCheck) then
            local character = player.Character
            local humanoid = character and character:FindFirstChildOfClass("Humanoid")
            local part = character and character:FindFirstChild(settings.TargetPart)
            if humanoid and humanoid.Health > 0 and part and part:IsA("BasePart") then
                local position = part.Position
                if AimMath.IsSaneVector(position)
                    and (position - rangeOrigin).Magnitude <= settings.AimDistance then
                    local screen, onScreen = camera:WorldToViewportPoint(position)
                    if onScreen and screen.Z > 0 then
                        local screenDistance = (Vector2.new(screen.X, screen.Y) - center).Magnitude
                        if screenDistance <= settings.FovRadius then
                            table.insert(candidates, {
                                Character = character,
                                Part = part,
                                Position = position,
                                Humanoid = humanoid,
                                ScreenDistance = screenDistance,
                                WorldDistance = (position - rangeOrigin).Magnitude,
                            })
                        end
                    end
                end
            end
        end
    end

    if settings.Priority == "Distance" then
        table.sort(candidates, function(a, b) return a.WorldDistance < b.WorldDistance end)
    elseif settings.Priority == "Health" then
        table.sort(candidates, function(a, b) return a.Humanoid.Health < b.Humanoid.Health end)
    else
        table.sort(candidates, function(a, b) return a.ScreenDistance < b.ScreenDistance end)
    end

    for _, candidate in ipairs(candidates) do
        if not settings.WallCheck or IsVisible(camera, candidate.Character, candidate.Position) then
            return candidate
        end
    end
    return nil
end

-- Last-written cache so the render step only touches a GUI property when the
-- value actually changed, instead of rewriting it 60+ times a second.
local AimLast = {}
local function SetAimProp(key, object, property, value)
    if AimLast[key] ~= value then
        AimLast[key] = value
        object[property] = value
    end
end

local lastSilentScan = 0
local function SilentStep()
    local camera = workspace.CurrentCamera
    local radius = SilentSettings.FovRadius
    SetAimProp("SilentCircleVisible", Aim.SilentCircle, "Visible", SilentSettings.Enabled and SilentSettings.ShowFov)
    SetAimProp("SilentCircleSize", Aim.SilentCircle, "Size", UDim2.fromOffset(radius * 2, radius * 2))

    if not (camera and SilentSettings.Enabled) then
        Aim.SilentCache = nil
        return
    end
    local now = os.clock()
    if now - lastSilentScan < SILENT_SCAN_INTERVAL then
        return
    end
    lastSilentScan = now

    local target = FindTarget(camera, SilentSettings)
    -- plain values only: the hooks never index the target's instances
    Aim.SilentCache = target
        and { Position = target.Position, Part = target.Part, Look = camera.CFrame.LookVector, Time = now }
        or nil
end

local function AimStep(dt)
    SilentStep()
    local camera = workspace.CurrentCamera
    local wantsTarget = AimSettings.Aimbot

    local buttonVisible = AimSettings.Aimbot and AimSettings.HoldButton
    SetAimProp("ButtonVisible", Aim.Button, "Visible", buttonVisible)
    if not buttonVisible then
        Aim.Held = false
    end
    SetAimProp("ButtonColor", Aim.Button, "BackgroundColor3", Aim.Held and Theme.Accent or Theme.Panel)

    SetAimProp("CircleVisible", Aim.Circle, "Visible", wantsTarget and AimSettings.ShowFov)
    SetAimProp("CircleSize", Aim.Circle, "Size", UDim2.fromOffset(AimSettings.FovRadius * 2, AimSettings.FovRadius * 2))

    if not camera or not wantsTarget then
        Aim.Target = nil
        return
    end

    local target = FindTarget(camera, AimSettings)
    Aim.Target = target

    local active = AimSettings.Aimbot and (not AimSettings.HoldButton or Aim.Held)
    if active and target then
        local cameraCFrame = camera.CFrame
        if (target.Position - cameraCFrame.Position).Magnitude > 0.5 then
            local desired = CFrame.lookAt(cameraCFrame.Position, target.Position)
            camera.CFrame = cameraCFrame:Lerp(desired, AimMath.SmoothAlpha(AimSettings.Smoothing, dt))
        end
    end
end

function Aim.Start(guiParent)
    Aim.Overlay = New("ScreenGui", {
        Name = "FemboyHubOverlay",
        ResetOnSpawn = false,
        IgnoreGuiInset = true, -- keeps the FOV circle in WorldToViewportPoint space
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        DisplayOrder = 49,
        Parent = guiParent,
    })

    Aim.Circle = New("Frame", {
        Parent = Aim.Overlay,
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(AimSettings.FovRadius * 2, AimSettings.FovRadius * 2),
        BackgroundTransparency = 1,
        Visible = false,
    }, {
        New("UICorner", { CornerRadius = UDim.new(0.5, 0) }),
        Stroke(Theme.Accent, 1.5, 0.3),
    })

    Aim.SilentCircle = New("Frame", {
        Parent = Aim.Overlay,
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(SilentSettings.FovRadius * 2, SilentSettings.FovRadius * 2),
        BackgroundTransparency = 1,
        Visible = false,
    }, {
        New("UICorner", { CornerRadius = UDim.new(0.5, 0) }),
        Stroke(Theme.Yellow, 1.5, 0.3),
    })

    Aim.Button = New("TextButton", {
        Parent = Aim.Overlay,
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -110, 1, -90),
        Size = UDim2.fromOffset(72, 72),
        BackgroundColor3 = Theme.Panel,
        BackgroundTransparency = 0.15,
        Text = "AIM",
        TextColor3 = Theme.Text,
        Font = Enum.Font.GothamBold,
        TextSize = 16,
        AutoButtonColor = false,
        Visible = false,
    }, { New("UICorner", { CornerRadius = UDim.new(0.5, 0) }), Stroke(Theme.Accent, 2, 0.1) })

    local heldInput = nil
    Aim.Button.InputBegan:Connect(function(input)
        if not IsPointer(input) then
            return
        end
        Aim.Held = true
        heldInput = input
        local endConn
        endConn = input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then
                endConn:Disconnect()
                if heldInput == input then
                    Aim.Held = false
                    heldInput = nil
                end
            end
        end)
    end)

    -- Changed can be missed if the touch slides off the button before ending.
    -- Compares against the exact input that started the hold, so a second
    -- finger (e.g. swiping the camera) ending can't wrongly release Held.
    table.insert(Aim._connections, UserInputService.InputEnded:Connect(function(input)
        if heldInput == input then
            Aim.Held = false
            heldInput = nil
        end
    end))
    table.insert(Aim._connections, UserInputService.WindowFocusReleased:Connect(function()
        Aim.Held = false
        heldInput = nil
    end))

    RunService:BindToRenderStep("FemboyHubAim", Enum.RenderPriority.Camera.Value + 1, AimStep)
end

function Aim.Stop()
    pcall(function()
        RunService:UnbindFromRenderStep("FemboyHubAim")
    end)
    for _, connection in ipairs(Aim._connections) do
        connection:Disconnect()
    end
    table.clear(Aim._connections)
    Aim.Held = false
    Aim.Target = nil
    Aim.SilentCache = nil
    if Aim.Overlay then
        Aim.Overlay:Destroy()
        Aim.Overlay = nil
        table.clear(AimLast) -- the cache refers to the destroyed objects
    end
end

--------------------------------------------------------------------------------
-- Combat: punch aura, gun color, bullet track
-- Punch aura automates facing + swinging a melee Tool; it does not move or
-- teleport the character and cannot bypass a server-side range check, so it
-- only lands hits the same way standing there and swinging normally would.
--------------------------------------------------------------------------------
local CombatSettings = {
    PunchAura      = false,
    PunchRange     = 8,     -- studs, uncalibrated starting value
    PunchInterval  = 0.4,   -- seconds between swings, uncalibrated
    PunchFace      = true,  -- rotate toward the target before swinging
    PunchWallCheck = false,

    BulletTrack       = false,
    BulletVelocity    = 60, -- studs/s a part must exceed to count as a "bullet", uncalibrated
    BulletTrailLife   = 0.6,
    BulletColor       = Theme.Yellow,

    GunColor = nil, -- Color3 or nil (unmodified)
}

local Combat = {
    _connection = nil,
    _accumulator = 0,
    OriginalColors = {}, -- [BasePart] = Color3, so the gun can be put back
}

local function FindNearestPlayer(maxRange, wallCheck)
    local localRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if not localRoot then
        return nil
    end

    local best, bestDistance = nil, maxRange
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer and IsEnemy(player) then
            local character = player.Character
            local humanoid = character and character:FindFirstChildOfClass("Humanoid")
            local root = character and character:FindFirstChild("HumanoidRootPart")
            if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
                local distance = (root.Position - localRoot.Position).Magnitude
                if distance <= bestDistance then
                    local camera = workspace.CurrentCamera
                    if not wallCheck or not camera or IsVisible(camera, character, root.Position) then
                        best, bestDistance = { Character = character, Root = root }, distance
                    end
                end
            end
        end
    end
    return best
end

-- Shared with the aimbot: if it already has a valid, enemy target within punch
-- range, punch aura reuses it instead of running its own player scan. Keeps
-- both systems agreeing on who's a threat and skips one full Players loop.
local function FindPunchTarget(maxRange, wallCheck)
    local localRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    local aimTarget = Aim.Target
    if localRoot and aimTarget and aimTarget.Character and aimTarget.Character.Parent then
        local root = aimTarget.Character:FindFirstChild("HumanoidRootPart")
        if root then
            local distance = (root.Position - localRoot.Position).Magnitude
            if distance <= maxRange then
                return { Character = aimTarget.Character, Root = root }
            end
        end
    end
    return FindNearestPlayer(maxRange, wallCheck)
end

local function PunchStep(dt)
    if not CombatSettings.PunchAura then
        Combat._accumulator = 0
        return
    end
    Combat._accumulator += dt
    if Combat._accumulator < CombatSettings.PunchInterval then
        return
    end
    Combat._accumulator = 0

    local localCharacter = LocalPlayer.Character
    local localRoot = localCharacter and localCharacter:FindFirstChild("HumanoidRootPart")
    local tool = localCharacter and localCharacter:FindFirstChildOfClass("Tool")
    if not (localRoot and tool) then
        return
    end

    local target = FindPunchTarget(CombatSettings.PunchRange, CombatSettings.PunchWallCheck)
    if not target then
        return
    end

    if CombatSettings.PunchFace then
        local position = localRoot.Position
        local lookAt = Vector3.new(target.Root.Position.X, position.Y, target.Root.Position.Z)
        if (lookAt - position).Magnitude > 0.1 then
            localRoot.CFrame = CFrame.new(position, lookAt)
        end
    end

    local ok, err = pcall(function()
        tool:Activate()
    end)
    if not ok then
        warn("[FemboyHub] punch aura error: " .. tostring(err))
    end
end

function Combat.Start()
    Combat._connection = RunService.Heartbeat:Connect(function(dt)
        local ok, err = pcall(PunchStep, dt)
        if not ok then
            warn("[FemboyHub] combat loop error: " .. tostring(err))
        end
    end)
end

function Combat.Stop()
    if Combat._connection then
        Combat._connection:Disconnect()
        Combat._connection = nil
    end
end

-- Recolors every BasePart in the currently equipped Tool. Cosmetic only, and
-- only as effective as the gun's own model: a texture- or decal-painted gun
-- will not visibly change even though this sets Color.
function Combat.RecolorGun(color)
    local character = LocalPlayer.Character
    local tool = character and character:FindFirstChildOfClass("Tool")
    if not tool then
        return false, "No tool is equipped right now."
    end
    for _, descendant in ipairs(tool:GetDescendants()) do
        if descendant:IsA("BasePart") then
            if Combat.OriginalColors[descendant] == nil then
                Combat.OriginalColors[descendant] = descendant.Color
            end
            descendant.Color = color
        end
    end
    CombatSettings.GunColor = color
    return true
end

function Combat.ResetGunColor()
    for part, color in pairs(Combat.OriginalColors) do
        if part.Parent then
            part.Color = color
        end
    end
    table.clear(Combat.OriginalColors)
    CombatSettings.GunColor = nil
end

-- Heuristic bullet tracker: trails any new, unanchored BasePart whose speed
-- clears BulletVelocity. Not a confirmed bullet signature for this build —
-- tune the threshold, or narrow Config.BulletTrack once the probe names it.
function Combat.StartBulletWatch()
    if Combat._bulletConn then
        return
    end
    Combat._bulletConn = Workspace.DescendantAdded:Connect(function(instance)
        if not CombatSettings.BulletTrack then
            return
        end
        if not instance:IsA("BasePart") or instance.Anchored then
            return
        end
        if Config.BulletTrack.ClassName and instance.ClassName ~= Config.BulletTrack.ClassName then
            return
        end
        if Config.BulletTrack.NamePattern and not string.match(instance.Name, Config.BulletTrack.NamePattern) then
            return
        end
        task.defer(function()
            if not (CombatSettings.BulletTrack and instance.Parent) then
                return
            end
            local velocity = instance.AssemblyLinearVelocity
            if not AimMath.IsSaneVector(velocity) or velocity.Magnitude < CombatSettings.BulletVelocity then
                return
            end

            local long = math.max(instance.Size.X, instance.Size.Y, instance.Size.Z) / 2
            local a0 = New("Attachment", { Parent = instance, Position = Vector3.new(0, 0, long) })
            local a1 = New("Attachment", { Parent = instance, Position = Vector3.new(0, 0, -long) })
            local trail = New("Trail", {
                Parent = instance,
                Attachment0 = a0,
                Attachment1 = a1,
                Lifetime = CombatSettings.BulletTrailLife,
                Color = ColorSequence.new(CombatSettings.BulletColor),
                Transparency = NumberSequence.new(0, 0.6),
                WidthScale = NumberSequence.new(1, 0.1),
            })
            task.delay(CombatSettings.BulletTrailLife + 1, function()
                if trail.Parent then
                    trail:Destroy()
                end
            end)
        end)
    end)
end

function Combat.StopBulletWatch()
    if Combat._bulletConn then
        Combat._bulletConn:Disconnect()
        Combat._bulletConn = nil
    end
end

-- Logs ClassName:Name of fast parts for a few seconds, to find the real bullet
-- instance so Config.BulletTrack can be narrowed instead of running on velocity alone.
local BulletProbe = { Counts = {}, Active = false, _conn = nil }

function BulletProbe.Start(seconds)
    BulletProbe.Counts = {}
    BulletProbe.Active = true
    if BulletProbe._conn then
        BulletProbe._conn:Disconnect()
    end
    BulletProbe._conn = Workspace.DescendantAdded:Connect(function(instance)
        if not instance:IsA("BasePart") or instance.Anchored then
            return
        end
        task.defer(function()
            if not instance.Parent then
                return
            end
            local velocity = instance.AssemblyLinearVelocity
            if AimMath.IsSaneVector(velocity) and velocity.Magnitude >= 20 then
                local key = instance.ClassName .. ":" .. instance.Name
                BulletProbe.Counts[key] = (BulletProbe.Counts[key] or 0) + 1
            end
        end)
    end)
    task.delay(seconds, function()
        BulletProbe.Active = false
        if BulletProbe._conn then
            BulletProbe._conn:Disconnect()
            BulletProbe._conn = nil
        end
    end)
end

function BulletProbe.Summary()
    local entries = {}
    for key, count in pairs(BulletProbe.Counts) do
        table.insert(entries, { key = key, count = count })
    end
    table.sort(entries, function(a, b) return a.count > b.count end)
    local lines = {}
    for i = 1, math.min(#entries, 8) do
        lines[i] = entries[i].count .. "x  " .. entries[i].key
    end
    return #lines > 0 and table.concat(lines, "\\n") or "Nothing fast enough logged yet."
end

--------------------------------------------------------------------------------
-- Hooks: silent aim
-- Hooks are installed once per executor session (stored in getgenv) and become
-- pass-through when disabled or unloaded; they cannot be cleanly removed.
-- Handlers touch only plain values, never Instance properties of the target.
--------------------------------------------------------------------------------
local Shared
if getgenv then
    local env = getgenv()
    env.FemboyHubShared = env.FemboyHubShared or {}
    Shared = env.FemboyHubShared
else
    Shared = {}
end

local Hooks = {
    Supported = type(hookmetamethod) == "function"
        and type(getnamecallmethod) == "function"
        and type(checkcaller) == "function"
        and type(newcclosure) == "function",
}

local RAY_METHODS = {
    Raycast = true,
    FindPartOnRay = true,
    FindPartOnRayWithIgnoreList = true,
    FindPartOnRayWithWhitelist = true,
}

local VALID_METHODS = {
    Auto = true,
    Raycast = true,
    FindPartOnRay = true,
    FindPartOnRayWithIgnoreList = true,
    FindPartOnRayWithWhitelist = true,
    MouseHit = true,
}

local Mouse = LocalPlayer:GetMouse()
local hookBusy = false

local function InstallNamecallHook()
    if Shared.NamecallInstalled then
        return true
    end
    if not Hooks.Supported then
        return false
    end
    local installed = pcall(function()
        local original
        original = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
            local handler = Shared.OnNamecall
            if handler and not hookBusy and not checkcaller() then
                local method = getnamecallmethod()
                hookBusy = true
                local handled, replaced = pcall(handler, self, method, ...)
                hookBusy = false
                if setnamecallmethod then
                    setnamecallmethod(method)
                end
                if handled and replaced then
                    return original(self, table.unpack(replaced, 1, replaced.n))
                end
            end
            return original(self, ...)
        end))
    end)
    Shared.NamecallInstalled = installed
    return installed
end

local function InstallIndexHook()
    if Shared.IndexInstalled then
        return true
    end
    if not Hooks.Supported then
        return false
    end
    local installed = pcall(function()
        local original
        original = hookmetamethod(game, "__index", newcclosure(function(self, key)
            local handler = Shared.OnIndex
            if handler and not hookBusy and not checkcaller() then
                hookBusy = true
                local handled, result = pcall(handler, self, key)
                hookBusy = false
                if handled and result ~= nil then
                    return result
                end
            end
            return original(self, key)
        end))
    end)
    Shared.IndexInstalled = installed
    return installed
end

local function CallerName()
    if type(getcallingscript) ~= "function" then
        return nil
    end
    local ok, caller = pcall(getcallingscript)
    if ok and caller then
        return caller.Name
    end
    return nil
end

local function FreshSilent()
    local cache = Aim.SilentCache
    if cache and os.clock() - cache.Time <= SILENT_MAX_AGE then
        return cache
    end
    return nil
end

local rollTime, rollHit = 0, false
-- Mouse reads and rays from the same shot share one roll.
local function RollShot()
    local now = os.clock()
    if now - rollTime > SILENT_ROLL_WINDOW then
        rollTime, rollHit = now, AimMath.HitRoll(SilentSettings.HitChance, math.random())
    end
    return rollHit
end

local function SilentNamecall(self, method, ...)
    local selected = Config.SilentAim.Method
    local wanted = method == selected or (selected == "Auto" and RAY_METHODS[method] == true)
    if not wanted or self ~= Workspace then
        return nil
    end
    local cache = FreshSilent()
    if not cache then
        return nil
    end
    local filter = Config.SilentAim.CallerName
    if filter and CallerName() ~= filter then
        return nil
    end
    if method == "Raycast" then
        local origin, direction, params = ...
        if typeof(origin) ~= "Vector3" or typeof(direction) ~= "Vector3" then
            return nil
        end
        if selected == "Auto" and not AimMath.LooksLikeShot(direction, cache.Look) then
            return nil
        end
        local redirected = AimMath.Redirect(origin, direction, cache.Position)
        if not redirected or not RollShot() then
            return nil
        end
        return table.pack(origin, redirected, params)
    end

    -- FindPartOnRay, FindPartOnRayWithIgnoreList, FindPartOnRayWithWhitelist
    local ray = ...
    if typeof(ray) ~= "Ray" then
        return nil
    end
    if selected == "Auto" and not AimMath.LooksLikeShot(ray.Direction, cache.Look) then
        return nil
    end
    local redirected = AimMath.Redirect(ray.Origin, ray.Direction, cache.Position)
    if not redirected or not RollShot() then
        return nil
    end
    return table.pack(Ray.new(ray.Origin, redirected), select(2, ...))
end

local function SilentIndex(self, key)
    if self ~= Mouse then
        return nil
    end
    if key ~= "Hit" and key ~= "Target" then
        return nil
    end
    local cache = FreshSilent()
    if not cache then
        return nil
    end
    if not RollShot() then
        return nil
    end
    if key == "Hit" then
        return CFrame.new(cache.Position)
    end
    if key == "Target" then
        return cache.Part
    end
    return nil
end

local function SilentStatus()
    local method = Config.SilentAim.Method
    if not Hooks.Supported then
        return false, "Silent aim is gated: this executor lacks hookmetamethod, getnamecallmethod, checkcaller or newcclosure."
    end
    if not method then
        return false, "Silent aim is gated: no shot method is selected."
    end
    if not VALID_METHODS[method] then
        return false, "Silent aim is gated: Config.SilentAim.Method \"" .. tostring(method) .. "\" is not a supported method."
    end
    return true, "Silent aim method: " .. method
        .. (Config.SilentAim.CallerName and (" / caller: " .. Config.SilentAim.CallerName) or " / every caller")
end

local function OnNamecall(self, method, ...)
    if SilentSettings.Enabled and Config.SilentAim.Method and Config.SilentAim.Method ~= "MouseHit" then
        return SilentNamecall(self, method, ...)
    end
    return nil
end

local function OnIndex(self, key)
    local selected = Config.SilentAim.Method
    if SilentSettings.Enabled and (selected == "MouseHit" or selected == "Auto") then
        return SilentIndex(self, key)
    end
    return nil
end

--------------------------------------------------------------------------------
-- Loading screen
-- Progress follows the real startup steps. A safety timer closes it even if
-- startup errors partway, so it can never strand the screen.
--------------------------------------------------------------------------------
local Loading = {}
Loading.__index = Loading

local LOADING_SAFETY_SECONDS = 12
local LOADING_STEP_SECONDS = 0.25
local BANNER_FILE = "femboyhub_banner.png"

local function ResolveBannerAsset(url)
    if type(url) ~= "string" or url == "" then
        return nil
    end
    if type(writefile) ~= "function" or type(getcustomasset) ~= "function" then
        return nil
    end
    local ok, asset = pcall(function()
        local body = game:HttpGet(url)
        writefile(BANNER_FILE, body)
        return getcustomasset(BANNER_FILE)
    end)
    if ok and type(asset) == "string" and asset ~= "" then
        return asset
    end
    return nil
end

function Loading.new(guiParent, bannerUrl)
    local self = setmetatable({}, Loading)

    self.Gui = New("ScreenGui", {
        Name = "FemboyHubLoading",
        ResetOnSpawn = false,
        IgnoreGuiInset = true,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        DisplayOrder = 100,
        Parent = guiParent,
    })

    self.Root = New("CanvasGroup", {
        Parent = self.Gui,
        Size = UDim2.fromScale(1, 1),
        BackgroundColor3 = Color3.fromRGB(10, 7, 16),
        BorderSizePixel = 0,
        GroupTransparency = 0,
    })

    self.Banner = New("ImageLabel", {
        Parent = self.Root,
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        ScaleType = Enum.ScaleType.Crop,
        Visible = false,
        ZIndex = 1,
    })

    self.Title = New("TextLabel", {
        Parent = self.Root,
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.4),
        Size = UDim2.fromOffset(320, 64),
        BackgroundTransparency = 1,
        RichText = true,
        Text = 'Femboy <font color="rgb(255,130,200)">Hub</font>',
        TextColor3 = Theme.Text,
        Font = Enum.Font.GothamBold,
        TextSize = 44,
        ZIndex = 2,
    })

    self.Subtitle = New("TextLabel", {
        Parent = self.Root,
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.4, 44),
        Size = UDim2.fromOffset(320, 20),
        BackgroundTransparency = 1,
        Text = "🌸  nya~ loading  🌸",
        TextColor3 = Theme.Dim,
        Font = Enum.Font.GothamMedium,
        TextSize = 14,
        ZIndex = 2,
    })

    local track = New("Frame", {
        Parent = self.Root,
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.62, 0),
        Size = UDim2.fromOffset(260, 8),
        BackgroundColor3 = Theme.Off,
        BorderSizePixel = 0,
        ZIndex = 3,
    }, { Corner(4) })
    self.Track = track

    self.Fill = New("Frame", {
        Parent = track,
        Size = UDim2.fromScale(0, 1),
        BackgroundColor3 = Theme.Accent,
        BorderSizePixel = 0,
        ZIndex = 4,
    }, { Corner(4) })

    self.Status = New("TextLabel", {
        Parent = self.Root,
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.62, 28),
        Size = UDim2.fromOffset(320, 20),
        BackgroundTransparency = 1,
        Text = "starting...",
        TextColor3 = Theme.Text,
        TextStrokeTransparency = 0.5,
        Font = Enum.Font.Gotham,
        TextSize = 14,
        ZIndex = 3,
    })

    -- Optional banner: fetched off-thread so it never delays startup.
    task.spawn(function()
        local asset = ResolveBannerAsset(bannerUrl)
        if asset and self.Gui then
            self.Banner.Image = asset
            self.Banner.Visible = true
            self.Title.Visible = false
            self.Subtitle.Visible = false
        end
    end)

    task.delay(LOADING_SAFETY_SECONDS, function()
        self:Close()
    end)

    return self
end

function Loading:Step(alpha, text)
    if not self.Gui then
        return
    end
    self.Status.Text = text
    Tween(self.Fill, 0.2, { Size = UDim2.fromScale(math.clamp(alpha, 0, 1), 1) })
    task.wait(LOADING_STEP_SECONDS)
end

function Loading:Finish()
    if not self.Gui then
        return
    end
    self:Step(1, "ready~ 🌸")
    local root = self.Root
    Tween(root, 0.4, { GroupTransparency = 1 })
    task.delay(0.45, function()
        self:Close()
    end)
end

function Loading:Close()
    if self.Gui then
        self.Gui:Destroy()
        self.Gui = nil
    end
end

--------------------------------------------------------------------------------
-- Bootstrap
--------------------------------------------------------------------------------
if getgenv then
    local env = getgenv()
    if env.FemboyHubUnload then
        pcall(env.FemboyHubUnload)
    end
end

local guiParent = ResolveGuiParent()
local loading = Loading.new(guiParent, Config.LoadingScreen.BannerUrl)
loading:Step(0.15, "checking executor support...")

local Library, libraryError = LoadLinoria()
if not Library then
    loading:Close()
    error("[FemboyHub] could not load LinoriaLib: " .. libraryError)
end

Library.AccentColor = Theme.Accent
Library.AccentColorDark = Library:GetDarkerColor(Theme.Accent)
Library.MainColor = Theme.Panel
Library.BackgroundColor = Theme.Bg
Library.OutlineColor = Theme.Off
Library.FontColor = Theme.Text

loading:Step(0.4, "building menu...")

local camera = workspace.CurrentCamera
local viewport = camera and camera.ViewportSize or Vector2.new(800, 450)
local window = Library:CreateWindow({
    Title = "Femboy Hub 🌸",
    Center = true,
    AutoShow = true,
    TabPadding = 8,
    MenuFadeTime = 0.2,
    Size = UDim2.fromOffset(
        math.clamp(viewport.X - 20, 320, 550),
        math.clamp(viewport.Y - 70, 300, 500)
    ),
})

local setLauncherOpen, destroyLauncher = CreateLauncher(guiParent, function()
    task.spawn(Library.Toggle, Library)
end)
-- follows the window, so the menu key and Hide menu update the label too
window.Holder:GetPropertyChangedSignal("Visible"):Connect(function()
    setLauncherOpen(window.Holder.Visible)
end)

local function Cleanup()
    loading:Close()
    destroyLauncher()
    Aim.Stop()
    Combat.Stop()
    Combat.StopBulletWatch()
    SilentSettings.Enabled = false
    Shared.OnNamecall = nil
    Shared.OnIndex = nil
    Esp.Stop()
    if getgenv then
        getgenv().FemboyHubUnload = nil
    end
end
Library:OnUnload(Cleanup)
if getgenv then
    getgenv().FemboyHubUnload = function()
        Library:Unload()
    end
end

-- Linoria fires some callbacks while elements are created; actions wait for this.
local menuReady = false
local savedFlags = {} -- { {flag, object} } for Save/LoadConfig

local function AddToggle(box, flag, text, default, callback)
    box:AddToggle(flag, { Text = text, Default = default, Callback = callback })
    table.insert(savedFlags, { flag = flag, object = Toggles[flag] })
end

-- Linoria rounds to decimals only, so the step is snapped here.
local function AddSlider(box, flag, text, minValue, maxValue, default, callback, step, rounding, suffix)
    box:AddSlider(flag, {
        Text = text,
        Min = minValue,
        Max = maxValue,
        Default = default,
        Rounding = rounding,
        Suffix = suffix,
        Callback = function(value)
            local snapped = math.floor((value - minValue) / step + 0.5) * step + minValue
            snapped = math.clamp(snapped, minValue, maxValue)
            if math.abs(snapped - value) > 1e-6 and Options[flag] then
                Options[flag]:SetValue(snapped)
                return
            end
            callback(snapped)
        end,
    })
    table.insert(savedFlags, { flag = flag, object = Options[flag] })
end

local function AddDropdown(box, flag, text, values, default, callback)
    box:AddDropdown(flag, { Text = text, Values = values, Default = default, Callback = callback })
    table.insert(savedFlags, { flag = flag, object = Options[flag] })
end

local loadingConfig, saveQueued = false, false

local function SaveConfig()
    if type(writefile) ~= "function" then
        return false
    end
    local data = {}
    for _, entry in ipairs(savedFlags) do
        data[entry.flag] = entry.object.Value
    end
    return (pcall(function()
        writefile(CONFIG_FILE, HttpService:JSONEncode(data))
    end))
end

local function QueueSave()
    if not menuReady or loadingConfig or saveQueued then
        return
    end
    saveQueued = true
    task.delay(0.6, function()
        saveQueued = false
        SaveConfig()
    end)
end

local function LoadConfig()
    if type(readfile) ~= "function" or type(isfile) ~= "function" then
        return false
    end
    local ok, data = pcall(function()
        if not isfile(CONFIG_FILE) then
            return nil
        end
        return HttpService:JSONDecode(readfile(CONFIG_FILE))
    end)
    if not ok or type(data) ~= "table" then
        return false
    end
    loadingConfig = true
    for _, entry in ipairs(savedFlags) do
        local value = data[entry.flag]
        if value ~= nil and typeof(value) == typeof(entry.object.Value) then
            pcall(entry.object.SetValue, entry.object, value)
        end
    end
    loadingConfig = false
    return true
end

local espTab = window:AddTab("ESP")
local espPlayers = espTab:AddLeftGroupbox("Players")
AddToggle(espPlayers, "esp.enabled", "ESP enabled", Settings.ESP, function(v) Settings.ESP = v end)
AddToggle(espPlayers, "esp.box", "Box", Settings.Box, function(v) Settings.Box = v end)
AddToggle(espPlayers, "esp.health", "Health bar + number", Settings.Health, function(v) Settings.Health = v end)
AddToggle(espPlayers, "esp.name", "Name", Settings.Name, function(v) Settings.Name = v end)
AddToggle(espPlayers, "esp.bounty", "Bounty bar + number", Settings.Bounty, function(v) Settings.Bounty = v end)

local espRange = espTab:AddRightGroupbox("Range")
AddSlider(espRange, "esp.maxDistance", "Max distance", 100, 3000, Settings.MaxDistance, function(v) Settings.MaxDistance = v end, 50, 0, " studs")
local bountyConfigured = Config.Bounty.Source ~= nil and Config.Bounty.Name ~= nil
espRange:AddLabel((bountyConfigured
    and ("Bounty source: " .. Config.Bounty.Source .. " / " .. Config.Bounty.Name
        .. (Config.Bounty.BarMax and (" / bar max " .. Config.Bounty.BarMax) or " / bar max unset (bar drawn full)"))
    or "Bounty source is UNSET. Fill Config.Bounty at the top of the script; the yellow bounty bar stays hidden until then."), true)

local aimTab = window:AddTab("Aim")
local aimbotBox = aimTab:AddLeftGroupbox("Aimbot")
AddToggle(aimbotBox, "aim.enabled", "Aimbot", AimSettings.Aimbot, function(v) AimSettings.Aimbot = v end)
AddToggle(aimbotBox, "aim.holdButton", "Hold AIM button (off = always aim)", AimSettings.HoldButton, function(v) AimSettings.HoldButton = v end)
AddToggle(aimbotBox, "aim.wallCheck", "Wall check", AimSettings.WallCheck, function(v) AimSettings.WallCheck = v end)
AddToggle(aimbotBox, "aim.showFov", "Show FOV circle", AimSettings.ShowFov, function(v) AimSettings.ShowFov = v end)
AddDropdown(aimbotBox, "aim.targetPart", "Target part", { "Head", "HumanoidRootPart" }, AimSettings.TargetPart, function(v) AimSettings.TargetPart = v end)
AddDropdown(aimbotBox, "aim.priority", "Target priority", { "Screen", "Distance", "Health" }, AimSettings.Priority, function(v) AimSettings.Priority = v end)
AddToggle(aimbotBox, "aim.teamCheck", "Team check (shared with Punch aura)", AimSettings.TeamCheck, function(v) AimSettings.TeamCheck = v end)
aimbotBox:AddLabel("Team check only has anyone to skip if this game actually assigns Teams; if it doesn't, the toggle has nothing to filter.", true)

local aimTuning = aimTab:AddRightGroupbox("Tuning")
AddSlider(aimTuning, "aim.fov", "FOV radius", 40, 400, AimSettings.FovRadius, function(v) AimSettings.FovRadius = v end, 5, 0, " px")
AddSlider(aimTuning, "aim.smoothing", "Smoothing (1 = snap)", 1, 20, AimSettings.Smoothing, function(v) AimSettings.Smoothing = v end, 1, 0, "")
AddSlider(aimTuning, "aim.distance", "Aim distance", 50, 1500, AimSettings.AimDistance, function(v) AimSettings.AimDistance = v end, 10, 0, " studs")
aimTuning:AddLabel("FOV, smoothing and distance are uncalibrated starting values. Tune them in game.", true)

local silentTab = window:AddTab("Silent Aim")
local silentBox = silentTab:AddLeftGroupbox("Silent aim")
local silentLabel

-- returns true only when the selected method has its hook in place
local function ArmSilentAim()
    local ready, reason = SilentStatus()
    if ready then
        local method = Config.SilentAim.Method
        local hooked = (method == "MouseHit" or InstallNamecallHook())
            and ((method ~= "MouseHit" and method ~= "Auto") or InstallIndexHook())
        if not hooked then
            ready, reason = false, "Silent aim is gated: the hook failed to install on this executor."
        end
    end
    silentLabel:SetText(reason)
    return ready
end

silentBox:AddToggle("silent.enabled", { Text = "Silent aim", Default = false, Callback = function(v)
    if v and not ArmSilentAim() then
        Toggles["silent.enabled"]:SetValue(false)
        return
    end
    SilentSettings.Enabled = v
end })
silentLabel = silentBox:AddLabel(select(2, SilentStatus()), true)
AddDropdown(silentBox, "silent.method", "Shot method",
    { "Auto", "Raycast", "FindPartOnRay", "FindPartOnRayWithIgnoreList", "FindPartOnRayWithWhitelist", "MouseHit" },
    Config.SilentAim.Method, function(v)
        Config.SilentAim.Method = v
        if SilentSettings.Enabled and not ArmSilentAim() then
            Toggles["silent.enabled"]:SetValue(false)
        else
            silentLabel:SetText(select(2, SilentStatus()))
        end
    end)
AddSlider(silentBox, "silent.hitChance", "Hit chance", 0, 100, SilentSettings.HitChance, function(v) SilentSettings.HitChance = v end, 1, 0, "%")

local silentTargeting = silentTab:AddRightGroupbox("Targeting")
AddToggle(silentTargeting, "silent.teamCheck", "Team check", SilentSettings.TeamCheck, function(v) SilentSettings.TeamCheck = v end)
AddToggle(silentTargeting, "silent.wallCheck", "Visibility check", SilentSettings.WallCheck, function(v) SilentSettings.WallCheck = v end)
AddToggle(silentTargeting, "silent.showFov", "Show FOV circle", SilentSettings.ShowFov, function(v) SilentSettings.ShowFov = v end)
AddDropdown(silentTargeting, "silent.targetPart", "Target part", { "Head", "HumanoidRootPart" }, SilentSettings.TargetPart, function(v) SilentSettings.TargetPart = v end)
AddDropdown(silentTargeting, "silent.priority", "Target selection", { "Distance", "Screen" }, SilentSettings.Priority, function(v) SilentSettings.Priority = v end)
AddSlider(silentTargeting, "silent.fov", "FOV radius", 40, 400, SilentSettings.FovRadius, function(v) SilentSettings.FovRadius = v end, 5, 0, " px")
AddSlider(silentTargeting, "silent.distance", "Max distance", 50, 1500, SilentSettings.AimDistance, function(v) SilentSettings.AimDistance = v end, 10, 0, " studs")

local combatTab = window:AddTab("Combat")
local punchBox = combatTab:AddLeftGroupbox("Punch aura")
AddToggle(punchBox, "combat.punch", "Punch aura", CombatSettings.PunchAura, function(v) CombatSettings.PunchAura = v end)
AddToggle(punchBox, "combat.punchFace", "Face target", CombatSettings.PunchFace, function(v) CombatSettings.PunchFace = v end)
AddToggle(punchBox, "combat.punchWall", "Wall check", CombatSettings.PunchWallCheck, function(v) CombatSettings.PunchWallCheck = v end)
punchBox:AddLabel("Needs a melee Tool equipped. This swings and faces the target automatically; it does not teleport you, so it only lands hits within the server's own real range, same as swinging by hand. Shares the Aim tab's Team check, and reuses the aimbot's current target first when one is already found and in range.", true)

local punchTuning = combatTab:AddRightGroupbox("Tuning")
AddSlider(punchTuning, "combat.punchRange", "Range", 2, 30, CombatSettings.PunchRange, function(v) CombatSettings.PunchRange = v end, 1, 0, " studs")
AddSlider(punchTuning, "combat.punchInterval", "Interval", 0.1, 2, CombatSettings.PunchInterval, function(v) CombatSettings.PunchInterval = v end, 0.1, 1, " s")
punchTuning:AddLabel("Range and interval are uncalibrated starting values. Tune them in game.", true)

local miscTab = window:AddTab("Misc")
local visualsBox = miscTab:AddLeftGroupbox("Gun color")
local gunColorLabel = visualsBox:AddLabel("Recolors the currently equipped tool. Cosmetic only; a texture-painted gun may not visibly change.", true)
visualsBox:AddLabel("Gun color"):AddColorPicker("misc.gunColor", {
    Default = Theme.Accent,
    Title = "Gun color",
    Callback = function(color)
        if not menuReady then
            return
        end
        local ok, err = Combat.RecolorGun(color)
        gunColorLabel:SetText(ok and "Gun recolored." or err)
    end,
})
visualsBox:AddButton("Reset gun color", function()
    Combat.ResetGunColor()
    gunColorLabel:SetText("Colors reset to original.")
end)

local bulletBox = miscTab:AddRightGroupbox("Bullet track")
bulletBox:AddLabel("Heuristic: trails any fast, unanchored part. Not a confirmed bullet format for this build, so false trails on thrown or launched objects are possible.", true)
AddToggle(bulletBox, "combat.bulletTrack", "Bullet track", false, function(v)
    CombatSettings.BulletTrack = v
    if v then
        Combat.StartBulletWatch()
    end
end)
AddSlider(bulletBox, "combat.bulletVelocity", "Velocity threshold", 10, 300, CombatSettings.BulletVelocity, function(v) CombatSettings.BulletVelocity = v end, 5, 0, " studs/s")
AddSlider(bulletBox, "combat.bulletLife", "Trail lifetime", 0.1, 2, CombatSettings.BulletTrailLife, function(v) CombatSettings.BulletTrailLife = v end, 0.1, 1, " s")
bulletBox:AddLabel("Trail color"):AddColorPicker("combat.bulletColor", {
    Default = CombatSettings.BulletColor,
    Title = "Trail color",
    Callback = function(color)
        CombatSettings.BulletColor = color
    end,
})
local bulletProbeLabel = bulletBox:AddLabel("Probe is off.", true)
bulletBox:AddButton("Probe fast parts (5s)", function()
    BulletProbe.Start(5)
    bulletProbeLabel:SetText("Probing for 5 seconds...")
    task.delay(5.2, function()
        bulletProbeLabel:SetText(BulletProbe.Summary())
    end)
end)

local hubBox = miscTab:AddLeftGroupbox("Hub")
hubBox:AddButton("Close menu", function() task.spawn(Library.Toggle, Library) end)
hubBox:AddButton("ESP diagnostics", function()
    Library:Notify("ESP diagnostics\n" .. Esp.Diagnose(), 12)
end)
hubBox:AddButton("Save settings now", function()
    Library:Notify(SaveConfig() and "Settings saved." or "Could not save: executor has no writefile.", 3)
end)
hubBox:AddButton("Unload Femboy Hub", function()
    Library:Unload()
end)
hubBox:AddLabel("Menu key"):AddKeyPicker("MenuKeybind", { Default = "RightShift", NoUI = true, Text = "Menu key" })
Library.ToggleKeybind = Options.MenuKeybind

Shared.OnNamecall = OnNamecall
Shared.OnIndex = OnIndex

loading:Step(0.7, "starting esp...")
Esp.Start(guiParent)
loading:Step(0.85, "starting aim...")
Aim.Start(guiParent)
Combat.Start()
local restored = LoadConfig()
-- OnChanged fires once on attach; menuReady is still false so nothing is written
for _, entry in ipairs(savedFlags) do
    entry.object:OnChanged(QueueSave)
end
menuReady = true
loading:Finish()
Library:Notify(restored and "Settings restored. Tap Close / Open or press the menu key." or "Ready. Tap Close / Open or press the menu key.", 4)
