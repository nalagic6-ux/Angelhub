--[[
San Diego Hub, running on MobileUILib (not LinoriaLib).
Requires MobileUILib.lua to be reachable by readfile() in the executor's workspace,
or host it and swap the loadstring line below for game:HttpGet.

Tabs: Aimbot (incl. silent aim), ESP, Police (auto taser), Misc, Settings.
Game-specific values (team names, taser tool name) are UI fields, not hardcoded guesses.
Not run or tested here - I can't execute Lua or launch Roblox in this chat.
]]

local Library = loadstring(readfile('MobileUILib.lua'))()
-- If you host MobileUILib.lua somewhere instead, use:
-- local Library = loadstring(game:HttpGet('https://.../MobileUILib.lua'))()

local Players          = game:GetService('Players')
local RunService       = game:GetService('RunService')
local UserInputService = game:GetService('UserInputService')
local Lighting         = game:GetService('Lighting')
local CoreGui          = game:GetService('CoreGui')

local LocalPlayer = Players.LocalPlayer
local Mouse       = LocalPlayer:GetMouse()
local Camera      = workspace.CurrentCamera

local IsMobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

local Alive = true
local Connections = {}
local function connect(signal, fn)
    local c = signal:Connect(fn)
    table.insert(Connections, c)
    return c
end

local function guiParent()
    if type(gethui) == 'function' then
        local ok, h = pcall(gethui)
        if ok and h then return h end
    end
    return CoreGui
end

-- Drawing fallback: some mobile executors have no Drawing library. The shim keeps the script
-- running; boxes/text/tracers/FOV circle just won't render (Chams still work via Highlight).
local DrawingLib = (type(Drawing) == 'table' and Drawing.new) and Drawing or nil
local DrawingMissing = DrawingLib == nil
if DrawingMissing then
    DrawingLib = { new = function() return { Remove = function() end, Visible = false } end }
end

--// ===================== UI =====================
local Window = Library:CreateWindow({ Title = 'San Diego Hub' })
local Tabs = {
    Aimbot   = Window:AddTab('Aimbot'),
    ESP      = Window:AddTab('ESP'),
    Police   = Window:AddTab('Police'),
    Misc     = Window:AddTab('Misc'),
    Settings = Window:AddTab('Settings'),
}

-- Aimbot tab
local AimG = Tabs.Aimbot:AddLeftGroupbox('Aimbot')
AimG:AddToggle('AimEnabled', { Text = 'Enable aimbot', Default = false })
AimG:AddDropdown('AimMode', {
    Values = { 'Hold key', 'Always on', 'On-screen button' },
    Default = IsMobile and 3 or 1, Text = 'Activation mode',
})
AimG:AddKeyPicker('AimKey', { Default = Enum.KeyCode.E, Mode = 'Hold', Text = 'Aim key (PC, used in Hold mode)' })
AimG:AddDropdown('AimPart', { Values = { 'Head', 'HumanoidRootPart', 'UpperTorso', 'Torso' }, Default = 1, Text = 'Target part' })
AimG:AddSlider('AimSmooth', { Text = 'Smoothing', Default = 6, Min = 1, Max = 30, Rounding = 0, Suffix = 'x' })
AimG:AddSlider('AimFov', { Text = 'FOV radius', Default = 150, Min = 20, Max = 800, Rounding = 0, Suffix = 'px' })
AimG:AddSlider('AimMaxDist', { Text = 'Max distance', Default = 500, Min = 50, Max = 3000, Rounding = 0, Suffix = ' studs' })
AimG:AddToggle('AimTeamCheck', { Text = 'Team check', Default = true })
AimG:AddToggle('AimWallCheck', { Text = 'Wall check', Default = true })
AimG:AddToggle('AimFromCenter', { Text = 'Aim from screen center (touch)', Default = IsMobile })

local SilentG = Tabs.Aimbot:AddRightGroupbox('Silent aim (unverified in this game)')
SilentG:AddToggle('SilentEnabled', { Text = 'Enable silent aim', Default = false })
SilentG:AddLabel('Spoofs Mouse.Hit / Mouse.Target. Only has an effect if the game reads them.', true)
SilentG:AddDropdown('SilentPart', { Values = { 'Head', 'HumanoidRootPart', 'UpperTorso', 'Torso' }, Default = 1, Text = 'Silent target part' })
SilentG:AddSlider('SilentFov', { Text = 'Silent FOV radius', Default = 200, Min = 20, Max = 800, Rounding = 0, Suffix = 'px' })

local FovG = Tabs.Aimbot:AddRightGroupbox('FOV circle')
FovG:AddToggle('FovShow', { Text = 'Show FOV circle', Default = true })
FovG:AddColorPicker('FovColor', { Default = Color3.fromRGB(255, 255, 255), Title = 'FOV color' })
if DrawingMissing then
    FovG:AddLabel('No Drawing library on this executor:\nFOV circle will not render.', true)
end

-- ESP tab
local EspG = Tabs.ESP:AddLeftGroupbox('ESP')
EspG:AddToggle('EspEnabled', { Text = 'Enable ESP', Default = false })
EspG:AddToggle('EspBox', { Text = 'Box', Default = true })
EspG:AddToggle('EspName', { Text = 'Name', Default = true })
EspG:AddToggle('EspHealth', { Text = 'Health bar', Default = true })
EspG:AddToggle('EspDist', { Text = 'Distance', Default = true })
EspG:AddToggle('EspTracer', { Text = 'Tracers', Default = false })
EspG:AddToggle('EspChams', { Text = 'Chams (Highlight)', Default = false })
EspG:AddToggle('EspTeamCheck', { Text = 'Hide teammates', Default = false })
EspG:AddToggle('EspTeamColor', { Text = 'Use team colors', Default = true })
EspG:AddColorPicker('EspColor', { Default = Color3.fromRGB(255, 60, 60), Title = 'Fallback color' })
EspG:AddSlider('EspMaxDist', { Text = 'Max distance', Default = 1500, Min = 100, Max = 5000, Rounding = 0, Suffix = ' studs' })
if DrawingMissing then
    EspG:AddLabel('No Drawing library on this executor:\nbox/name/health/tracers are disabled. Use Chams instead.', true)
end

-- Police tab
local PolG = Tabs.Police:AddLeftGroupbox('Auto taser')
PolG:AddLabel('Team/tool names are unknown for this game.\nSet them below to match what you see in-game.', true)
PolG:AddToggle('TaserEnabled', { Text = 'Auto taser', Default = false })
PolG:AddInput('TaserToolName', { Text = 'Taser tool name contains', Default = 'taser', Placeholder = 'e.g. taser' })
PolG:AddInput('TaserTargetTeams', { Text = 'Target teams (comma separated)', Default = '', Placeholder = 'e.g. Criminal, Wanted' })
PolG:AddLabel('Empty target-teams field = any player not on your team.', true)
PolG:AddSlider('TaserRange', { Text = 'Range', Default = 40, Min = 5, Max = 150, Rounding = 0, Suffix = ' studs' })
PolG:AddSlider('TaserCooldown', { Text = 'Fire cooldown', Default = 2, Min = 0.1, Max = 10, Rounding = 1, Suffix = ' s' })
PolG:AddToggle('TaserAutoEquip', { Text = 'Auto equip taser', Default = true })
PolG:AddToggle('TaserFace', { Text = 'Face target before firing', Default = true })
PolG:AddToggle('TaserWallCheck', { Text = 'Wall check', Default = true })

local PolInfo = Tabs.Police:AddRightGroupbox('Utility')
PolInfo:AddButton({ Text = 'Print teams to console', Func = function()
    for _, t in ipairs(game:GetService('Teams'):GetChildren()) do print('[Team]', t.Name) end
    Library:Notify('Team list printed to the executor console', 3)
end })
PolInfo:AddButton({ Text = 'Print my tools to console', Func = function()
    local function dump(c) if c then for _, i in ipairs(c:GetChildren()) do if i:IsA('Tool') then print('[Tool]', i.Name) end end end end
    dump(LocalPlayer.Character); dump(LocalPlayer:FindFirstChildOfClass('Backpack'))
    Library:Notify('Tool list printed to the executor console', 3)
end })

-- Misc tab
local MoveG = Tabs.Misc:AddLeftGroupbox('Movement')
MoveG:AddToggle('SpeedEnabled', { Text = 'Walk speed', Default = false })
MoveG:AddSlider('SpeedValue', { Text = 'Speed', Default = 24, Min = 16, Max = 120, Rounding = 0 })
MoveG:AddToggle('JumpEnabled', { Text = 'Jump power', Default = false })
MoveG:AddSlider('JumpValue', { Text = 'Jump power', Default = 60, Min = 50, Max = 200, Rounding = 0 })
MoveG:AddToggle('InfJump', { Text = 'Infinite jump', Default = false })
MoveG:AddToggle('Noclip', { Text = 'Noclip', Default = false })

local VisG = Tabs.Misc:AddRightGroupbox('Visual')
VisG:AddToggle('FovChanger', { Text = 'Camera FOV changer', Default = false })
VisG:AddSlider('FovValue', { Text = 'Camera FOV', Default = 90, Min = 40, Max = 120, Rounding = 0 })
VisG:AddToggle('Fullbright', { Text = 'Fullbright', Default = false })

-- Settings tab
local MenuG = Tabs.Settings:AddLeftGroupbox('Menu')
MenuG:AddToggle('Watermark', { Text = 'Show watermark', Default = true })
MenuG:AddLabel('Use the floating "=" button to open or close the menu.\nThere is no keyboard shortcut for this in MobileUILib.', true)
MenuG:AddButton({ Text = 'Unload', Func = function() Library:Unload() end })

local CfgG = Tabs.Settings:AddRightGroupbox('Config')
CfgG:AddInput('ConfigName', { Text = 'Config name', Default = 'default' })
CfgG:AddButton({ Text = 'Save config', Func = function() Library:SaveConfig(Options.ConfigName.Value) end })
CfgG:AddButton({ Text = 'Load config', Func = function() Library:LoadConfig(Options.ConfigName.Value) end })
CfgG:AddLabel('Needs writefile/readfile on this executor. Key bindings are not saved.', true)

Toggles.Watermark:OnChanged(function() Window:SetWatermarkVisibility(Toggles.Watermark.Value) end)
Window:SetWatermark('San Diego Hub')
Window:SetWatermarkVisibility(true)

--// ===================== On-screen AIM button (touch) =====================
local touchGui = Instance.new('ScreenGui')
touchGui.Name = 'SanDiegoHubTouch'
touchGui.ResetOnSpawn = false
touchGui.IgnoreGuiInset = true
touchGui.DisplayOrder = 999
pcall(function() touchGui.Parent = guiParent() end)

local aimBtn = Instance.new('TextButton')
aimBtn.Text = 'AIM'
aimBtn.Size = UDim2.fromOffset(72, 72)
aimBtn.Position = UDim2.new(1, -12, 0.5, 0)
aimBtn.AnchorPoint = Vector2.new(1, 0)
aimBtn.BackgroundColor3 = Color3.fromRGB(25, 25, 25)
aimBtn.BackgroundTransparency = 0.25
aimBtn.TextColor3 = Color3.new(1, 1, 1)
aimBtn.Font = Enum.Font.GothamBold
aimBtn.TextSize = 14
aimBtn.BorderSizePixel = 0
aimBtn.Visible = false
local aimBtnCorner = Instance.new('UICorner')
aimBtnCorner.CornerRadius = UDim.new(0, 36)
aimBtnCorner.Parent = aimBtn
aimBtn.Parent = touchGui

local aimButtonHeld = false
connect(aimBtn.InputBegan, function(input)
    if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
        aimButtonHeld = true
    end
end)
connect(aimBtn.InputEnded, function(input)
    if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
        aimButtonHeld = false
    end
end)

local function aimActive()
    local mode = Options.AimMode.Value
    if mode == 'Always on' then return true end
    if mode == 'On-screen button' then return aimButtonHeld end
    return Options.AimKey:GetState()
end

--// ===================== Helpers =====================
local function getChar(plr) return plr and plr.Character end
local function getHum(plr)
    local c = getChar(plr)
    return c and c:FindFirstChildOfClass('Humanoid')
end
local function isAlive(plr)
    local h = getHum(plr)
    return h ~= nil and h.Health > 0
end
local function getRoot(plr)
    local c = getChar(plr)
    return c and c:FindFirstChild('HumanoidRootPart')
end
local function getPart(plr, name)
    local c = getChar(plr)
    return c and (c:FindFirstChild(name) or c:FindFirstChild('HumanoidRootPart'))
end
local function sameTeam(plr)
    return LocalPlayer.Team ~= nil and plr.Team == LocalPlayer.Team
end

local function aimOrigin()
    if Toggles.AimFromCenter.Value then
        return Camera.ViewportSize / 2
    end
    return UserInputService:GetMouseLocation()
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
local function visible(part)
    local ignore = { getChar(LocalPlayer), part.Parent }
    rayParams.FilterDescendantsInstances = ignore
    local origin = Camera.CFrame.Position
    local res = workspace:Raycast(origin, part.Position - origin, rayParams)
    return res == nil
end

local function closestTarget(fovRadius, partName, maxDist, teamCheck, wallCheck)
    local origin2d = aimOrigin()
    local best, bestDist
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer and isAlive(plr) and not (teamCheck and sameTeam(plr)) then
            local part = getPart(plr, partName)
            if part then
                local sp, onScreen = Camera:WorldToViewportPoint(part.Position)
                if onScreen then
                    local d2 = (Vector2.new(sp.X, sp.Y) - origin2d).Magnitude
                    local d3 = (part.Position - Camera.CFrame.Position).Magnitude
                    if d2 <= fovRadius and d3 <= maxDist and (not wallCheck or visible(part)) then
                        if not bestDist or d2 < bestDist then best, bestDist = part, d2 end
                    end
                end
            end
        end
    end
    return best
end

--// ===================== FOV circle =====================
local fovCircle = DrawingLib.new('Circle')
fovCircle.Thickness = 1
fovCircle.NumSides = 64
fovCircle.Filled = false
fovCircle.Visible = false

--// ===================== Silent aim hook =====================
local SilentTarget
local hookOk = false
if hookmetamethod and newcclosure and checkcaller then
    local oldIndex
    oldIndex = hookmetamethod(game, '__index', newcclosure(function(self, key)
        if Alive and not checkcaller() and self == Mouse and SilentTarget
            and Toggles.SilentEnabled and Toggles.SilentEnabled.Value then
            if key == 'Hit' then return SilentTarget.CFrame end
            if key == 'Target' then return SilentTarget end
        end
        return oldIndex(self, key)
    end))
    hookOk = true
else
    SilentG:AddLabel('Executor lacks hookmetamethod, silent aim unavailable.', true)
end

--// ===================== ESP =====================
local esp = {}
local function newDraw(class, props)
    local d = DrawingLib.new(class)
    for k, v in pairs(props) do d[k] = v end
    return d
end
local function createEsp(plr)
    esp[plr] = {
        Box    = newDraw('Square', { Thickness = 1, Filled = false, Visible = false }),
        Name   = newDraw('Text', { Size = 13, Center = true, Outline = true, Visible = false }),
        Dist   = newDraw('Text', { Size = 12, Center = true, Outline = true, Visible = false }),
        Health = newDraw('Line', { Thickness = 2, Visible = false }),
        Tracer = newDraw('Line', { Thickness = 1, Visible = false }),
    }
end
local function hideEsp(o)
    for k, d in pairs(o) do
        if k == 'Highlight' then d.Enabled = false else d.Visible = false end
    end
end
local function removeEsp(plr)
    local o = esp[plr]
    if not o then return end
    for k, d in pairs(o) do
        if k == 'Highlight' then d:Destroy() else d:Remove() end
    end
    esp[plr] = nil
end

for _, p in ipairs(Players:GetPlayers()) do if p ~= LocalPlayer then createEsp(p) end end
connect(Players.PlayerAdded, function(p) if p ~= LocalPlayer then createEsp(p) end end)
connect(Players.PlayerRemoving, removeEsp)

local function updateEsp()
    for plr, o in pairs(esp) do
        local root, hum = getRoot(plr), getHum(plr)
        if not (Toggles.EspEnabled.Value and root and hum and hum.Health > 0)
            or (Toggles.EspTeamCheck.Value and sameTeam(plr)) then
            hideEsp(o)
        else
            local dist = (root.Position - Camera.CFrame.Position).Magnitude
            local _, onScreen = Camera:WorldToViewportPoint(root.Position)
            if not onScreen or dist > Options.EspMaxDist.Value then
                hideEsp(o)
            else
                local top    = Camera:WorldToViewportPoint(root.Position + Vector3.new(0, 3, 0))
                local bottom = Camera:WorldToViewportPoint(root.Position - Vector3.new(0, 3.5, 0))
                local h = math.abs(bottom.Y - top.Y)
                local w = h / 2
                local x, y = top.X - w / 2, top.Y
                local color = (Toggles.EspTeamColor.Value and plr.Team and plr.TeamColor.Color) or Options.EspColor.Value

                o.Box.Visible = Toggles.EspBox.Value
                o.Box.Position, o.Box.Size, o.Box.Color = Vector2.new(x, y), Vector2.new(w, h), color

                o.Name.Visible = Toggles.EspName.Value
                o.Name.Text, o.Name.Color = plr.DisplayName, color
                o.Name.Position = Vector2.new(top.X, y - 16)

                o.Dist.Visible = Toggles.EspDist.Value
                o.Dist.Text = string.format('%d studs', dist)
                o.Dist.Color = Color3.new(1, 1, 1)
                o.Dist.Position = Vector2.new(top.X, y + h + 2)

                local ratio = math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
                o.Health.Visible = Toggles.EspHealth.Value
                o.Health.From = Vector2.new(x - 4, y + h)
                o.Health.To = Vector2.new(x - 4, y + h - h * ratio)
                o.Health.Color = Color3.fromRGB(255 * (1 - ratio), 255 * ratio, 0)

                o.Tracer.Visible = Toggles.EspTracer.Value
                o.Tracer.From = Vector2.new(Camera.ViewportSize.X / 2, Camera.ViewportSize.Y)
                o.Tracer.To = Vector2.new(top.X, y + h)
                o.Tracer.Color = color

                if Toggles.EspChams.Value then
                    if not o.Highlight then
                        local hl = Instance.new('Highlight')
                        hl.FillTransparency = 0.5
                        pcall(function() hl.Parent = guiParent() end)
                        o.Highlight = hl
                    end
                    o.Highlight.Adornee = getChar(plr)
                    o.Highlight.FillColor = color
                    o.Highlight.Enabled = true
                elseif o.Highlight then
                    o.Highlight.Enabled = false
                end
            end
        end
    end
end

--// ===================== Police: auto taser =====================
local lastTaser = 0
local function findTool(nameFragment)
    nameFragment = nameFragment:lower()
    local containers = { getChar(LocalPlayer), LocalPlayer:FindFirstChildOfClass('Backpack') }
    for _, c in ipairs(containers) do
        if c then
            for _, i in ipairs(c:GetChildren()) do
                if i:IsA('Tool') and i.Name:lower():find(nameFragment, 1, true) then return i end
            end
        end
    end
end
local function parseTeams(str)
    local set, any = {}, false
    for name in string.gmatch(str or '', '[^,]+') do
        set[(name:gsub('^%s+', ''):gsub('%s+$', '')):lower()] = true
        any = true
    end
    return set, any
end

local function taserStep()
    if not Toggles.TaserEnabled.Value or not isAlive(LocalPlayer) then return end
    if os.clock() - lastTaser < Options.TaserCooldown.Value then return end

    local myRoot = getRoot(LocalPlayer)
    if not myRoot then return end
    local teams, hasTeams = parseTeams(Options.TaserTargetTeams.Value)

    local best, bestDist
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer and isAlive(plr) then
            local okTeam
            if hasTeams then okTeam = plr.Team ~= nil and teams[plr.Team.Name:lower()] == true
            else okTeam = not sameTeam(plr) end
            local root = getRoot(plr)
            if okTeam and root then
                local d = (root.Position - myRoot.Position).Magnitude
                if d <= Options.TaserRange.Value and (not bestDist or d < bestDist)
                    and (not Toggles.TaserWallCheck.Value or visible(root)) then
                    best, bestDist = plr, d
                end
            end
        end
    end
    if not best then return end

    local tool = findTool(Options.TaserToolName.Value)
    if not tool then return end
    if tool.Parent ~= getChar(LocalPlayer) then
        if not Toggles.TaserAutoEquip.Value then return end
        getHum(LocalPlayer):EquipTool(tool)
        return -- fire on a later tick, after the tool is equipped
    end

    local targetRoot = getRoot(best)
    if Toggles.TaserFace.Value then
        Camera.CFrame = CFrame.lookAt(Camera.CFrame.Position, targetRoot.Position)
    end
    lastTaser = os.clock()
    tool:Activate()
end

local taserAccum = 0
connect(RunService.Heartbeat, function(dt)
    taserAccum += dt
    if taserAccum >= 0.1 then
        taserAccum = 0
        pcall(taserStep)
    end
end)

--// ===================== Misc =====================
connect(RunService.Heartbeat, function()
    local hum = getHum(LocalPlayer)
    if hum then
        if Toggles.SpeedEnabled.Value then hum.WalkSpeed = Options.SpeedValue.Value end
        if Toggles.JumpEnabled.Value then
            hum.UseJumpPower = true
            hum.JumpPower = Options.JumpValue.Value
        end
    end
end)
connect(UserInputService.JumpRequest, function()
    if Toggles.InfJump.Value then
        local hum = getHum(LocalPlayer)
        if hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
    end
end)
connect(RunService.Stepped, function()
    if Toggles.Noclip.Value then
        local c = getChar(LocalPlayer)
        if c then
            for _, p in ipairs(c:GetDescendants()) do
                if p:IsA('BasePart') then p.CanCollide = false end
            end
        end
    end
end)

local origLighting = {
    Brightness = Lighting.Brightness, ClockTime = Lighting.ClockTime,
    FogEnd = Lighting.FogEnd, GlobalShadows = Lighting.GlobalShadows,
    Ambient = Lighting.Ambient,
}
local function applyFullbright(on)
    if on then
        Lighting.Brightness, Lighting.ClockTime, Lighting.FogEnd = 2, 14, 1e6
        Lighting.GlobalShadows, Lighting.Ambient = false, Color3.fromRGB(178, 178, 178)
    else
        for k, v in pairs(origLighting) do Lighting[k] = v end
    end
end
Toggles.Fullbright:OnChanged(function() applyFullbright(Toggles.Fullbright.Value) end)

local origFov = Camera.FieldOfView

--// ===================== Main render loop =====================
connect(RunService.RenderStepped, function()
    Camera = workspace.CurrentCamera

    aimBtn.Visible = Toggles.AimEnabled.Value and Options.AimMode.Value == 'On-screen button'
    if not aimBtn.Visible then aimButtonHeld = false end

    fovCircle.Visible = Toggles.FovShow.Value
    fovCircle.Position = aimOrigin()
    fovCircle.Radius = Options.AimFov.Value
    fovCircle.Color = Options.FovColor.Value

    if Toggles.FovChanger.Value then Camera.FieldOfView = Options.FovValue.Value end

    SilentTarget = nil
    if hookOk and Toggles.SilentEnabled.Value then
        SilentTarget = closestTarget(Options.SilentFov.Value, Options.SilentPart.Value,
            Options.AimMaxDist.Value, Toggles.AimTeamCheck.Value, Toggles.AimWallCheck.Value)
    end

    if Toggles.AimEnabled.Value and aimActive() and isAlive(LocalPlayer) then
        local part = closestTarget(Options.AimFov.Value, Options.AimPart.Value,
            Options.AimMaxDist.Value, Toggles.AimTeamCheck.Value, Toggles.AimWallCheck.Value)
        if part then
            local goal = CFrame.lookAt(Camera.CFrame.Position, part.Position)
            Camera.CFrame = Camera.CFrame:Lerp(goal, 1 / Options.AimSmooth.Value)
        end
    end

    updateEsp()
end)

--// ===================== Cleanup =====================
Library:OnUnload(function()
    Alive = false
    for _, c in ipairs(Connections) do c:Disconnect() end
    for plr in pairs(esp) do removeEsp(plr) end
    fovCircle:Remove()
    touchGui:Destroy()
    applyFullbright(false)
    if Toggles.FovChanger.Value then Camera.FieldOfView = origFov end
end)

if DrawingMissing then
    Library:Notify('No Drawing library: use Chams for ESP, FOV circle is hidden', 6)
end
