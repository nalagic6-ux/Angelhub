--[[
    AngelHub | Free Version - Emergency Hamburg (Roblox) - PC + Mobile (Delta / Arceus X Neo style executors)
    UI library: WindUI (Footagesus)
    Tabs: AngelHub (Discord), Aimbot (+ Combat, Silent Aim), Gun (mods + hit sounds), Visual, Misc, Settings
    Discord: https://discord.gg/Zsnq3DtYR3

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
if env.AngelHub then
    warn("[AngelHub] Already loaded. Use Settings > Unload, then execute again.")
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
    Combat = {
        Priority = "Crosshair",   -- "Crosshair", "Distance" or "Lowest Health"
        OnlyTeam = "All",         -- "All" or the exact name of a team in game.Teams
        IgnoreFF = true,          -- skip targets that have a ForceField
        MinHealth = 0,            -- skip targets below this health (0 = off)
        Trigger = false, TriggerDelay = 70, TriggerRange = 300,
        TeamCheckAll = true,      -- never target your own team (aimbot, silent aim, triggerbot)
        SkipFriends = true,       -- never target Roblox friends
        Whitelist = "",           -- usernames / display names never targeted, comma separated
        WallSkipInvisible = true, -- wall check ignores nearly transparent / non-solid parts instead of treating them as walls
    },
    Cross = {
        Enabled = false, Size = 10, Gap = 5, Thick = 2, Color = Color3.fromRGB(110, 170, 255),
        Style = "Static",   -- "Static" or "Spin"
        SpinSpeed = 120,    -- degrees per second, clockwise
        Dot = false,        -- small dot in the center
    },
    Theme = { Accent = Color3.fromRGB(110, 170, 255), Watermark = true, AutoLoad = true },
    Keys = { Aimbot = "None", ESP = "None", Panic = "End" },
    Aimbot = {
        Enabled = false,
        Mode = IS_MOBILE and "Auto" or "Key (PC)",
        Key = "Right Mouse",
        Part = "Head",
        Strength = 30,       -- 1..100, share of the remaining angle closed per 1/60 s
        Prediction = 0,      -- milliseconds of target velocity added to the aim point
        Humanize = 25,       -- 0..100: reaction delay + aim wobble
        Sticky = true, Deadzone = 0, FillFOV = false, FillAlpha = 85,
        FOV = 120, ShowFOV = true, FOVColor = Color3.fromRGB(255, 255, 255),
        TeamCheck = false, WallCheck = true, MaxDistance = 500,
    },
    Silent = {
        Enabled = false, Part = "Head", HitChance = 80, Prediction = 0, FillFOV = false, FillAlpha = 85,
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
        VisCheck = false, VisColor = Color3.fromRGB(80, 255, 120), Arrows = false, HealthText = false,
        TracerOrigin = "Bottom", -- "Bottom", "Center" or "Top"
        RoleSource = "Team",     -- "Team", or PlayerAttr:<name> / CharAttr:<name> / PlayerValue:<name> / CharValue:<name>
        RoleRules = "",          -- "text=RRGGBB, text=RRGGBB": role names containing text get that color
        ShowRole = true,         -- role text in the info line under the player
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
        warn("[AngelHub] " .. name .. " error: " .. tostring(err))
        if notify then notify(name .. " error: " .. tostring(err), 8) end
    end
end

--------------------------------------------------------------------------------
-- Targeting helpers
--------------------------------------------------------------------------------
local AH = {
    DISCORD = "https://discord.gg/Zsnq3DtYR3",
    visCache = setmetatable({}, { __mode = "k" }),
    pickers = {},
    presets = {
        ["Angel Blue"] = Color3.fromRGB(110, 170, 255),
        ["Crimson"] = Color3.fromRGB(235, 60, 70),
        ["Purple Haze"] = Color3.fromRGB(160, 100, 255),
        ["Emerald"] = Color3.fromRGB(60, 220, 140),
        ["Sunset"] = Color3.fromRGB(255, 140, 60),
        ["Hot Pink"] = Color3.fromRGB(255, 90, 190),
        ["Snow"] = Color3.fromRGB(240, 240, 240),
    },
    presetNames = { "Angel Blue", "Crimson", "Purple Haze", "Emerald", "Sunset", "Hot Pink", "Snow" },
    fps = 60, markAccum = 0, triggerAt = nil, lastTrigger = 0,
    els = {}, binds = {}, mem = {}, delUntil = 0, cfgName = "",
    Http = game:GetService("HttpService"),
    keyNames = { "None", "X", "Z", "C", "V", "B", "G", "H", "J", "K", "L", "F5", "F6", "F7", "F8", "End", "Delete",
        "Insert", "Home", "PageUp", "PageDown" },
    friends = setmetatable({}, { __mode = "k" }), wlRaw = nil, wlSet = {},
    AIM_MODES = { "Auto", "While Touching", "Key (PC)", "On Fire or Scope", "Only On Fire", "Only On Scope" },
}

function AH.teamNames()
    local out = { "All" }
    local ok, teams = pcall(function() return game:GetService("Teams"):GetTeams() end)
    if ok and teams then
        for _, t in ipairs(teams) do table.insert(out, t.Name) end
    end
    return out
end

function AH.copyDiscord()
    if type(setclipboard) == "function" then
        pcall(setclipboard, AH.DISCORD)
        notify("Discord invite copied: " .. AH.DISCORD, 6)
    else
        notify("Discord: " .. AH.DISCORD, 10)
    end
end

-- One accent color drives ESP, aim FOV circle, crosshair, watermark and (best effort) the menu theme.
function AH.applyAccent(c, force)
    if AH.syncing and not force then return end
    if not force and os.clock() < (AH.noAccentUntil or 0) then return end
    if not force and c == S.Theme.Accent then return end
    S.Theme.Accent = c
    S.Visual.Color = c
    S.Aimbot.FOVColor = c
    S.Cross.Color = c
    if AH.markStroke then AH.markStroke.Color = c end
    for _, el in pairs(AH.pickers) do pcall(function() el:Set(c) end) end
    if AH.windTheme then pcall(AH.windTheme, c) end
end

-- Friend status needs a network call, so it is fetched once per player in the background.
-- Until the answer arrives the player is treated as NOT a friend.
function AH.isFriend(plr)
    local v = AH.friends[plr]
    if v == nil then
        AH.friends[plr] = false
        task.spawn(function()
            local ok, res = pcall(function() return LocalPlayer:IsFriendsWith(plr.UserId) end)
            if ok then AH.friends[plr] = (res == true) end
        end)
        return false
    end
    return v
end

function AH.whitelisted(plr)
    local raw = S.Combat.Whitelist
    if raw ~= AH.wlRaw then
        AH.wlRaw = raw
        AH.wlSet = {}
        for name in string.gmatch(string.lower(tostring(raw)), "[^,;%s]+") do AH.wlSet[name] = true end
    end
    return AH.wlSet[string.lower(plr.Name)] == true or AH.wlSet[string.lower(plr.DisplayName)] == true
end

-- Role resolution (ESP) ---------------------------------------------------------
-- A "role" is whatever tells two players apart: the Roblox Team by default, or a value you pick from the
-- Role Probe output (Visual tab). Nothing here assumes where Emergency Hamburg stores SEK vs police vs civilian.
function AH.readValueObject(parent, name)
    if not parent then return nil end
    local o = parent:FindFirstChild(name)
    if o and o:IsA("ValueBase") then
        local ok, v = pcall(function() return o.Value end)
        if ok then return v end
    end
    return nil
end

-- Returns role text and where it came from: "custom", "team" or "none". Two return values: wrap the call
-- in parentheses when it is used as an argument in the middle of a list.
function AH.roleOf(plr)
    local src = S.Visual.RoleSource
    if type(src) == "string" and src ~= "Team" and src ~= "" then
        local kind, name = string.match(src, "^(%a+):(.+)$")
        if kind and name then
            name = string.match(name, "^%s*(.-)%s*$")
            local v
            if kind == "PlayerAttr" then
                v = plr:GetAttribute(name)
            elseif kind == "CharAttr" then
                v = plr.Character and plr.Character:GetAttribute(name)
            elseif kind == "PlayerValue" then
                v = AH.readValueObject(plr, name)
            elseif kind == "CharValue" then
                v = AH.readValueObject(plr.Character, name)
            end
            if v ~= nil and v ~= false and tostring(v) ~= "" then
                return tostring(v), "custom"
            end
        end
    end
    if plr.Team ~= nil then return plr.Team.Name, "team" end
    return "No team", "none"
end

function AH.roleRules()
    local raw = S.Visual.RoleRules
    if raw ~= AH.rulesRaw then
        AH.rulesRaw = raw
        AH.rules = {}
        for text, hex in string.gmatch(tostring(raw), "([^=,;]+)=%s*#?(%x%x%x%x%x%x)") do
            text = string.lower(string.match(text, "^%s*(.-)%s*$"))
            if text ~= "" then
                table.insert(AH.rules, {
                    text,
                    Color3.fromRGB(tonumber(string.sub(hex, 1, 2), 16), tonumber(string.sub(hex, 3, 4), 16),
                        tonumber(string.sub(hex, 5, 6), 16)),
                })
            end
        end
    end
    return AH.rules
end

-- Color for a player: your own rule first, then the Team color, then a stable color derived from the role text.
-- nil means "use the normal ESP color".
function AH.roleColor(plr)
    local role, kind = AH.roleOf(plr)
    local lower = string.lower(role)
    for _, r in ipairs(AH.roleRules()) do
        if string.find(lower, r[1], 1, true) then return r[2] end
    end
    if kind == "team" then return plr.TeamColor.Color end
    if kind == "custom" then
        local h = 0
        for i = 1, #lower do h = (h * 31 + string.byte(lower, i)) % 360 end
        return Color3.fromHSV(h / 360, 0.75, 1)
    end
    return nil
end

-- ESP team check: hides players whose role equals yours (never when either side has no role at all).
function AH.sameRole(plr)
    local a, ka = AH.roleOf(plr)
    local b, kb = AH.roleOf(LocalPlayer)
    return ka ~= "none" and kb ~= "none" and a == b
end

-- Dumps what the game exposes about every player so the real SEK / police / civilian marker can be found.
function AH.roleProbe()
    local lines = {}
    local function add(s) table.insert(lines, s) end
    local function short(v)
        local s = tostring(v)
        if #s > 80 then s = string.sub(s, 1, 80) .. "..." end
        return s
    end
    local function attrs(inst, label)
        if not inst then return end
        local ok, all = pcall(function() return inst:GetAttributes() end)
        if not ok or type(all) ~= "table" then return end
        local names = {}
        for k in pairs(all) do table.insert(names, k) end
        table.sort(names)
        for i = 1, math.min(#names, 40) do
            add(string.format("    %s attribute %s = %s", label, names[i], short(all[names[i]])))
        end
    end
    local function values(inst, label)
        if not inst then return end
        local n = 0
        for _, c in ipairs(inst:GetChildren()) do
            if c:IsA("ValueBase") then
                n = n + 1
                if n > 40 then break end
                local ok, v = pcall(function() return c.Value end)
                add(string.format("    %s value %s (%s) = %s", label, c.Name, c.ClassName, ok and short(v) or "?"))
            end
        end
    end

    add("AngelHub Role Probe | PlaceId " .. tostring(game.PlaceId) .. " | " .. os.date("%Y-%m-%d %H:%M:%S"))
    add("Current RoleSource: " .. tostring(S.Visual.RoleSource) .. " | RoleRules: " .. tostring(S.Visual.RoleRules))

    local okT, teams = pcall(function() return game:GetService("Teams"):GetTeams() end)
    add("Teams:")
    if okT and teams and #teams > 0 then
        for _, t in ipairs(teams) do
            add(string.format("  %s | color %s | %d player(s)", t.Name, tostring(t.TeamColor), #t:GetPlayers()))
        end
    else
        add("  (none found)")
    end

    local all = Players:GetPlayers()
    local custom, shown = 0, 0
    add("Players:")
    for _, plr in ipairs(all) do
        shown = shown + 1
        if shown > 40 then
            add("  ... more players not listed (cap 40)")
            break
        end
        local role, kind = AH.roleOf(plr)
        if kind == "custom" then custom = custom + 1 end
        add(string.format("[%s] display=%s team=%s teamColor=%s | resolved role=%s (%s)%s", plr.Name, plr.DisplayName,
            plr.Team and plr.Team.Name or "nil", tostring(plr.TeamColor), role, kind,
            plr == LocalPlayer and " <-- you" or ""))
        attrs(plr, "player")
        values(plr, "player")
        values(plr:FindFirstChild("leaderstats"), "leaderstats")
        local char = plr.Character
        if char then
            attrs(char, "char")
            values(char, "char")
            local shirt = char:FindFirstChildOfClass("Shirt")
            local pants = char:FindFirstChildOfClass("Pants")
            if shirt then add("    shirt " .. short(shirt.ShirtTemplate)) end
            if pants then add("    pants " .. short(pants.PantsTemplate)) end
            local acc = {}
            for _, c in ipairs(char:GetChildren()) do
                if c:IsA("Accessory") and #acc < 12 then table.insert(acc, c.Name) end
            end
            if #acc > 0 then add("    accessories " .. table.concat(acc, ", ")) end
            local tool = char:FindFirstChildOfClass("Tool")
            if tool then add("    held tool " .. tool.Name) end
            local texts = 0
            for _, d in ipairs(char:GetDescendants()) do
                if texts < 6 and (d:IsA("TextLabel") or d:IsA("TextButton")) and d.Text ~= "" then
                    texts = texts + 1
                    add(string.format("    gui text '%s' (in %s)", short(d.Text),
                        d:FindFirstAncestorWhichIsA("BillboardGui") and "BillboardGui" or "other"))
                end
            end
        else
            add("    (no character)")
        end
    end
    add(string.format("RoleSource resolved a custom role for %d of %d player(s).", custom, #all))
    return table.concat(lines, "\n")
end

local function isAlive(char)
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    return (hum ~= nil and hum.Health > 0), hum
end

local function isEnemy(plr, teamCheck, combat)
    if plr == LocalPlayer then return false end
    local C = S.Combat
    -- same Team by default; follows the Role Source (Visual tab) when you set one
    if (teamCheck or (combat and C.TeamCheckAll)) and AH.sameRole(plr) then
        return false
    end
    if combat then
        if C.SkipFriends and AH.isFriend(plr) then return false end
        if C.Whitelist ~= "" and AH.whitelisted(plr) then return false end
        local only = C.OnlyTeam
        if only ~= "All" and not (plr.Team ~= nil and plr.Team.Name == only) then return false end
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

AH.wallCache = setmetatable({}, { __mode = "k" })

-- Line of sight from the camera to `part`. A hit on the target's own character counts as visible. With
-- Combat.WallSkipInvisible on, nearly transparent or non-solid parts (zones, invisible helpers) are skipped
-- instead of counting as walls. Cached for 50 ms per part so many players do not mean many raycasts per frame.
local function isVisible(part)
    local now = os.clock()
    local cached = AH.wallCache[part]
    if cached and now - cached.t < 0.05 then return cached.v end

    local target = part.Parent
    if not target then return false end
    local origin = Camera.CFrame.Position
    local ignore = { Camera }
    if LocalPlayer.Character then table.insert(ignore, LocalPlayer.Character) end
    local skip = S.Combat.WallSkipInvisible
    local visible = true
    inInternal = true
    for _ = 1, 6 do
        rayParams.FilterDescendantsInstances = ignore
        -- plain call (not ':'), so the __namecall hook is not even involved
        local ok, result = pcall(Workspace.Raycast, Workspace, origin, part.Position - origin, rayParams)
        if not ok or result == nil then break end
        local hit = result.Instance
        if hit:IsDescendantOf(target) then break end
        local passable = false
        if skip then
            local okP, p = pcall(function() return hit.Transparency >= 0.9 or not hit.CanCollide end)
            passable = okP and p == true
        end
        if not passable then
            visible = false
            break
        end
        table.insert(ignore, hit)
    end
    inInternal = false
    AH.wallCache[part] = { t = now, v = visible }
    return visible
end

local function partOf(plr, partName, teamCheck)
    if not isEnemy(plr, teamCheck, true) then return nil end
    local char = plr.Character
    if not char then return nil end
    local alive, hum = isAlive(char)
    if not alive then return nil end
    if hum.Health < S.Combat.MinHealth then return nil end
    if S.Combat.IgnoreFF and char:FindFirstChildOfClass("ForceField") then return nil end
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

AH.SMART = { "Head", "Torso", "HumanoidRootPart" }

-- Returns (part, pixelDistance) for the best visible body part of one player, or nil.
-- "Smart" tries head, then torso, then root, so a covered head falls back to an exposed body.
local function evalPlayer(plr, point, cfg, fov)
    local names = (cfg.Part == "Smart") and AH.SMART or { cfg.Part }
    for _, name in ipairs(names) do
        local part = partOf(plr, name, cfg.TeamCheck)
        if part then
            local d = checkPart(part, point, fov, cfg.WallCheck, cfg.MaxDistance)
            if d then return part, d end
        end
    end
    return nil
end

local function getClosestTarget(point, cfg, fov)
    local best, bestPlr, bestScore = nil, nil, math.huge
    local prio = S.Combat.Priority
    local camPos = Camera.CFrame.Position
    for _, plr in ipairs(Players:GetPlayers()) do
        local part, d = evalPlayer(plr, point, cfg, fov)
        if part then
            local score = d
            if prio == "Distance" then
                score = (part.Position - camPos).Magnitude
            elseif prio == "Lowest Health" then
                local hum = part.Parent and part.Parent:FindFirstChildOfClass("Humanoid")
                score = hum and hum.Health or math.huge
            end
            if score < bestScore then best, bestPlr, bestScore = part, plr, score end
        end
    end
    return best, bestPlr
end

-- state = { Player = <locked player or nil> }
local function acquire(state, point, cfg, sticky, fov)
    if sticky and state.Player then
        local part = evalPlayer(state.Player, point, cfg, fov * 1.4)
        if part then return part end
        state.Player = nil
    end
    local part, plr = getClosestTarget(point, cfg, fov)
    state.Player = plr
    return part
end

local function predicted(part, ms)
    if ms <= 0 then return part.Position end
    local offset = part.AssemblyLinearVelocity * (ms / 1000)
    if offset.Magnitude > 15 then offset = offset.Unit * 15 end -- teleports / vehicles must not fling the aim point
    return part.Position + offset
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
        Update = function(visible, pos, radius, color, fillAlpha)
            f.Visible = visible
            f.Position = UDim2.fromOffset(pos.X, pos.Y)
            f.Size = UDim2.fromOffset(radius * 2, radius * 2)
            stroke.Color = color
            if fillAlpha then
                f.BackgroundColor3 = color
                f.BackgroundTransparency = math.clamp(fillAlpha / 100, 0, 1)
            else
                f.BackgroundTransparency = 1
            end
        end,
        Remove = function() pcall(function() f:Destroy() end) end,
    }
end

local AimCircle = newFOVCircle()
local SilentCircle = newFOVCircle()

-- The four bars live inside one root frame; spinning rotates the root, so the motion is smooth
-- (no per-bar pixel rounding).
AH.crossRoot = Instance.new("Frame")
AH.crossRoot.Name = randName()
AH.crossRoot.AnchorPoint = Vector2.new(0.5, 0.5)
AH.crossRoot.BackgroundTransparency = 1
AH.crossRoot.BorderSizePixel = 0
AH.crossRoot.Visible = false
AH.crossRoot.Parent = Overlay

AH.crossLines = {}
for i = 1, 4 do
    local f = Instance.new("Frame")
    f.Name = randName()
    f.BorderSizePixel = 0
    f.AnchorPoint = Vector2.new(0.5, 0.5)
    f.Parent = AH.crossRoot
    AH.crossLines[i] = f
end

AH.crossDot = Instance.new("Frame")
AH.crossDot.Name = randName()
AH.crossDot.BorderSizePixel = 0
AH.crossDot.AnchorPoint = Vector2.new(0.5, 0.5)
AH.crossDot.Size = UDim2.fromOffset(4, 4)
AH.crossDot.Visible = false
do
    local dotCorner = Instance.new("UICorner")
    dotCorner.CornerRadius = UDim.new(1, 0)
    dotCorner.Parent = AH.crossDot
end
AH.crossDot.Parent = AH.crossRoot

do
    local m = Instance.new("TextLabel")
    m.Name = randName()
    m.AnchorPoint = Vector2.new(0.5, 0)
    m.Position = UDim2.new(0.5, 0, 0, 6)
    m.AutomaticSize = Enum.AutomaticSize.X
    m.Size = UDim2.fromOffset(0, 24)
    m.BackgroundColor3 = Color3.fromRGB(15, 15, 20)
    m.BackgroundTransparency = 0.2
    m.BorderSizePixel = 0
    m.TextColor3 = Color3.new(1, 1, 1)
    m.Font = Enum.Font.GothamBold
    m.TextSize = 13
    m.Text = "AngelHub | Free Version | discord.gg/Zsnq3DtYR3"
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 6)
    corner.Parent = m
    local pad = Instance.new("UIPadding")
    pad.PaddingLeft = UDim.new(0, 10)
    pad.PaddingRight = UDim.new(0, 10)
    pad.Parent = m
    local stroke = Instance.new("UIStroke")
    stroke.Thickness = 1.5
    stroke.Color = S.Theme.Accent
    stroke.Parent = m
    m.Parent = Overlay
    AH.mark = m
    AH.markStroke = stroke
end

function AH.stepUI(dt)
    local X = S.Cross
    local fov = Camera.FieldOfView
    if not AH.fovBase or fov > AH.fovBase then
        AH.fovBase = fov
    else
        AH.fovBase = AH.fovBase + (fov - AH.fovBase) * math.min(dt * 0.01, 1)
    end
    local vs = Camera.ViewportSize
    local cx, cy = vs.X / 2, vs.Y / 2
    local off = X.Gap + X.Size / 2
    local R = X.Gap + X.Size + X.Thick + 2 -- half the side of the root frame, large enough for every bar
    local root = AH.crossRoot
    root.Visible = X.Enabled
    if X.Enabled then
        if X.Style == "Spin" then
            AH.spinAngle = ((AH.spinAngle or 0) + dt * X.SpinSpeed) % 360
        else
            AH.spinAngle = 0
        end
        root.Position = UDim2.fromOffset(cx, cy)
        root.Size = UDim2.fromOffset(R * 2, R * 2)
        root.Rotation = AH.spinAngle
        local specs = {
            { 0, -off, X.Thick, X.Size }, { 0, off, X.Thick, X.Size },
            { -off, 0, X.Size, X.Thick }, { off, 0, X.Size, X.Thick },
        }
        for i, f in ipairs(AH.crossLines) do
            local s = specs[i]
            f.Position = UDim2.fromOffset(R + s[1], R + s[2])
            f.Size = UDim2.fromOffset(s[3], s[4])
            f.BackgroundColor3 = X.Color
            f.Visible = true
        end
        AH.crossDot.Position = UDim2.fromOffset(R, R)
        AH.crossDot.BackgroundColor3 = X.Color
        AH.crossDot.Visible = X.Dot
    end
    AH.mark.Visible = S.Theme.Watermark
    AH.fps = AH.fps * 0.9 + (1 / math.max(dt, 1 / 240)) * 0.1
    AH.markAccum = AH.markAccum + dt
    if AH.markAccum >= 0.5 then
        AH.markAccum = 0
        AH.mark.Text = string.format("AngelHub | Free Version | %d FPS | discord.gg/Zsnq3DtYR3", math.floor(AH.fps))
    end
end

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
    if mode == "Only On Fire" then return AH.firing() end
    if mode == "Only On Scope" then return AH.scoped() end
    if mode == "On Fire or Scope" then return AH.firing() or AH.scoped() end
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
    -- The aim key is taken even when the game already used the input (many shooters bind scope / interact keys
    -- through ContextActionService and mark them processed). Not while typing, and not for left-click on a GUI.
    if matchesAimKey(input) and not UserInputService:GetFocusedTextBox()
        and (not processed or t ~= Enum.UserInputType.MouseButton1) then
        aimHeld = true
    end
    if processed then return end
    if t == Enum.UserInputType.Touch and not activeTouches[input] then
        activeTouches[input] = true
        touchCount = touchCount + 1
    end
end))
track(UserInputService.InputEnded:Connect(function(input)
    if activeTouches[input] then
        activeTouches[input] = nil
        touchCount = math.max(touchCount - 1, 0)
    end
    if matchesAimKey(input) then aimHeld = false end
end))
track(UserInputService.WindowFocusReleased:Connect(releaseAim))

-- Fire / scope detection (heuristic, see status notes):
--   firing = left mouse held (not over a GUI) OR the equipped Tool is Activated (covers mobile fire buttons)
--   scoped = right mouse held OR camera FOV dropped >= 10% below its recent maximum
AH.lmb, AH.rmb, AH.toolActive, AH.fireUntil = false, false, false, 0
AH.toolConns, AH.boundTools = {}, setmetatable({}, { __mode = "k" })

function AH.firing()
    return AH.lmb or AH.toolActive or os.clock() < AH.fireUntil
end

function AH.scoped()
    if AH.rmb then return true end
    local base = AH.fovBase
    return base ~= nil and Camera ~= nil and Camera.FieldOfView < base * 0.9
end

track(UserInputService.InputBegan:Connect(function(input, processed)
    -- right mouse (scope) is read even when the game consumed it; left mouse still ignores GUI clicks
    if processed and input.UserInputType ~= Enum.UserInputType.MouseButton2 then return end
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        AH.lmb = true
    elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
        AH.rmb = true
    end
end))
track(UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        if AH.lmb then AH.fireUntil = os.clock() + 0.2 end
        AH.lmb = false
    elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
        AH.rmb = false
    end
end))
track(UserInputService.WindowFocusReleased:Connect(function()
    AH.lmb, AH.rmb = false, false
end))

function AH.bindChar(char)
    for _, c in ipairs(AH.toolConns) do pcall(function() c:Disconnect() end) end
    AH.toolConns = {}
    AH.boundTools = setmetatable({}, { __mode = "k" })
    AH.toolActive = false
    local function bindTool(t)
        if not t:IsA("Tool") or AH.boundTools[t] then return end
        AH.boundTools[t] = true
        table.insert(AH.toolConns, t.Activated:Connect(function() AH.toolActive = true end))
        table.insert(AH.toolConns, t.Deactivated:Connect(function()
            AH.toolActive = false
            AH.fireUntil = os.clock() + 0.2
        end))
    end
    for _, ch in ipairs(char:GetChildren()) do bindTool(ch) end
    table.insert(AH.toolConns, char.ChildAdded:Connect(bindTool))
    table.insert(AH.toolConns, char.ChildRemoved:Connect(function(ch)
        if ch:IsA("Tool") then AH.toolActive = false end
    end))
end
track(LocalPlayer.CharacterAdded:Connect(AH.bindChar))
if LocalPlayer.Character then AH.bindChar(LocalPlayer.Character) end

track(UserInputService.InputBegan:Connect(function(input, processed)
    if processed or input.UserInputType ~= Enum.UserInputType.Keyboard then return end
    local K, name = S.Keys, input.KeyCode.Name
    if K.Panic ~= "None" and name == K.Panic then
        AH.panicToggle()
    elseif K.Aimbot ~= "None" and name == K.Aimbot then
        AH.flip("aim_enabled", S.Aimbot, "Enabled", "Aimbot")
    elseif K.ESP ~= "None" and name == K.ESP then
        AH.flip("esp_enabled", S.Visual, "Enabled", "ESP")
    end
end))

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
        warn("[AngelHub] Hook install failed: " .. tostring(err))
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
function AH.newArrow()
    local t = Drawing.new("Triangle")
    t.Filled = true
    t.Thickness = 1
    t.Visible = false
    return t
end

-- Off-screen indicator: arrow on a circle around the screen center, pointing at the enemy.
function AH.drawArrow(o, worldPos, color, vp)
    local rel = Camera.CFrame:PointToObjectSpace(worldPos)
    local dir = Vector2.new(rel.X, -rel.Y)
    if dir.Magnitude < 1e-3 then dir = Vector2.new(0, 1) end
    dir = dir.Unit
    local center = Vector2.new(vp.X / 2, vp.Y / 2)
    local tip = center + dir * (math.min(vp.X, vp.Y) * 0.42)
    local back = tip - dir * 16
    local perp = Vector2.new(-dir.Y, dir.X) * 8
    local a = o.Arrow
    a.PointA, a.PointB, a.PointC = tip, back + perp, back - perp
    a.Color = color
    a.Visible = true
end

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
local ESP_SINGLE = { "Box", "Fill", "Name", "Info", "Health", "HealthBack", "Tracer", "HeadDot", "Arrow" }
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
        Health = line(2), HealthBack = line(4), Tracer = line(1), HeadDot = headDot, Arrow = AH.newArrow(),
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
    if not V.Enabled or plr == LocalPlayer then return nil end
    if V.TeamCheck and AH.sameRole(plr) then return nil end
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
    local behind = top.Z <= 0 or bottom.Z <= 0
    local offscreen = behind or top.X < 0 or top.X > viewport.X or top.Y < 0 or top.Y > viewport.Y
    if behind or (V.Arrows and offscreen) then
        hideESP(o)
        if V.Arrows and offscreen then AH.drawArrow(o, root.Position, color, viewport) end
        return
    end
    o.Arrow.Visible = false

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
    if V.ShowRole then table.insert(infoParts, (AH.roleOf(plr))) end
    if V.HealthText then table.insert(infoParts, string.format("%d HP", math.floor(hum.Health))) end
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
    if V.ShowRole then table.insert(parts, (AH.roleOf(plr))) end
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
            if V.UseTeamColor then color = AH.roleColor(plr) or color end
            if char and V.VisCheck then color = AH.pickColor(plr, head, color) end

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
    AimCircle.Update(A.ShowFOV, point, eff(A.FOV, SAFE.AimFOV), A.FOVColor, A.FillFOV and A.FillAlpha or nil)
    SilentCircle.Update(Si.ShowFOV, point, eff(Si.FOV, SAFE.SilentFOV), Si.FOVColor, Si.FillFOV and Si.FillAlpha or nil)
end

local function stepAimbot(point, dt)
    local A = S.Aimbot
    if not (A.Enabled and isAiming()) or UserInputService:GetFocusedTextBox() then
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
    local owner = part.Parent -- track the character, so a Smart part switch does not restart the reaction delay
    if owner ~= lastAimPart then
        lastAimPart = owner
        aimAcquiredAt = now
    end
    local h = math.clamp(A.Humanize, 0, 100) / 100
    if now - aimAcquiredAt < h * 0.25 then return end -- human-like reaction delay

    local pos = predicted(part, A.Prediction)
    if A.Deadzone > 0 then
        local sp = Camera:WorldToViewportPoint(pos)
        if (Vector2.new(sp.X, sp.Y) - point).Magnitude < A.Deadzone then return end
    end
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

function AH.pickColor(plr, head, base)
    local now = os.clock()
    local e = AH.visCache[plr]
    if not e or now - e.t > 0.12 then
        e = { t = now, v = isVisible(head) }
        AH.visCache[plr] = e
    end
    return e.v and S.Visual.VisColor or base
end

-- Triggerbot: clicks when the crosshair ray hits a valid enemy, after a randomized delay.
-- Needs the executor's mouse1click; blocked while Safe Mode is on.
function AH.stepTrigger(point)
    local C = S.Combat
    if not C.Trigger or S.Safe.Enabled or UserInputService:GetFocusedTextBox() then
        AH.triggerAt = nil
        return
    end
    if type(mouse1click) ~= "function" then
        if not AH.noClickWarned then
            AH.noClickWarned = true
            if notify then notify("Triggerbot needs mouse1click, which this executor does not provide.", 7) end
        end
        return
    end
    local ignore = { Camera }
    if LocalPlayer.Character then table.insert(ignore, LocalPlayer.Character) end
    rayParams.FilterDescendantsInstances = ignore
    inInternal = true
    local ok, result = pcall(function()
        local ray = Camera:ViewportPointToRay(point.X, point.Y)
        return Workspace:Raycast(ray.Origin, ray.Direction * C.TriggerRange, rayParams)
    end)
    inInternal = false

    local valid = false
    if ok and result then
        local model = result.Instance:FindFirstAncestorOfClass("Model")
        local plr = model and Players:GetPlayerFromCharacter(model)
        if plr and isEnemy(plr, S.Aimbot.TeamCheck, true) then
            local alive, hum = isAlive(model)
            valid = alive and hum.Health >= C.MinHealth
                and not (C.IgnoreFF and model:FindFirstChildOfClass("ForceField") ~= nil)
        end
    end
    if not valid then
        AH.triggerAt = nil
        return
    end
    local now = os.clock()
    if not AH.triggerAt then
        AH.triggerAt = now + (C.TriggerDelay / 1000) * (0.8 + math.random() * 0.4)
    elseif now >= AH.triggerAt and now - AH.lastTrigger >= 0.12 then
        AH.lastTrigger = now
        AH.triggerAt = nil
        lastFire = now
        pcall(mouse1click)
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
    safe("triggerbot", AH.stepTrigger, point)
    safe("overlay ui", AH.stepUI, dt)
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
    if on and not S.Misc.FOV and Camera then AH.origFOV = Camera.FieldOfView end
    S.Misc.FOV = on
    if not on and Camera then Camera.FieldOfView = AH.origFOV or 70 end
end

--------------------------------------------------------------------------------
-- Unload (single cleanup path)
--------------------------------------------------------------------------------
local function Unload()
    if Unloaded then return end
    Unloaded = true
    if AH.saveUser and Window and not AH.panicSnap then pcall(AH.saveUser, "_last") end

    S.Aimbot.Enabled = false
    S.Combat.Trigger = false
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
    for _, c in ipairs(AH.toolConns) do pcall(function() c:Disconnect() end) end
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
    if S.Misc.FOV and Camera then Camera.FieldOfView = AH.origFOV or 70 end

    if Window then pcall(function() Window:Destroy() end) end
    env.AngelHub = nil
end

env.AngelHub = { Unload = Unload }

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
    warn("[AngelHub] " .. msg)
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", { Title = "AngelHub", Text = msg, Duration = 10 })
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
        WindUI:Notify({ Title = "AngelHub", Content = content, Duration = duration or 4 })
    end)
end

local okWin, winOrErr = pcall(function()
    return WindUI:CreateWindow({
        Title = "AngelHub | Free Version",
        Icon = "crosshair",
        Author = "Emergency Hamburg",
        Folder = "AngelHub",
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
pcall(function() Config = Window.ConfigManager:CreateConfig("AngelHub") end)

-- Best effort: WindUI AddTheme/SetTheme argument shapes are UNVERIFIED for your WindUI build (pcall-guarded).
function AH.windTheme(c)
    local name = "AngelHub Custom"
    WindUI:AddTheme({
        Name = name, Accent = c,
        Dialog = Color3.fromRGB(20, 20, 26), Outline = c,
        Text = Color3.fromRGB(255, 255, 255), Placeholder = Color3.fromRGB(150, 150, 160),
        Background = Color3.fromRGB(14, 14, 18), Button = Color3.fromRGB(38, 38, 46), Icon = c,
    })
    WindUI:SetTheme(name)
end

-- UI helpers: one place that touches WindUI element APIs
local function register(flag, element, setter)
    if element then AH.els[flag] = { el = element, bind = setter and AH.binds[setter] or nil } end
    if Config and element then
        pcall(function() Config:Register(flag, element) end)
    end
end

local function section(tab, title)
    pcall(function() tab:Section({ Title = title }) end)
end

local function bind(tbl, key)
    local fn = function(v) tbl[key] = v end
    AH.binds[fn] = { tbl = tbl, key = key }
    return fn
end

-- Every element is created inside a guard: one bad WindUI call must not abort the rest of the menu.
local uiErrors = {}
local function uiGuard(what, fn)
    local ok, res = pcall(fn)
    if not ok then
        table.insert(uiErrors, what .. ": " .. tostring(res))
        warn("[AngelHub] UI element failed (" .. what .. "): " .. tostring(res))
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
    register(flag, el, setter)
    return el
end

-- Toggle for a feature that Safe Mode blocks; tells the user instead of silently doing nothing.
local function riskyToggle(tab, flag, title, tbl, key, onSet)
    return toggle(tab, flag, title, false, function(v)
        tbl[key] = v
        if onSet then onSet(v) end
        if v and S.Safe.Enabled and not AH.syncing then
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
    register(flag, el, setter)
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
    register(flag, el, setter)
    return el
end

local function colorpicker(tab, flag, title, default, setter)
    local el = uiGuard("colorpicker " .. title, function()
        return tab:Colorpicker({
            Title = title, Default = default,
            Callback = function(c) setter(c) end,
        })
    end)
    register(flag, el, setter)
    return el
end

local function input(tab, flag, title, placeholder, default, setter)
    local el = uiGuard("input " .. title, function()
        return tab:Input({
            Title = title, Value = default, Placeholder = placeholder,
            Callback = function(v) setter(tostring(v or "")) end,
        })
    end)
    register(flag, el, setter)
    return el
end

local function button(tab, title, callback)
    uiGuard("button " .. title, function()
        return tab:Button({ Title = title, Callback = callback })
    end)
end

local PartList = { "Head", "Torso", "HumanoidRootPart", "Smart" }

-- Aimbot tab ------------------------------------------------------------------
AH.InfoTab = makeTab("AngelHub", "info")
section(AH.InfoTab, "AngelHub | Free Version - Discord: discord.gg/Zsnq3DtYR3")
button(AH.InfoTab, "Join our Discord: discord.gg/Zsnq3DtYR3 (tap to copy)", AH.copyDiscord)
section(AH.InfoTab, "Quick actions")
button(AH.InfoTab, "Panic: turn everything off (press again to restore)", function() AH.panicToggle() end)
button(AH.InfoTab, "Quick start: load the Legit preset", function() AH.loadBuiltin("Legit") end)
toggle(AH.InfoTab, "ui_watermark", "Show watermark (name, FPS, Discord)", S.Theme.Watermark, bind(S.Theme, "Watermark"))

local AimTab = makeTab("Aimbot", "crosshair")

section(AimTab, "Aimbot")
toggle(AimTab, "aim_enabled", "Enable Aimbot", false, function(v)
    S.Aimbot.Enabled = v
    if not v then aimState.Player = nil end
end)
dropdown(AimTab, "aim_mode", "Aim Mode (Fire/Scope modes lock only while you shoot or aim down sights)",
    AH.AIM_MODES, S.Aimbot.Mode, function(v)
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
AH.pickers.aimfov = colorpicker(AimTab, "aim_fovcolor", "FOV Circle Color", S.Aimbot.FOVColor, bind(S.Aimbot, "FOVColor"))
toggle(AimTab, "aim_team", "Team Check (skip teammates)", S.Aimbot.TeamCheck, bind(S.Aimbot, "TeamCheck"))
toggle(AimTab, "aim_wall", "Wall Check", S.Aimbot.WallCheck, bind(S.Aimbot, "WallCheck"))
toggle(AimTab, "combat_wallskip", "Wall Check ignores invisible / non-solid parts (targets behind invisible zones count as visible)",
    S.Combat.WallSkipInvisible, bind(S.Combat, "WallSkipInvisible"))
slider(AimTab, "aim_dist", "Max Distance (studs)", 50, 2000, S.Aimbot.MaxDistance, bind(S.Aimbot, "MaxDistance"))

section(AimTab, "Combat (applies to Aimbot, Silent Aim and Triggerbot)")
toggle(AimTab, "combat_teamall", "Team Check: never target my own team (Aimbot, Silent Aim, Triggerbot)",
    S.Combat.TeamCheckAll, bind(S.Combat, "TeamCheckAll"))
toggle(AimTab, "combat_friends", "Skip my Roblox friends", S.Combat.SkipFriends, bind(S.Combat, "SkipFriends"))
input(AimTab, "combat_whitelist", "Whitelist: never target these players (names, comma separated)", "name1, name2",
    S.Combat.Whitelist, bind(S.Combat, "Whitelist"))
dropdown(AimTab, "combat_priority", "Target Priority", { "Crosshair", "Distance", "Lowest Health" },
    S.Combat.Priority, bind(S.Combat, "Priority"))
AH.teamDropdown = dropdown(AimTab, "combat_team", "Only target team", AH.teamNames(), S.Combat.OnlyTeam,
    bind(S.Combat, "OnlyTeam"))
button(AimTab, "Refresh team list", function()
    local ok = AH.teamDropdown and pcall(function() AH.teamDropdown:Refresh(AH.teamNames()) end)
    notify(ok and "Team list refreshed." or "Dropdown refresh unsupported in this WindUI build.", 4)
end)
toggle(AimTab, "combat_ff", "Ignore targets with ForceField", S.Combat.IgnoreFF, bind(S.Combat, "IgnoreFF"))
slider(AimTab, "combat_minhp", "Ignore targets below X HP (0 = off)", 0, 100, S.Combat.MinHealth,
    bind(S.Combat, "MinHealth"))
slider(AimTab, "aim_deadzone", "Aimbot Deadzone (px, stops jitter on target)", 0, 40, S.Aimbot.Deadzone,
    bind(S.Aimbot, "Deadzone"))
riskyToggle(AimTab, "combat_trigger", "Triggerbot (needs mouse1click; blocked in Safe Mode)", S.Combat, "Trigger",
    function() AH.triggerAt = nil end)
slider(AimTab, "combat_trigdelay", "Triggerbot delay (ms)", 0, 300, S.Combat.TriggerDelay,
    bind(S.Combat, "TriggerDelay"))
slider(AimTab, "combat_trigrange", "Triggerbot range (studs)", 20, 1000, S.Combat.TriggerRange,
    bind(S.Combat, "TriggerRange"))
toggle(AimTab, "aim_fillfov", "Fill Aimbot FOV circle (needs Show FOV Circle)", S.Aimbot.FillFOV, bind(S.Aimbot, "FillFOV"))
slider(AimTab, "aim_fillalpha", "Aimbot FOV fill transparency (%)", 0, 100, S.Aimbot.FillAlpha, bind(S.Aimbot, "FillAlpha"))
toggle(AimTab, "silent_fillfov", "Fill Silent Aim FOV circle (needs Show FOV Circle)", S.Silent.FillFOV, bind(S.Silent, "FillFOV"))
slider(AimTab, "silent_fillalpha", "Silent Aim FOV fill transparency (%)", 0, 100, S.Silent.FillAlpha, bind(S.Silent, "FillAlpha"))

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
    for _, l in ipairs(labels) do print("[AngelHub remote] " .. l) end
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
AH.pickers.esp = colorpicker(VisTab, "esp_color", "ESP Color", S.Visual.Color, bind(S.Visual, "Color"))
slider(VisTab, "esp_dist", "Max Distance (studs)", 100, 5000, S.Visual.MaxDistance, bind(S.Visual, "MaxDistance"))

section(VisTab, "Roles (SEK / police / civilian colors and team check)")
input(VisTab, "esp_rolesrc", "Role source: Team, or PlayerAttr:<name> / CharAttr:<name> / PlayerValue:<name> / CharValue:<name>",
    "Team", S.Visual.RoleSource, bind(S.Visual, "RoleSource"))
input(VisTab, "esp_rolerules", "Role colors (needs Use Team Color): text=RRGGBB pairs, e.g. sek=ff0000, polizei=0000ff",
    "role=RRGGBB, role=RRGGBB", S.Visual.RoleRules, bind(S.Visual, "RoleRules"))
toggle(VisTab, "esp_showrole", "Show role text under the player", S.Visual.ShowRole, bind(S.Visual, "ShowRole"))
button(VisTab, "Role Probe (prints + copies team / attributes / uniform data of everyone)", function()
    local ok, text = pcall(AH.roleProbe)
    if not ok then
        notify("Role Probe failed: " .. tostring(text), 8)
        return
    end
    print(text)
    if type(setclipboard) == "function" then pcall(setclipboard, text) end
    notify("Role Probe printed to the console" .. (type(setclipboard) == "function" and " and copied." or "."), 6)
end)

section(VisTab, "Extras")
toggle(VisTab, "esp_vischeck", "Color by visibility (visible vs behind wall)", S.Visual.VisCheck,
    bind(S.Visual, "VisCheck"))
colorpicker(VisTab, "esp_viscolor", "Visible Color", S.Visual.VisColor, bind(S.Visual, "VisColor"))
toggle(VisTab, "esp_arrows", "Off-screen arrows (Drawing mode)", S.Visual.Arrows, bind(S.Visual, "Arrows"))
toggle(VisTab, "esp_hptext", "Health number (Drawing mode)", S.Visual.HealthText, bind(S.Visual, "HealthText"))
toggle(VisTab, "cross_enabled", "Custom crosshair", S.Cross.Enabled, bind(S.Cross, "Enabled"))
dropdown(VisTab, "cross_style", "Crosshair style (Static / Spin)", { "Static", "Spin" }, S.Cross.Style,
    bind(S.Cross, "Style"))
slider(VisTab, "cross_spin", "Spin speed (degrees per second)", 10, 720, S.Cross.SpinSpeed, bind(S.Cross, "SpinSpeed"))
toggle(VisTab, "cross_dot", "Crosshair center dot", S.Cross.Dot, bind(S.Cross, "Dot"))
slider(VisTab, "cross_size", "Crosshair length", 3, 40, S.Cross.Size, bind(S.Cross, "Size"))
slider(VisTab, "cross_gap", "Crosshair gap", 0, 20, S.Cross.Gap, bind(S.Cross, "Gap"))
slider(VisTab, "cross_thick", "Crosshair thickness", 1, 6, S.Cross.Thick, bind(S.Cross, "Thick"))
AH.pickers.cross = colorpicker(VisTab, "cross_color", "Crosshair Color", S.Cross.Color, bind(S.Cross, "Color"))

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
    "Safe Mode (caps aim/speed values; blocks Noclip, Inf Jump, Rapid Fire, Inf Ammo, Triggerbot)",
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

section(SetTab, "Colors / Themes (accent for ESP, FOV circle, crosshair, watermark, menu)")
dropdown(SetTab, "theme_preset", "Color Theme", AH.presetNames, "Angel Blue", function(name)
    local c = AH.presets[name]
    if c then AH.applyAccent(c) end
end)
AH.pickers.accent = colorpicker(SetTab, "theme_accent", "Custom Accent Color", S.Theme.Accent, function(c)
    AH.applyAccent(c)
end)

-- Config manager --------------------------------------------------------------
-- Own JSON configs (WindUI's ConfigManager is not used for these). Saved under the executor workspace
-- as AngelHub/configs/<name>.json when writefile/readfile/listfiles exist; otherwise kept in memory
-- for this session only. Safe Mode and the Misc tab are never stored in a config.
AH.cfgSections = { "Aimbot", "Silent", "Gun", "Hit", "Visual", "Combat", "Cross", "Theme", "Keys" }
AH.cfgSkip = { ["Silent.LogRemotes"] = true, ["Silent.RemoteRedirect"] = true, ["Silent.RemoteArgIndex"] = true }
AH.CFG_DIR = "AngelHub/configs"
AH.hasFS = type(writefile) == "function" and type(readfile) == "function" and type(isfile) == "function"
    and type(listfiles) == "function" and type(isfolder) == "function" and type(makefolder) == "function"

function AH.setOf(list)
    local s = {}
    for _, v in ipairs(list) do s[v] = true end
    return s
end

AH.allowed = {
    ["Aimbot.Mode"] = AH.setOf(AH.AIM_MODES),
    ["Aimbot.Part"] = AH.setOf(PartList),
    ["Silent.Part"] = AH.setOf(PartList),
    ["Combat.Priority"] = AH.setOf({ "Crosshair", "Distance", "Lowest Health" }),
    ["Visual.BoxStyle"] = AH.setOf({ "Corner", "Full" }),
    ["Visual.TracerOrigin"] = AH.setOf({ "Bottom", "Center", "Top" }),
    ["Cross.Style"] = AH.setOf({ "Static", "Spin" }),
    ["Hit.Preset"] = AH.setOf({ "Ping (built-in)", "Click (built-in)", "Custom ID" }),
    ["Hit.HeadshotPreset"] = AH.setOf({ "Ping (built-in)", "Click (built-in)", "Custom ID" }),
}
do
    local keys = {}
    for k in pairs(AimKeys) do table.insert(keys, k) end
    AH.allowed["Aimbot.Key"] = AH.setOf(keys)
    for _, k in ipairs({ "Aimbot", "ESP", "Panic" }) do AH.allowed["Keys." .. k] = AH.setOf(AH.keyNames) end
end

function AH.copy(t)
    if type(t) ~= "table" then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = AH.copy(v) end
    return o
end

function AH.validValue(sec, key, v)
    local set = AH.allowed[sec .. "." .. key]
    if set then return set[v] == true end
    if type(v) == "number" then return v == v and math.abs(v) < 1e7 end
    if type(v) == "string" then return #v <= 200 end
    return true
end

function AH.capture()
    local out = { __version = 1 }
    for _, sec in ipairs(AH.cfgSections) do
        local srcTbl = S[sec]
        if srcTbl then
            local t = {}
            for k, v in pairs(srcTbl) do
                if not AH.cfgSkip[sec .. "." .. k] then
                    local ty = typeof(v)
                    if ty == "Color3" then
                        t[k] = { __c3 = { v.R, v.G, v.B } }
                    elseif ty == "number" or ty == "boolean" or ty == "string" then
                        t[k] = v
                    end
                end
            end
            out[sec] = t
        end
    end
    return out
end

-- Writes validated values into S, then tries to move the menu controls to match.
-- Returns applied count, skipped count, controls whose display could not be updated.
function AH.applyConfig(data)
    AH.syncing = true
    AH.noAccentUntil = os.clock() + 1
    local applied, skipped = 0, 0
    for _, sec in ipairs(AH.cfgSections) do
        local from, dst = data[sec], S[sec]
        if type(from) == "table" and dst then
            for k, raw in pairs(from) do
                local old = dst[k]
                local v = raw
                if type(raw) == "table" and type(raw.__c3) == "table" then
                    local c = raw.__c3
                    if type(c[1]) == "number" and type(c[2]) == "number" and type(c[3]) == "number" then
                        v = Color3.new(math.clamp(c[1], 0, 1), math.clamp(c[2], 0, 1), math.clamp(c[3], 0, 1))
                    end
                end
                if old ~= nil and not AH.cfgSkip[sec .. "." .. k] and typeof(v) == typeof(old)
                    and AH.validValue(sec, k, v) then
                    dst[k] = v
                    applied = applied + 1
                else
                    skipped = skipped + 1
                end
            end
        end
    end

    if S.Silent.Enabled and not installHooks() then
        S.Silent.Enabled = false
        notify("Silent Aim unavailable in this executor; it stays off.", 6)
    end
    aimState.Player, silentState.Player = nil, nil
    releaseAim()

    local failed = 0
    for _, rec in pairs(AH.els) do
        if rec.bind then
            local v = rec.bind.tbl[rec.bind.key]
            if v ~= nil then
                local ok = pcall(function() rec.el:Set(v) end)
                if not ok then ok = pcall(function() rec.el:Select(v) end) end
                if not ok then failed = failed + 1 end
            end
        end
    end
    AH.syncing = false
    if AH.windTheme then pcall(AH.windTheme, S.Theme.Accent) end
    return applied, skipped, failed
end

-- Built-in presets: applied on top of the default settings. Values are UNCALIBRATED starting points.
AH.builtinOrder = { "Legit", "Semi-Legit", "Rage", "Silent Legit", "Mobile Friendly", "Visuals Only", "Minimal ESP",
    "Everything Off" }
AH.builtins = {
    ["Legit"] = {
        Aimbot = { Enabled = true, Mode = "On Fire or Scope", Part = "Smart", Strength = 14, Humanize = 65,
            Prediction = 0, Sticky = false, FOV = 70, ShowFOV = true, WallCheck = true, MaxDistance = 250, Deadzone = 4 },
        Silent = { Enabled = false },
        Combat = { Priority = "Crosshair", IgnoreFF = true, Trigger = false },
        Visual = { Enabled = true, Boxes = true, BoxStyle = "Corner", Names = true, Health = true, Distance = true,
            Tracers = false, Chams = false, Skeleton = false, MaxDistance = 600, VisCheck = true },
    },
    ["Semi-Legit"] = {
        Aimbot = { Enabled = true, Mode = "On Fire or Scope", Part = "Smart", Strength = 28, Humanize = 40,
            Prediction = 40, Sticky = true, FOV = 110, ShowFOV = true, WallCheck = true, MaxDistance = 400, Deadzone = 3 },
        Silent = { Enabled = false },
        Combat = { Priority = "Crosshair", IgnoreFF = true, Trigger = false },
        Visual = { Enabled = true, Boxes = true, BoxStyle = "Corner", Names = true, Health = true, Distance = true,
            HeldItem = true, Skeleton = true, Tracers = false, Chams = false, MaxDistance = 1000, VisCheck = true },
        Hit = { Enabled = true },
    },
    ["Rage"] = {
        Aimbot = { Enabled = true, Mode = "Auto", Part = "Smart", Strength = 100, Humanize = 0, Prediction = 80,
            Sticky = true, FOV = 400, ShowFOV = true, WallCheck = false, MaxDistance = 1000, Deadzone = 0 },
        Silent = { Enabled = true, Part = "Head", HitChance = 100, Prediction = 80, FOV = 300, WallCheck = false,
            MaxDistance = 1000 },
        Combat = { Priority = "Distance", IgnoreFF = false, Trigger = true, TriggerDelay = 0, TriggerRange = 500 },
        Gun = { NoRecoil = true, NoSpread = true },
        Visual = { Enabled = true, Boxes = true, BoxStyle = "Full", Names = true, Health = true, Distance = true,
            HeldItem = true, Skeleton = true, Tracers = true, Chams = true, MaxDistance = 2000, VisCheck = true },
    },
    ["Silent Legit"] = {
        Aimbot = { Enabled = false },
        Silent = { Enabled = true, Part = "Smart", HitChance = 60, Prediction = 0, FOV = 80, ShowFOV = true,
            WallCheck = true, MaxDistance = 300 },
        Visual = { Enabled = true, Boxes = true, BoxStyle = "Corner", Names = true, Health = true, Distance = true,
            Tracers = false, Chams = false, MaxDistance = 600 },
    },
    ["Mobile Friendly"] = {
        Aimbot = { Enabled = true, Mode = "Only On Fire", Part = "Smart", Strength = 22, Humanize = 45, Sticky = true,
            FOV = 140, ShowFOV = true, WallCheck = true, MaxDistance = 300, Deadzone = 6 },
        Silent = { Enabled = false },
        Visual = { Enabled = true, Boxes = true, BoxStyle = "Corner", Names = true, Health = true, Distance = true,
            Skeleton = false, Tracers = false, Chams = true, MaxDistance = 800 },
        Cross = { Enabled = true },
    },
    ["Visuals Only"] = {
        Aimbot = { Enabled = false },
        Silent = { Enabled = false },
        Combat = { Trigger = false },
        Visual = { Enabled = true, Boxes = true, BoxStyle = "Corner", BoxFill = true, Names = true, Health = true,
            Distance = true, HeldItem = true, Skeleton = true, HeadDot = true, Tracers = true, Chams = true,
            Arrows = true, HealthText = true, VisCheck = true, MaxDistance = 2500 },
        Cross = { Enabled = true },
    },
    ["Minimal ESP"] = {
        Aimbot = { Enabled = false },
        Silent = { Enabled = false },
        Combat = { Trigger = false },
        Visual = { Enabled = true, Boxes = false, Names = true, Health = false, Distance = true, Tracers = false,
            Chams = false, Skeleton = false, HeadDot = false, HeldItem = false, Arrows = false, HealthText = false,
            VisCheck = false, MaxDistance = 800 },
    },
    ["Everything Off"] = {
        Aimbot = { Enabled = false },
        Silent = { Enabled = false },
        Combat = { Trigger = false },
        Gun = { NoRecoil = false, NoSpread = false, FastReload = false, FullAuto = false, RapidFire = false,
            InfAmmo = false },
        Hit = { Enabled = false },
        Visual = { Enabled = false },
        Cross = { Enabled = false },
    },
}

AH.defaults = AH.capture()

function AH.builtinData(name)
    local data = AH.copy(AH.defaults)
    -- presets only change gameplay settings: keep the user's theme, hotkeys, colors, team/friend/whitelist choices
    data.Theme, data.Keys = nil, nil
    if data.Combat then
        data.Combat.TeamCheckAll, data.Combat.SkipFriends, data.Combat.Whitelist = nil, nil, nil
    end
    for _, tbl in pairs(data) do
        if type(tbl) == "table" then
            for k, v in pairs(tbl) do
                if type(v) == "table" and v.__c3 then tbl[k] = nil end
            end
        end
    end
    for sec, keys in pairs(AH.builtins[name] or {}) do
        data[sec] = data[sec] or {}
        for k, v in pairs(keys) do data[sec][k] = v end
    end
    return data
end

function AH.cleanName(s)
    s = tostring(s or ""):gsub("[^%w _%-]", "")
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    return string.sub(s, 1, 32)
end

function AH.isBuiltinName(name)
    if string.sub(name, 1, 1) == "_" then return true end
    for _, b in ipairs(AH.builtinOrder) do
        if string.lower(b) == string.lower(name) then return true end
    end
    return false
end

function AH.userPath(name)
    return AH.CFG_DIR .. "/" .. name .. ".json"
end

function AH.ensureDir()
    if not AH.hasFS then return false end
    pcall(function()
        if not isfolder("AngelHub") then makefolder("AngelHub") end
        if not isfolder(AH.CFG_DIR) then makefolder(AH.CFG_DIR) end
    end)
    local ok, exists = pcall(isfolder, AH.CFG_DIR)
    return ok and exists == true
end

function AH.userConfigNames()
    local seen, out = {}, {}
    if AH.hasFS and AH.ensureDir() then
        local ok, files = pcall(listfiles, AH.CFG_DIR)
        if ok and type(files) == "table" then
            for _, p in ipairs(files) do
                local n = tostring(p):match("([^/\\]+)%.json$")
                if n and string.sub(n, 1, 1) ~= "_" and not seen[n] then seen[n] = true table.insert(out, n) end
            end
        end
    end
    for n in pairs(AH.mem) do
        if string.sub(n, 1, 1) ~= "_" and not seen[n] then seen[n] = true table.insert(out, n) end
    end
    table.sort(out, function(a, b) return string.lower(a) < string.lower(b) end)
    return out
end

function AH.saveUser(name)
    local okE, json = pcall(function() return AH.Http:JSONEncode(AH.capture()) end)
    if not okE then return false, "could not encode settings" end
    if AH.hasFS and AH.ensureDir() then
        if pcall(writefile, AH.userPath(name), json) then
            AH.mem[name] = nil
            return true, "file"
        end
    end
    AH.mem[name] = json
    return true, "memory"
end

function AH.readUser(name)
    local json
    if AH.hasFS then
        local okF, exists = pcall(isfile, AH.userPath(name))
        if okF and exists then
            local okR, content = pcall(readfile, AH.userPath(name))
            if okR then json = content end
        end
    end
    json = json or AH.mem[name]
    if not json then return nil, "config not found" end
    local ok, data = pcall(function() return AH.Http:JSONDecode(json) end)
    if not ok or type(data) ~= "table" then return nil, "config file is corrupt" end
    return data
end

function AH.deleteUser(name)
    local removed = false
    if AH.hasFS and type(delfile) == "function" then
        local okF, exists = pcall(isfile, AH.userPath(name))
        if okF and exists then removed = pcall(delfile, AH.userPath(name)) end
    end
    if AH.mem[name] then
        AH.mem[name] = nil
        removed = true
    end
    return removed
end

function AH.buildLabels()
    local list, map = {}, {}
    for _, b in ipairs(AH.builtinOrder) do
        local label = "[Built-in] " .. b
        table.insert(list, label)
        map[label] = { builtin = true, name = b }
    end
    for _, n in ipairs(AH.userConfigNames()) do
        table.insert(list, n)
        map[n] = { builtin = false, name = n }
    end
    return list, map
end

AH.cfgList, AH.cfgMap = AH.buildLabels()
AH.cfgSelected = AH.cfgList[1]

function AH.cfgRefresh(select)
    AH.cfgList, AH.cfgMap = AH.buildLabels()
    if select and AH.cfgMap[select] then AH.cfgSelected = select end
    if not AH.cfgMap[AH.cfgSelected] then AH.cfgSelected = AH.cfgList[1] end
    if AH.cfgDropdown then
        pcall(function() AH.cfgDropdown:Refresh(AH.cfgList) end)
        pcall(function() AH.cfgDropdown:Select(AH.cfgSelected) end)
    end
end

function AH.mapFlag(flag, tbl, key)
    local rec = AH.els[flag]
    if rec then rec.bind = { tbl = tbl, key = key } end
end
AH.mapFlag("aim_enabled", S.Aimbot, "Enabled")
AH.mapFlag("aim_mode", S.Aimbot, "Mode")
AH.mapFlag("aim_key", S.Aimbot, "Key")
AH.mapFlag("silent_enabled", S.Silent, "Enabled")
AH.mapFlag("gun_rapid", S.Gun, "RapidFire")
AH.mapFlag("gun_ammo", S.Gun, "InfAmmo")
AH.mapFlag("combat_trigger", S.Combat, "Trigger")
AH.mapFlag("theme_accent", S.Theme, "Accent")

local function reportLoad(label, applied, skipped, failed)
    local msg = string.format("Loaded %s: %d settings applied", label, applied)
    if skipped > 0 then msg = msg .. string.format(", %d skipped (unknown or invalid)", skipped) end
    if failed > 0 then msg = msg .. string.format(". %d menu control(s) could not refresh their display, but the settings are active", failed) end
    if S.Safe.Enabled then msg = msg .. ". Safe Mode is ON: its caps and blocks still apply" end
    notify(msg .. ".", 9)
end

function AH.loadBuiltin(name)
    local applied, skipped, failed = AH.applyConfig(AH.builtinData(name))
    reportLoad(name, applied, skipped, failed)
end

-- Flips one master switch from a hotkey and keeps the menu toggle in sync.
function AH.flip(flag, tbl, key, label)
    local v = not tbl[key]
    tbl[key] = v
    local rec = AH.els[flag]
    if rec then
        AH.syncing = true
        pcall(function() rec.el:Set(v) end)
        AH.syncing = false
    end
    if tbl == S.Aimbot and not v then aimState.Player = nil end
    notify(label .. (v and " ON" or " OFF"), 1.5)
end

-- Panic: everything off in one press; the same key (or button) restores the previous combat/visual settings.
-- Misc tab features are switched off but are not restored.
function AH.panicToggle()
    if AH.panicSnap then
        local snap = AH.panicSnap
        AH.panicSnap = nil
        AH.applyConfig(snap)
        notify("Settings restored.", 3)
        return
    end
    AH.panicSnap = AH.capture()
    local data = AH.capture()
    local off = {
        Aimbot = { Enabled = false, ShowFOV = false }, Silent = { Enabled = false, ShowFOV = false },
        Combat = { Trigger = false },
        Gun = { NoRecoil = false, NoSpread = false, FastReload = false, FullAuto = false, RapidFire = false,
            InfAmmo = false },
        Hit = { Enabled = false }, Visual = { Enabled = false }, Cross = { Enabled = false },
        Theme = { Watermark = false },
    }
    for sec, keys in pairs(off) do
        for k, v in pairs(keys) do data[sec][k] = v end
    end
    local miscUi = {}
    local function note(flag, wasOn) if wasOn then table.insert(miscUi, flag) end end
    note("misc_ws", S.Misc.WalkSpeed)
    note("misc_jp", S.Misc.JumpPower)
    note("misc_fov", S.Misc.FOV)
    note("misc_noclip", S.Misc.Noclip)
    note("misc_infjump", S.Misc.InfiniteJump)
    note("misc_rainbow", S.Misc.RainbowCar)
    note("silent_log", S.Silent.LogRemotes)
    note("silent_redirect", S.Silent.RemoteRedirect)

    AH.applyConfig(data)
    S.Silent.LogRemotes, S.Silent.RemoteRedirect = false, false
    if S.Misc.WalkSpeed then setWalkSpeed(false) end
    if S.Misc.JumpPower then setJumpPower(false) end
    if S.Misc.FOV then setCameraFOV(false) end
    S.Misc.Noclip, S.Misc.InfiniteJump, S.Misc.RainbowCar = false, false, false
    pcall(carRestore)
    AH.syncing = true
    for _, flag in ipairs(miscUi) do
        local rec = AH.els[flag]
        if rec then pcall(function() rec.el:Set(false) end) end
    end
    AH.syncing = false
    notify("PANIC: everything is off. Use the Panic key or button again to restore.", 5)
end

-- Remembers your settings between sessions (file API required).
function AH.autosave()
    if Unloaded or AH.panicSnap then return end
    pcall(AH.saveUser, "_last")
end

section(SetTab, "Hotkeys (PC only, ignored while typing)")
dropdown(SetTab, "key_aim", "Toggle Aimbot key", AH.keyNames, S.Keys.Aimbot, bind(S.Keys, "Aimbot"))
dropdown(SetTab, "key_esp", "Toggle ESP key", AH.keyNames, S.Keys.ESP, bind(S.Keys, "ESP"))
dropdown(SetTab, "key_panic", "Panic key (everything off, press again to restore)", AH.keyNames, S.Keys.Panic,
    bind(S.Keys, "Panic"))
toggle(SetTab, "cfg_autoload", "Remember my settings between sessions (autosave + autoload)", S.Theme.AutoLoad,
    bind(S.Theme, "AutoLoad"))
button(SetTab, "Panic now (everything off / restore)", function() AH.panicToggle() end)

section(SetTab, "Configs")
AH.cfgDropdown = dropdown(SetTab, "cfg_list", "Config List", AH.cfgList, AH.cfgSelected, function(label)
    AH.cfgSelected = label
end)
button(SetTab, "Load selected config", function()
    local rec = AH.cfgMap[AH.cfgSelected]
    if not rec then
        notify("Select a config first (try Refresh list).", 5)
        return
    end
    local data, err
    if rec.builtin then
        AH.loadBuiltin(rec.name)
        return
    else
        data, err = AH.readUser(rec.name)
    end
    if not data then
        notify("Could not load " .. rec.name .. ": " .. tostring(err), 6)
        return
    end
    local applied, skipped, failed = AH.applyConfig(data)
    reportLoad(rec.name, applied, skipped, failed)
end)
button(SetTab, "Refresh list", function()
    AH.cfgRefresh()
    notify(string.format("%d config(s) listed (%d built-in).", #AH.cfgList, #AH.builtinOrder), 4)
end)
input(SetTab, "cfg_name", "New config name (letters, numbers, space, - and _)", "my config", "", function(v)
    AH.cfgName = v
end)
button(SetTab, "Create config from current settings", function()
    local name = AH.cleanName(AH.cfgName)
    if name == "" then
        notify("Type a config name first.", 5)
        return
    end
    if AH.isBuiltinName(name) then
        notify("That name is reserved by a built-in config. Pick another name.", 6)
        return
    end
    local ok, where = AH.saveUser(name)
    if not ok then
        notify("Save failed: " .. tostring(where), 6)
        return
    end
    AH.cfgRefresh(name)
    if where == "file" then
        notify("Config saved: " .. AH.userPath(name) .. " (executor workspace).", 6)
    else
        notify("No file API here: config kept in memory for this session only.", 8)
    end
end)
button(SetTab, "Save current settings over selected config", function()
    local rec = AH.cfgMap[AH.cfgSelected]
    if not rec or rec.builtin then
        notify("Select one of your own configs (built-in ones cannot be overwritten).", 6)
        return
    end
    local ok, where = AH.saveUser(rec.name)
    notify(ok and ("Saved " .. rec.name .. (where == "memory" and " (memory only)." or ".")) or "Save failed.", 5)
end)
button(SetTab, "Delete selected config (press twice)", function()
    local rec = AH.cfgMap[AH.cfgSelected]
    if not rec then
        notify("Select a config first.", 4)
        return
    end
    if rec.builtin then
        notify("Built-in configs cannot be deleted.", 5)
        return
    end
    if AH.delArm ~= rec.name or os.clock() > AH.delUntil then
        AH.delArm, AH.delUntil = rec.name, os.clock() + 6
        notify("Press Delete again within 6 seconds to delete: " .. rec.name, 6)
        return
    end
    AH.delArm = nil
    notify(AH.deleteUser(rec.name) and ("Deleted " .. rec.name .. ".") or "Delete failed.", 5)
    AH.cfgRefresh()
end)
button(SetTab, "Reset all settings to default", function()
    local applied, skipped, failed = AH.applyConfig(AH.copy(AH.defaults))
    reportLoad("defaults", applied, skipped, failed)
end)

section(SetTab, "Diagnostics")
button(SetTab, "Run self test (prints + copies)", function()
    local text = table.concat(selfTestLines(), "\n")
    print(text)
    if type(setclipboard) == "function" then pcall(setclipboard, text) end
    notify("Self test printed to console" .. (type(setclipboard) == "function" and " and copied." or "."), 5)
end)

section(SetTab, "Script")
button(SetTab, "Unload AngelHub", Unload)

pcall(function() Window:SelectTab(1) end)

if #uiErrors > 0 then
    local report = table.concat(uiErrors, "\n")
    print("[AngelHub] " .. #uiErrors .. " UI element(s) failed to build:\n" .. report)
    if type(setclipboard) == "function" then pcall(setclipboard, report) end
    notify(string.format("%d menu element(s) failed to build (WindUI API mismatch). Details printed%s.", #uiErrors,
        type(setclipboard) == "function" and " and copied" or ""), 10)
end

if AH.hasFS and S.Theme.AutoLoad then
    local last = AH.readUser("_last")
    if last and not (type(last.Theme) == "table" and last.Theme.AutoLoad == false) then
        local applied = AH.applyConfig(last)
        notify(string.format("Restored your last session settings (%d values).", applied), 5)
    end
end
task.spawn(function()
    while not Unloaded do
        task.wait(60)
        AH.autosave()
    end
end)

notify("AngelHub | Free Version loaded" .. (IS_MOBILE and " (mobile mode)." or "."))
notify("Join our Discord: " .. AH.DISCORD .. " (copy button in the AngelHub tab)", 10)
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
