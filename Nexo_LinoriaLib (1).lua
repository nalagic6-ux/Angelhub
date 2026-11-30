--[[
Nexo - San Diego hub, running on real LinoriaLib (not the custom MobileUILib).
If this renders when MobileUILib didn't, the earlier problem was specific to that
library's GUI parenting on your executor, not your executor itself or the game.

Tabs: Aimbot (incl. silent aim), ESP, Police (auto taser), Misc (incl. Camera POV and
Weapon Color), Settings. Game-specific values (team names, taser tool name) are UI
fields, not hardcoded guesses.
Not run or tested here - I can't execute Lua or launch Roblox in this chat.
]]

local scriptOk, scriptErr = pcall(function()

local Players          = game:GetService('Players')
local RunService       = game:GetService('RunService')
local UserInputService = game:GetService('UserInputService')
local Lighting         = game:GetService('Lighting')
local CoreGui          = game:GetService('CoreGui')

local LocalPlayer = Players.LocalPlayer
local Mouse       = LocalPlayer:GetMouse()

if not workspace.CurrentCamera then
    workspace:GetPropertyChangedSignal('CurrentCamera'):Wait()
end
local Camera = workspace.CurrentCamera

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

--// ===================== Touch bridge + LinoriaLib loader =====================
-- LinoriaLib only reacts to Enum.UserInputType.MouseButton1, reads Mouse.X/Mouse.Y for hit tests
-- and drags, and loops on IsMouseButtonPressed. A finger produces none of these, so the menu
-- draws but ignores taps. This patches the library SOURCE before it is loaded:
--   X.UserInputType == MouseButton1      -> Touch.click(X)    (true for mouse click OR a touch)
--   IS:IsMouseButtonPressed(MouseButton1)-> Touch.pressed(..) (also true while a finger is down)
--   Mouse.X / Mouse.Y                    -> Touch.mx() / my() (finger position while touching)
-- The touch is read from the live InputObject (Position, UserInputState), so there is no
-- ordering race with the library's own InputBegan handlers.
local GuiService = game:GetService('GuiService')

-- If taps land about one top-bar height above/below your finger, change this (pixels).
-- Positive moves the tap point down. Default assumes touch Position includes the top-bar inset.
local TOUCH_Y_OFFSET = 0

local touchEnv = (type(getgenv) == 'function' and getgenv()) or _G
local Touch = { current = nil, patched = false }

local function touchLive()
    local t = Touch.current
    if t and t.UserInputState ~= Enum.UserInputState.End and t.UserInputState ~= Enum.UserInputState.Cancel then
        return t
    end
    return nil
end

local TouchBridge = {}
function TouchBridge.click(input)
    if typeof(input) ~= 'InputObject' then return false end
    local ty = input.UserInputType
    if ty == Enum.UserInputType.MouseButton1 then
        Touch.current = nil
        return true
    elseif ty == Enum.UserInputType.Touch then
        Touch.current = input
        return true
    end
    return false
end
function TouchBridge.pressed(real)
    return real or touchLive() ~= nil
end
function TouchBridge.mx()
    local t = Touch.current
    if t then return t.Position.X end
    return Mouse.X
end
function TouchBridge.my()
    local t = Touch.current
    if t then return t.Position.Y - GuiService:GetGuiInset().Y + TOUCH_Y_OFFSET end
    return Mouse.Y
end
touchEnv.__NexoTouch = TouchBridge

-- A real mouse moving again hands control back to Mouse.X/Y (hybrid devices).
connect(UserInputService.InputChanged, function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement then Touch.current = nil end
end)

local function patchLinoria(src)
    local nClick, nPress, nX, nY
    src, nPress = src:gsub('([%w_]+):IsMouseButtonPressed%(%s*Enum%.UserInputType%.MouseButton1%s*%)',
        function(obj)
            return '__NexoTouch.pressed(' .. obj .. ':IsMouseButtonPressed(Enum.UserInputType.MouseButton1))'
        end)
    src, nClick = src:gsub('([%w_%.]+)%.UserInputType%s*==%s*Enum%.UserInputType%.MouseButton1',
        function(v) return '__NexoTouch.click(' .. v .. ')' end)
    src, nX = src:gsub('%f[%w_]Mouse%.X%f[^%w_]', '__NexoTouch.mx()')
    src, nY = src:gsub('%f[%w_]Mouse%.Y%f[^%w_]', '__NexoTouch.my()')
    src = 'local __NexoTouch = (type(getgenv) == "function" and getgenv() or _G).__NexoTouch;\n' .. src
    return src, { click = nClick, pressed = nPress, mx = nX, my = nY }
end

local repo = 'https://raw.githubusercontent.com/violin-suzutsuki/LinoriaLib/main/'
local libSrc = game:HttpGet(repo .. 'Library.lua')
local patchStats
local Library
do
    local patchedSrc, stats = patchLinoria(libSrc)
    local fn, compileErr = loadstring(patchedSrc)
    if fn then
        local ok, res = pcall(fn)
        if ok and res then
            Library, patchStats, Touch.patched = res, stats, true
        else
            warn('[Nexo] patched LinoriaLib failed to run, using original: ' .. tostring(res))
        end
    else
        warn('[Nexo] patched LinoriaLib did not compile, using original: ' .. tostring(compileErr))
    end
    if not Library then
        touchEnv.__NexoTouch = nil
        Library = loadstring(libSrc)()
    end
end
local ThemeManager = loadstring(game:HttpGet(repo .. 'addons/ThemeManager.lua'))()
local SaveManager  = loadstring(game:HttpGet(repo .. 'addons/SaveManager.lua'))()

if patchStats then
    print(string.format('[Nexo] touch patch applied: click=%d held=%d mouseX=%d mouseY=%d',
        patchStats.click, patchStats.pressed, patchStats.mx, patchStats.my))
    if patchStats.click == 0 then
        warn('[Nexo] touch patch matched 0 click checks - library source layout differs, send me the print above.')
    end
end

--// ===================== UI =====================
local vp = Camera.ViewportSize
local winW = IsMobile and math.min(550, math.max(300, vp.X - 40)) or 550
local winH = IsMobile and math.min(600, math.max(260, vp.Y - 40)) or 600

local Window = Library:CreateWindow({
    Title = 'Nexo', Center = true, AutoShow = true,
    TabPadding = 8, MenuFadeTime = 0.2,
    Size = UDim2.fromOffset(winW, winH),
})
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
AimG:AddLabel('Aim key (PC)'):AddKeyPicker('AimKey', { Default = 'MB2', Mode = 'Hold', Text = 'Aimbot', NoUI = false })
AimG:AddDropdown('AimPart', { Values = { 'Head', 'HumanoidRootPart', 'UpperTorso', 'Torso' }, Default = 1, Text = 'Target part' })
AimG:AddSlider('AimSmooth', { Text = 'Smoothing', Default = 6, Min = 1, Max = 30, Rounding = 0, Suffix = 'x' })
AimG:AddSlider('AimFov', { Text = 'FOV radius', Default = 150, Min = 20, Max = 800, Rounding = 0, Suffix = 'px' })
AimG:AddSlider('AimMaxDist', { Text = 'Max distance', Default = 500, Min = 50, Max = 3000, Rounding = 0, Suffix = ' studs' })
AimG:AddToggle('AimTeamCheck', { Text = 'Team check', Default = true })
AimG:AddToggle('AimWallCheck', { Text = 'Wall check', Default = true })
AimG:AddToggle('AimFromCenter', { Text = 'Aim from screen center (touch)', Default = IsMobile,
    Tooltip = 'Touch devices have no mouse cursor, so FOV is measured from the screen center.' })

local SilentG = Tabs.Aimbot:AddRightGroupbox('Silent aim (unverified in this game)')
SilentG:AddToggle('SilentEnabled', { Text = 'Enable silent aim', Default = false, Tooltip = 'Spoofs Mouse.Hit / Mouse.Target. Only works if the game reads them.' })
SilentG:AddDropdown('SilentPart', { Values = { 'Head', 'HumanoidRootPart', 'UpperTorso', 'Torso' }, Default = 1, Text = 'Silent target part' })
SilentG:AddSlider('SilentFov', { Text = 'Silent FOV radius', Default = 200, Min = 20, Max = 800, Rounding = 0, Suffix = 'px' })

local FovG = Tabs.Aimbot:AddRightGroupbox('FOV circle')
FovG:AddToggle('FovShow', { Text = 'Show FOV circle', Default = true }):AddColorPicker('FovColor', { Default = Color3.fromRGB(255, 255, 255), Title = 'FOV color' })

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
EspG:AddLabel('Fallback color'):AddColorPicker('EspColor', { Default = Color3.fromRGB(255, 60, 60), Title = 'ESP color' })
EspG:AddSlider('EspMaxDist', { Text = 'Max distance', Default = 1500, Min = 100, Max = 5000, Rounding = 0, Suffix = ' studs' })
if DrawingMissing then
    EspG:AddLabel('This executor has no Drawing library:\nbox/name/health/tracers are disabled.\nUse Chams instead.', true)
end

-- Police tab
local PolG = Tabs.Police:AddLeftGroupbox('Auto taser')
PolG:AddLabel('Team/tool names are unknown for this game.\nSet them below to match what you see in-game.', true)
PolG:AddToggle('TaserEnabled', { Text = 'Auto taser', Default = false })
PolG:AddInput('TaserToolName', { Text = 'Taser tool name contains', Default = 'taser', Placeholder = 'e.g. taser' })
PolG:AddInput('TaserTargetTeams', { Text = 'Target teams (comma separated)', Default = '', Placeholder = 'e.g. Criminal, Wanted', Tooltip = 'Empty = any player not on your team' })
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

local PovG = Tabs.Misc:AddLeftGroupbox('Camera POV')
PovG:AddToggle('PovEnabled', { Text = 'Force camera POV distance', Default = false })
PovG:AddSlider('PovDistance', { Text = 'Distance (0 = first person)', Default = 0, Min = 0, Max = 30, Rounding = 1, Suffix = ' studs' })
PovG:AddLabel('Sets CameraMinZoomDistance and CameraMaxZoomDistance to the value above. 0 locks first person.', true)

local WeapG = Tabs.Misc:AddRightGroupbox('Weapon Color')
WeapG:AddToggle('WeaponColorEnabled', { Text = 'Recolor equipped weapon', Default = false })
WeapG:AddColorPicker('WeaponColor', { Default = Color3.fromRGB(255, 0, 0), Title = 'Weapon color' })
WeapG:AddLabel('Recolors every BasePart inside the currently equipped Tool. Unverified in this game: if San Diego renders guns through a separate ViewModel object instead of the Tool itself, this will have no visible effect - check Workspace or the Camera for a ViewModel-like folder and tell me its path if so.', true)

-- Settings tab
local MenuG = Tabs.Settings:AddLeftGroupbox('Menu')
MenuG:AddToggle('Watermark', { Text = 'Show watermark', Default = true })
MenuG:AddToggle('MenuButton', { Text = 'On-screen MENU button', Default = IsMobile,
    Tooltip = 'Floating button that opens/closes this menu (needed on touch devices).' })
MenuG:AddLabel('Menu keybind (PC)'):AddKeyPicker('MenuKeybind', { Default = 'RightShift', NoUI = true, Text = 'Menu keybind' })
MenuG:AddButton({ Text = 'Unload', Func = function() Library:Unload() end })
Library.ToggleKeybind = Options.MenuKeybind

Toggles.Watermark:OnChanged(function() Library:SetWatermarkVisibility(Toggles.Watermark.Value) end)
Library:SetWatermark('Nexo')
Library:SetWatermarkVisibility(true)

--// ===================== On-screen buttons (MENU / AIM) =====================
local touchGui = Instance.new('ScreenGui')
touchGui.Name = 'NexoTouch'
touchGui.ResetOnSpawn = false
touchGui.IgnoreGuiInset = true
touchGui.DisplayOrder = 999
local touchParentedOk = pcall(function() touchGui.Parent = guiParent() end)
if not touchParentedOk or not touchGui.Parent then
    pcall(function() touchGui.Parent = LocalPlayer:WaitForChild('PlayerGui') end)
end

local function makeButton(text, pos)
    local b = Instance.new('TextButton')
    b.Text = text
    b.Size = UDim2.fromOffset(64, 40)
    b.Position = pos
    b.AnchorPoint = Vector2.new(1, 0)
    b.BackgroundColor3 = Color3.fromRGB(25, 25, 25)
    b.BackgroundTransparency = 0.25
    b.TextColor3 = Color3.new(1, 1, 1)
    b.Font = Enum.Font.GothamBold
    b.TextSize = 14
    b.BorderSizePixel = 0
    b.AutoButtonColor = true
    b.Visible = false
    local corner = Instance.new('UICorner')
    corner.CornerRadius = UDim.new(0, 8)
    corner.Parent = b
    b.Parent = touchGui
    return b
end

local menuBtn = makeButton('MENU', UDim2.new(1, -12, 0, 60))
local aimBtn  = makeButton('AIM',  UDim2.new(1, -12, 0.5, 0))
aimBtn.Size = UDim2.fromOffset(72, 72)

local function toggleMenu()
    local ok = type(Library.Toggle) == 'function' and pcall(Library.Toggle, Library)
    if not ok and Library.ScreenGui then
        Library.ScreenGui.Enabled = not Library.ScreenGui.Enabled
    end
end
connect(menuBtn.MouseButton1Click, toggleMenu)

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
    SilentG:AddLabel('Executor lacks hookmetamethod,\nsilent aim unavailable.', true)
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
        return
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

--// ===================== Misc: movement =====================
connect(RunService.Heartbeat, function()
    local hum = getHum(LocalPlayer)
    if hum then
        if Toggles.SpeedEnabled.Value then hum.WalkSpeed = Options.SpeedValue.Value end
        if Toggles.JumpEnabled.Value then
            hum.UseJumpPower = true
            hum.JumpPower = Options.JumpValue.Value
        end
    end
    if Toggles.PovEnabled.Value then
        LocalPlayer.CameraMinZoomDistance = Options.PovDistance.Value
        LocalPlayer.CameraMaxZoomDistance = Options.PovDistance.Value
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
local origCameraMinZoom = LocalPlayer.CameraMinZoomDistance
local origCameraMaxZoom = LocalPlayer.CameraMaxZoomDistance
Toggles.PovEnabled:OnChanged(function(v)
    if not v then
        LocalPlayer.CameraMinZoomDistance = origCameraMinZoom
        LocalPlayer.CameraMaxZoomDistance = origCameraMaxZoom
    end
end)

--// ===================== Weapon color =====================
-- Recolors every BasePart inside the currently equipped Tool. Tracks the exact tool and its
-- original colors so switching tools, unequipping, disabling the toggle, or unloading all
-- revert cleanly instead of leaving a weapon stuck in the wrong color.
local weaponColorStore = {}
local coloredTool = nil
local function revertWeaponColor()
    for part, orig in pairs(weaponColorStore) do
        if part and part.Parent then part.Color = orig end
    end
    weaponColorStore = {}
    coloredTool = nil
end
local function applyWeaponColor()
    local tool = getChar(LocalPlayer) and getChar(LocalPlayer):FindFirstChildOfClass('Tool')
    if not Toggles.WeaponColorEnabled.Value or not tool then
        if coloredTool then revertWeaponColor() end
        return
    end
    if tool ~= coloredTool then
        revertWeaponColor()
        coloredTool = tool
        for _, part in ipairs(tool:GetDescendants()) do
            if part:IsA('BasePart') then weaponColorStore[part] = part.Color end
        end
    end
    local color = Options.WeaponColor.Value
    for part in pairs(weaponColorStore) do
        if part and part.Parent then part.Color = color end
    end
end
local weaponColorAccum = 0
connect(RunService.Heartbeat, function(dt)
    weaponColorAccum += dt
    if weaponColorAccum >= 0.1 then
        weaponColorAccum = 0
        pcall(applyWeaponColor)
    end
end)

--// ===================== Main render loop =====================
connect(RunService.RenderStepped, function()
    Camera = workspace.CurrentCamera

    menuBtn.Visible = Toggles.MenuButton and Toggles.MenuButton.Value or false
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

--// ===================== Settings managers + cleanup =====================
local function guarded(label, fn)
    local ok, err = pcall(fn)
    if not ok then
        warn('[Nexo] ' .. label .. ' failed: ' .. tostring(err))
        Library:Notify(label .. ' unavailable on this executor', 4)
    end
end

ThemeManager:SetLibrary(Library)
SaveManager:SetLibrary(Library)
SaveManager:IgnoreThemeSettings()
SaveManager:SetIgnoreIndexes({ 'MenuKeybind' })
guarded('Theme folder', function() ThemeManager:SetFolder('Nexo') end)
guarded('Config folder', function() SaveManager:SetFolder('Nexo/configs') end)
guarded('Config section', function() SaveManager:BuildConfigSection(Tabs.Settings) end)
guarded('Theme section', function() ThemeManager:ApplyToTab(Tabs.Settings) end)

Library:OnUnload(function()
    Alive = false
    touchEnv.__NexoTouch = nil
    for _, c in ipairs(Connections) do c:Disconnect() end
    for plr in pairs(esp) do removeEsp(plr) end
    fovCircle:Remove()
    touchGui:Destroy()
    applyFullbright(false)
    if Toggles.FovChanger.Value then Camera.FieldOfView = origFov end
    LocalPlayer.CameraMinZoomDistance = origCameraMinZoom
    LocalPlayer.CameraMaxZoomDistance = origCameraMaxZoom
    revertWeaponColor()
    Library.Unloaded = true
end)

guarded('Autoload config', function() SaveManager:LoadAutoloadConfig() end)

if DrawingMissing then
    Library:Notify('No Drawing library: use Chams for ESP, FOV circle is hidden', 6)
end

print('[Nexo] loaded, window should be visible now')

end) -- end scriptOk pcall

if not scriptOk then
    warn('[Nexo] FAILED TO LOAD: ' .. tostring(scriptErr))
end
