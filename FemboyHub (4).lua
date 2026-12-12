--[[
    Femboy Hub | Criminality | mobile-first
    Single file: UI library + ESP (box, health bar, name, bounty).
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

    -- Silent aim: UNSET until you know which call the gun uses (Misc > Shot probe).
    --   Method     = "Raycast" | "FindPartOnRay" | "FindPartOnRayWithIgnoreList"
    --              | "FindPartOnRayWithWhitelist" | "MouseHit"
    --   CallerName = optional script Name; only calls from that script are redirected.
    --                nil = every caller (can disturb camera/movement raycasts).
    SilentAim = {
        Method     = nil,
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
-- Palette follows the Linoria-style layout: flat dark panels, thin accent-bordered
-- groupboxes, sidebar tabs. Colors stay the hub's own pink, not Linoria's blue.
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
-- UI library
--------------------------------------------------------------------------------
local Library = {}
Library.__index = Library

-- Container: the shared element API. A Tab's Page and a GroupBox's Page are
-- both Containers, so AddToggle/AddSlider/etc work the same inside either.
local Container = {}
Container.__index = Container
local Tab = Container -- alias: tabs are containers with a button + visibility

local MIN_WINDOW = Vector2.new(300, 220)

local function ViewportSize()
    local camera = workspace.CurrentCamera
    return camera and camera.ViewportSize or Vector2.new(800, 450)
end

-- options.ConfigFile: file name for saved settings (needs writefile/readfile/isfile)
function Library.new(title, guiParent, options)
    options = options or {}
    local self = setmetatable({}, Library)
    self._connections = {}
    self._tabs = {}
    self._selected = nil
    self._flags = {}
    self._columnRows = {} -- {Frame, LeftColumn, RightColumn}
    self._configFile = options.ConfigFile
    self._loading = false
    self._saveQueued = false
    self._visible = true

    local viewport = ViewportSize()
    local width  = math.min(460, math.max(MIN_WINDOW.X, viewport.X - 40))
    local height = math.min(320, math.max(MIN_WINDOW.Y, viewport.Y - 70))

    self.Gui = New("ScreenGui", {
        Name = "FemboyHub",
        ResetOnSpawn = false,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        DisplayOrder = 50,
        Parent = guiParent,
    })

    self.Main = New("Frame", {
        Name = "Main",
        Parent = self.Gui,
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(width, height),
        BackgroundColor3 = Theme.Bg,
        BorderSizePixel = 0,
    }, { Corner(14), Stroke(Theme.Accent, 1.5, 0.35) })

    self.Scale = New("UIScale", { Parent = self.Main, Scale = 1 })

    local topbar = New("Frame", {
        Name = "Topbar",
        Parent = self.Main,
        Size = UDim2.new(1, 0, 0, 40),
        BackgroundColor3 = Theme.Panel,
        BorderSizePixel = 0,
    }, { Corner(14) })
    -- square off the bottom corners of the topbar
    New("Frame", {
        Parent = topbar,
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.fromScale(0, 1),
        Size = UDim2.new(1, 0, 0, 14),
        BackgroundColor3 = Theme.Panel,
        BorderSizePixel = 0,
    })

    New("TextLabel", {
        Parent = topbar,
        Position = UDim2.fromOffset(14, 0),
        Size = UDim2.new(1, -60, 1, 0),
        BackgroundTransparency = 1,
        Text = title,
        TextColor3 = Theme.Accent,
        TextXAlignment = Enum.TextXAlignment.Left,
        Font = Enum.Font.GothamBold,
        TextSize = 17,
    })

    local close = New("TextButton", {
        Parent = topbar,
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -8, 0.5, 0),
        Size = UDim2.fromOffset(30, 30),
        BackgroundColor3 = Theme.Panel2,
        Text = "–",
        TextColor3 = Theme.Text,
        Font = Enum.Font.GothamBold,
        TextSize = 18,
        AutoButtonColor = false,
    }, { Corner(8) })

    self.TabList = New("ScrollingFrame", {
        Name = "TabList",
        Parent = self.Main,
        Position = UDim2.fromOffset(8, 48),
        Size = UDim2.new(0, 104, 1, -56),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 0,
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        CanvasSize = UDim2.new(),
    }, { New("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }) })

    self.Pages = New("Frame", {
        Name = "Pages",
        Parent = self.Main,
        Position = UDim2.fromOffset(120, 48),
        Size = UDim2.new(1, -128, 1, -56),
        BackgroundTransparency = 1,
    })

    -- resize grip (bottom-right), keeps the top-left corner in place
    self.Grip = New("TextButton", {
        Name = "Grip",
        Parent = self.Main,
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -3, 1, -3),
        Size = UDim2.fromOffset(22, 22),
        BackgroundTransparency = 1,
        Text = "◢",
        TextColor3 = Theme.Dim,
        Font = Enum.Font.GothamBold,
        TextSize = 14,
        AutoButtonColor = false,
        ZIndex = 5,
    })

    -- floating launcher, reopens the window on tap
    self.Launcher = New("TextButton", {
        Name = "Launcher",
        Parent = self.Gui,
        Position = UDim2.new(0, 12, 0.5, -24),
        Size = UDim2.fromOffset(48, 48),
        BackgroundColor3 = Theme.Panel,
        Text = "🌸",
        TextSize = 24,
        Font = Enum.Font.GothamBold,
        AutoButtonColor = false,
        Visible = false,
    }, { Corner(24), Stroke(Theme.Accent, 1.5, 0.2) })

    -- toast area (top-right), visible even while the menu is hidden
    self.Notifications = New("Frame", {
        Name = "Notifications",
        Parent = self.Gui,
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -12, 0, 12),
        Size = UDim2.fromOffset(250, 400),
        BackgroundTransparency = 1,
    }, {
        New("UIListLayout", {
            Padding = UDim.new(0, 6),
            SortOrder = Enum.SortOrder.LayoutOrder,
            HorizontalAlignment = Enum.HorizontalAlignment.Right,
        }),
    })

    self:_makeDraggable(topbar, self.Main, nil)
    self:_makeDraggable(self.Launcher, self.Launcher, function()
        self:SetVisible(true)
    end)
    self:_makeResizable(self.Grip)

    close.Activated:Connect(function()
        self:SetVisible(false)
    end)

    return self
end

function Library:_connect(signal, fn)
    local connection = signal:Connect(fn)
    table.insert(self._connections, connection)
    return connection
end

function Library:_makeDraggable(handle, target, onTap)
    local dragging, moved = false, false
    local startPointer, startPosition

    self:_connect(handle.InputBegan, function(input)
        if not IsPointer(input) then
            return
        end
        dragging, moved = true, false
        startPointer = input.Position
        startPosition = target.Position
        local endConn
        endConn = input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then
                endConn:Disconnect()
                dragging = false
                if not moved and onTap then
                    onTap()
                end
            end
        end)
    end)

    self:_connect(UserInputService.InputChanged, function(input)
        if not dragging or not IsPointerMove(input) then
            return
        end
        local delta = input.Position - startPointer
        if delta.Magnitude > 6 then
            moved = true
        end
        if moved then
            target.Position = UDim2.new(
                startPosition.X.Scale, startPosition.X.Offset + delta.X,
                startPosition.Y.Scale, startPosition.Y.Offset + delta.Y
            )
        end
    end)
end

function Library:_makeResizable(grip)
    local resizing = false
    local startPointer, startSize, startPosition

    self:_connect(grip.InputBegan, function(input)
        if not IsPointer(input) then
            return
        end
        resizing = true
        startPointer = input.Position
        startSize = Vector2.new(self.Main.Size.X.Offset, self.Main.Size.Y.Offset)
        startPosition = self.Main.Position
        local endConn
        endConn = input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then
                endConn:Disconnect()
                resizing = false
            end
        end)
    end)

    self:_connect(UserInputService.InputChanged, function(input)
        if not resizing or not IsPointerMove(input) then
            return
        end
        local delta = input.Position - startPointer
        local viewport = ViewportSize()
        local newWidth = math.clamp(startSize.X + delta.X, MIN_WINDOW.X, math.max(MIN_WINDOW.X, viewport.X - 20))
        local newHeight = math.clamp(startSize.Y + delta.Y, MIN_WINDOW.Y, math.max(MIN_WINDOW.Y, viewport.Y - 20))
        self.Main.Size = UDim2.fromOffset(newWidth, newHeight)
        -- Main is center-anchored: shift by half the growth so the top-left stays put
        self.Main.Position = UDim2.new(
            startPosition.X.Scale, startPosition.X.Offset + (newWidth - startSize.X) / 2,
            startPosition.Y.Scale, startPosition.Y.Offset + (newHeight - startSize.Y) / 2
        )
        self:_applyColumnLayout()
    end)
end

local STACK_COLUMNS_BELOW = 360

function Library:_applyColumnLayout()
    local stacked = self.Main.AbsoluteSize.X < STACK_COLUMNS_BELOW
    for _, row in ipairs(self._columnRows) do
        local layout = row.Frame:FindFirstChildOfClass("UIListLayout")
        if layout then
            layout.FillDirection = stacked and Enum.FillDirection.Vertical or Enum.FillDirection.Horizontal
        end
        for _, column in ipairs({ row.Left, row.Right }) do
            if column then
                column.Size = stacked and UDim2.new(1, 0, 0, 0) or UDim2.new(0.5, -4, 0, 0)
            end
        end
    end
end

function Library:SetVisible(visible)
    self._visible = visible
    self.Launcher.Visible = not visible
    if visible then
        self.Main.Visible = true
        self.Scale.Scale = 0.92
        Tween(self.Scale, 0.15, { Scale = 1 })
    else
        Tween(self.Scale, 0.12, { Scale = 0.92 })
        task.delay(0.13, function()
            if not self._visible and self.Main then
                self.Main.Visible = false
            end
        end)
    end
end

-- Toast: title + text, fades in and out. seconds defaults to 3.
function Library:Notify(titleText, bodyText, seconds)
    if not self.Gui then
        return
    end
    local toast = New("CanvasGroup", {
        Parent = self.Notifications,
        Size = UDim2.fromOffset(250, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundColor3 = Theme.Panel,
        BorderSizePixel = 0,
        GroupTransparency = 1,
    }, {
        Corner(10),
        Stroke(Theme.Accent, 1.2, 0.4),
        New("UIPadding", {
            PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8),
            PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10),
        }),
        New("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }),
    })
    New("TextLabel", {
        Parent = toast,
        Size = UDim2.new(1, 0, 0, 18),
        BackgroundTransparency = 1,
        Text = titleText,
        TextColor3 = Theme.Accent,
        TextXAlignment = Enum.TextXAlignment.Left,
        Font = Enum.Font.GothamBold,
        TextSize = 14,
        LayoutOrder = 1,
    })
    New("TextLabel", {
        Parent = toast,
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        Text = bodyText,
        TextColor3 = Theme.Text,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        Font = Enum.Font.Gotham,
        TextSize = 13,
        LayoutOrder = 2,
    })

    Tween(toast, 0.2, { GroupTransparency = 0 })
    task.delay(seconds or 3, function()
        if toast.Parent then
            Tween(toast, 0.25, { GroupTransparency = 1 })
            task.delay(0.3, function()
                toast:Destroy()
            end)
        end
    end)
end

-- Flags: elements created with a flag name are saved and restored.
function Library:_register(flag, getter, setter)
    if flag then
        self._flags[flag] = { Get = getter, Set = setter }
    end
end

function Library:_queueSave()
    if self._loading or not self._configFile or self._saveQueued then
        return
    end
    self._saveQueued = true
    task.delay(0.6, function()
        self._saveQueued = false
        self:SaveConfig()
    end)
end

function Library:SaveConfig()
    if not self._configFile or type(writefile) ~= "function" then
        return false
    end
    local data = {}
    for flag, handle in pairs(self._flags) do
        data[flag] = handle.Get()
    end
    return (pcall(function()
        writefile(self._configFile, HttpService:JSONEncode(data))
    end))
end

function Library:LoadConfig()
    if not self._configFile or type(readfile) ~= "function" or type(isfile) ~= "function" then
        return false
    end
    local ok, data = pcall(function()
        if not isfile(self._configFile) then
            return nil
        end
        return HttpService:JSONDecode(readfile(self._configFile))
    end)
    if not ok or type(data) ~= "table" then
        return false
    end
    self._loading = true
    for flag, value in pairs(data) do
        local handle = self._flags[flag]
        -- only apply values whose type matches the element's current value
        if handle and typeof(value) == typeof(handle.Get()) then
            pcall(handle.Set, value)
        end
    end
    self._loading = false
    return true
end

function Library:_select(tab)
    for _, other in ipairs(self._tabs) do
        local active = (other == tab)
        other.Page.Visible = active
        Tween(other.Button, 0.15, {
            BackgroundColor3 = active and Theme.Accent or Theme.Panel,
            TextColor3 = active and Theme.Bg or Theme.Dim,
        })
    end
    self._selected = tab
end

function Library:AddTab(name)
    local tab = setmetatable({}, Tab)
    tab.Library = self

    tab.Button = New("TextButton", {
        Parent = self.TabList,
        Size = UDim2.new(1, 0, 0, 36),
        BackgroundColor3 = Theme.Panel,
        Text = name,
        TextColor3 = Theme.Dim,
        Font = Enum.Font.GothamMedium,
        TextSize = 14,
        AutoButtonColor = false,
        LayoutOrder = #self._tabs,
    }, { Corner(10) })

    tab.Page = New("ScrollingFrame", {
        Parent = self.Pages,
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 3,
        ScrollBarImageColor3 = Theme.Accent,
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        CanvasSize = UDim2.new(),
        Visible = false,
    }, {
        New("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }),
        New("UIPadding", { PaddingRight = UDim.new(0, 8), PaddingBottom = UDim.new(0, 26) }),
    })

    tab.Button.Activated:Connect(function()
        self:_select(tab)
    end)

    -- Linoria-style two-column row: tabs host side-by-side groupboxes
    tab.Columns = New("Frame", {
        Parent = tab.Page,
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
    }, {
        New("UIListLayout", {
            FillDirection = Enum.FillDirection.Horizontal,
            Padding = UDim.new(0, 8),
            SortOrder = Enum.SortOrder.LayoutOrder,
        }),
    })

    tab._columnRow = { Frame = tab.Columns, Left = nil, Right = nil }
    table.insert(self._columnRows, tab._columnRow)

    table.insert(self._tabs, tab)
    if not self._selected then
        self:_select(tab)
    end
    return tab
end

-- A titled, accent-bordered box (Linoria's groupbox). side: "left" or "right",
-- stacked as two even columns; omit side for a full-width box.
function Tab:AddGroupbox(title, side)
    local library = self.Library
    local column

    if side then
        column = self.Columns:FindFirstChild(side)
        if not column then
            column = New("Frame", {
                Name = side,
                Parent = self.Columns,
                Size = UDim2.new(0.5, -4, 0, 0),
                AutomaticSize = Enum.AutomaticSize.Y,
                BackgroundTransparency = 1,
                LayoutOrder = (side == "left") and 1 or 2,
            }, {
                New("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
            })
            if side == "left" then
                self._columnRow.Left = column
            else
                self._columnRow.Right = column
            end
        end
    else
        column = self.Page
    end

    local box = New("Frame", {
        Parent = column,
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundColor3 = Theme.Box,
        BorderSizePixel = 0,
    }, { Corner(10), Stroke(Theme.Accent, 1, 0.55) })

    New("TextLabel", {
        Parent = box,
        Position = UDim2.fromOffset(10, 6),
        Size = UDim2.new(1, -20, 0, 18),
        BackgroundTransparency = 1,
        Text = string.upper(title),
        TextColor3 = Theme.Accent,
        TextXAlignment = Enum.TextXAlignment.Left,
        Font = Enum.Font.GothamBold,
        TextSize = 12,
    })

    local groupbox = setmetatable({}, Container)
    groupbox.Library = library
    groupbox.Page = New("Frame", {
        Parent = box,
        Position = UDim2.fromOffset(0, 28),
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
    }, {
        New("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }),
        New("UIPadding", {
            PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10),
            PaddingBottom = UDim.new(0, 10),
        }),
    })
    return groupbox
end

function Container:AddSection(text)
    local row = New("Frame", {
        Parent = self.Page,
        Size = UDim2.new(1, 0, 0, 26),
        BackgroundTransparency = 1,
    })
    New("TextLabel", {
        Parent = row,
        Size = UDim2.new(1, 0, 0, 22),
        BackgroundTransparency = 1,
        Text = string.upper(text),
        TextColor3 = Theme.Accent,
        TextXAlignment = Enum.TextXAlignment.Left,
        Font = Enum.Font.GothamBold,
        TextSize = 12,
    })
    New("Frame", {
        Parent = row,
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.fromScale(0, 1),
        Size = UDim2.new(1, 0, 0, 1),
        BackgroundColor3 = Theme.Panel2,
        BorderSizePixel = 0,
    })
end

function Container:AddLabel(text)
    local label = New("TextLabel", {
        Parent = self.Page,
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = Theme.Dim,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        Font = Enum.Font.Gotham,
        TextSize = 13,
    })
    return {
        Set = function(_, newText)
            label.Text = newText
        end,
    }
end

function Container:AddButton(text, callback)
    local button = New("TextButton", {
        Parent = self.Page,
        Size = UDim2.new(1, 0, 0, 40),
        BackgroundColor3 = Theme.Panel2,
        Text = text,
        TextColor3 = Theme.Text,
        Font = Enum.Font.GothamMedium,
        TextSize = 14,
        AutoButtonColor = false,
    }, { Corner(10) })

    button.Activated:Connect(function()
        Tween(button, 0.08, { BackgroundColor3 = Theme.Accent })
        task.delay(0.12, function()
            if button.Parent then
                Tween(button, 0.15, { BackgroundColor3 = Theme.Panel2 })
            end
        end)
        local ok, err = pcall(callback)
        if not ok then
            warn("[FemboyHub] button error: " .. tostring(err))
        end
    end)

    return {
        SetText = function(_, newText)
            button.Text = newText
        end,
    }
end

-- flag: optional name; flagged elements are saved and restored by Save/LoadConfig
function Container:AddToggle(text, default, callback, flag)
    local library = self.Library
    local state = default and true or false

    local row = New("TextButton", {
        Parent = self.Page,
        Size = UDim2.new(1, 0, 0, 40),
        BackgroundColor3 = Theme.Panel,
        Text = "",
        AutoButtonColor = false,
    }, { Corner(10) })

    New("TextLabel", {
        Parent = row,
        Position = UDim2.fromOffset(12, 0),
        Size = UDim2.new(1, -70, 1, 0),
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = Theme.Text,
        TextXAlignment = Enum.TextXAlignment.Left,
        Font = Enum.Font.GothamMedium,
        TextSize = 14,
    })

    local track = New("Frame", {
        Parent = row,
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -10, 0.5, 0),
        Size = UDim2.fromOffset(42, 22),
        BackgroundColor3 = Theme.Off,
    }, { Corner(11) })

    local knob = New("Frame", {
        Parent = track,
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 3, 0.5, 0),
        Size = UDim2.fromOffset(16, 16),
        BackgroundColor3 = Color3.new(1, 1, 1),
    }, { Corner(8) })

    local function render()
        Tween(track, 0.15, { BackgroundColor3 = state and Theme.Accent or Theme.Off })
        Tween(knob, 0.15, { Position = state and UDim2.new(0, 23, 0.5, 0) or UDim2.new(0, 3, 0.5, 0) })
    end

    local function set(value, fire)
        state = value and true or false
        render()
        if fire then
            local ok, err = pcall(callback, state)
            if not ok then
                warn("[FemboyHub] toggle error: " .. tostring(err))
            end
            library:_queueSave()
        end
    end

    row.Activated:Connect(function()
        set(not state, true)
    end)

    render()
    if state then
        pcall(callback, state)
    end

    library:_register(flag, function() return state end, function(value) set(value, true) end)

    return {
        Set = function(_, value) set(value, true) end,
        Get = function() return state end,
    }
end

-- step: rounding step (default 1); suffix: appended to the shown value (e.g. " studs")
function Container:AddSlider(text, minValue, maxValue, default, callback, flag, step, suffix)
    local library = self.Library
    step = (step and step > 0) and step or 1
    suffix = suffix or ""

    local decimals = 0
    local scaled = step
    while scaled < 1 - 1e-9 and decimals < 3 do
        scaled = scaled * 10
        decimals = decimals + 1
    end

    local function snap(v)
        v = math.floor((v - minValue) / step + 0.5) * step + minValue
        return math.clamp(v, minValue, maxValue)
    end

    local value = snap(default)

    local frame = New("Frame", {
        Parent = self.Page,
        Size = UDim2.new(1, 0, 0, 56),
        BackgroundColor3 = Theme.Panel,
    }, { Corner(10) })

    New("TextLabel", {
        Parent = frame,
        Position = UDim2.fromOffset(12, 4),
        Size = UDim2.new(1, -110, 0, 22),
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = Theme.Text,
        TextXAlignment = Enum.TextXAlignment.Left,
        Font = Enum.Font.GothamMedium,
        TextSize = 14,
    })

    local valueLabel = New("TextLabel", {
        Parent = frame,
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -12, 0, 4),
        Size = UDim2.fromOffset(100, 22),
        BackgroundTransparency = 1,
        TextColor3 = Theme.Accent,
        TextXAlignment = Enum.TextXAlignment.Right,
        Font = Enum.Font.GothamBold,
        TextSize = 14,
    })

    -- tall invisible hit area so a thumb can grab it
    local hit = New("TextButton", {
        Parent = frame,
        Position = UDim2.new(0, 12, 0, 28),
        Size = UDim2.new(1, -24, 0, 24),
        BackgroundTransparency = 1,
        Text = "",
        AutoButtonColor = false,
    })

    local bar = New("Frame", {
        Parent = hit,
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.fromScale(0, 0.5),
        Size = UDim2.new(1, 0, 0, 8),
        BackgroundColor3 = Theme.Off,
        BorderSizePixel = 0,
    }, { Corner(4) })

    local fill = New("Frame", {
        Parent = bar,
        Size = UDim2.fromScale(0, 1),
        BackgroundColor3 = Theme.Accent,
        BorderSizePixel = 0,
    }, { Corner(4) })

    local function render()
        local alpha = (maxValue > minValue) and (value - minValue) / (maxValue - minValue) or 0
        fill.Size = UDim2.fromScale(math.clamp(alpha, 0, 1), 1)
        valueLabel.Text = string.format("%." .. decimals .. "f", value) .. suffix
    end

    local function set(newValue, fire)
        newValue = snap(newValue)
        if newValue == value and not fire then
            return
        end
        value = newValue
        render()
        if fire then
            local ok, err = pcall(callback, value)
            if not ok then
                warn("[FemboyHub] slider error: " .. tostring(err))
            end
            library:_queueSave()
        end
    end

    local function fromPointer(x)
        local width = bar.AbsoluteSize.X
        if width <= 0 then
            return
        end
        local alpha = math.clamp((x - bar.AbsolutePosition.X) / width, 0, 1)
        set(minValue + (maxValue - minValue) * alpha, true)
    end

    local dragging = false
    hit.InputBegan:Connect(function(input)
        if not IsPointer(input) then
            return
        end
        dragging = true
        fromPointer(input.Position.X)
        local endConn
        endConn = input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then
                endConn:Disconnect()
                dragging = false
            end
        end)
    end)

    library:_connect(UserInputService.InputChanged, function(input)
        if dragging and IsPointerMove(input) then
            fromPointer(input.Position.X)
        end
    end)

    render()
    pcall(callback, value)

    library:_register(flag, function() return value end, function(v) set(v, true) end)

    return {
        Set = function(_, v) set(v, true) end,
        Get = function() return value end,
    }
end

-- items: array of strings. Tap the header to expand, tap an item to pick it.
function Container:AddDropdown(text, items, default, callback, flag)
    local library = self.Library
    local HEADER_HEIGHT, ITEM_HEIGHT = 40, 32
    local selected = table.find(items, default) and default or items[1]
    local open = false

    local frame = New("Frame", {
        Parent = self.Page,
        Size = UDim2.new(1, 0, 0, HEADER_HEIGHT),
        BackgroundColor3 = Theme.Panel,
        ClipsDescendants = true,
    }, { Corner(10) })

    local header = New("TextButton", {
        Parent = frame,
        Size = UDim2.new(1, 0, 0, HEADER_HEIGHT),
        BackgroundTransparency = 1,
        Text = "",
        AutoButtonColor = false,
    })

    New("TextLabel", {
        Parent = header,
        Position = UDim2.fromOffset(12, 0),
        Size = UDim2.new(0.5, -12, 1, 0),
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = Theme.Text,
        TextXAlignment = Enum.TextXAlignment.Left,
        Font = Enum.Font.GothamMedium,
        TextSize = 14,
    })

    local valueLabel = New("TextLabel", {
        Parent = header,
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -12, 0, 0),
        Size = UDim2.new(0.5, -12, 1, 0),
        BackgroundTransparency = 1,
        TextColor3 = Theme.Accent,
        TextXAlignment = Enum.TextXAlignment.Right,
        Font = Enum.Font.GothamBold,
        TextSize = 13,
    })

    local list = New("Frame", {
        Parent = frame,
        Position = UDim2.fromOffset(0, HEADER_HEIGHT),
        Size = UDim2.new(1, 0, 0, #items * ITEM_HEIGHT),
        BackgroundTransparency = 1,
    }, { New("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }) })

    local buttons = {}

    local function render()
        valueLabel.Text = selected .. (open and "  ▴" or "  ▾")
        for item, button in pairs(buttons) do
            button.TextColor3 = (item == selected) and Theme.Accent or Theme.Dim
        end
    end

    local function setOpen(value)
        open = value
        Tween(frame, 0.15, {
            Size = UDim2.new(1, 0, 0, HEADER_HEIGHT + (open and #items * ITEM_HEIGHT or 0)),
        })
        render()
    end

    local function set(value, fire)
        if not table.find(items, value) then
            return
        end
        selected = value
        render()
        if fire then
            local ok, err = pcall(callback, selected)
            if not ok then
                warn("[FemboyHub] dropdown error: " .. tostring(err))
            end
            library:_queueSave()
        end
    end

    for index, item in ipairs(items) do
        local button = New("TextButton", {
            Parent = list,
            Size = UDim2.new(1, 0, 0, ITEM_HEIGHT),
            BackgroundTransparency = 1,
            Text = item,
            Font = Enum.Font.GothamMedium,
            TextSize = 13,
            AutoButtonColor = false,
            LayoutOrder = index,
        })
        button.Activated:Connect(function()
            set(item, true)
            setOpen(false)
        end)
        buttons[item] = button
    end

    header.Activated:Connect(function()
        setOpen(not open)
    end)

    render()
    pcall(callback, selected)

    library:_register(flag, function() return selected end, function(v) set(v, true) end)

    return {
        Set = function(_, v) set(v, true) end,
        Get = function() return selected end,
    }
end

-- A row of tappable color swatches. presets: array of Color3. onPick(color).
function Container:AddColorSwatches(text, presets, onPick)
    self:AddLabel(text)
    local row = New("Frame", {
        Parent = self.Page,
        Size = UDim2.new(1, 0, 0, 32),
        BackgroundTransparency = 1,
    }, {
        New("UIListLayout", {
            FillDirection = Enum.FillDirection.Horizontal,
            Padding = UDim.new(0, 8),
            SortOrder = Enum.SortOrder.LayoutOrder,
        }),
    })
    for _, color in ipairs(presets) do
        local swatch = New("TextButton", {
            Parent = row,
            Size = UDim2.fromOffset(32, 32),
            BackgroundColor3 = color,
            Text = "",
            AutoButtonColor = false,
        }, { Corner(16), Stroke(Theme.Text, 1, 0.7) })
        swatch.Activated:Connect(function()
            local ok, err = pcall(onPick, color)
            if not ok then
                warn("[FemboyHub] swatch error: " .. tostring(err))
            end
        end)
    end
end

function Library:Destroy()
    for _, connection in ipairs(self._connections) do
        connection:Disconnect()
    end
    table.clear(self._connections)
    if self.Gui then
        self.Gui:Destroy()
        self.Gui = nil
    end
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

local function CreateEntry(player)
    local gui = New("BillboardGui", {
        Name = player.Name,
        Parent = Esp._folder,
        AlwaysOnTop = true,
        LightInfluence = 0,
        ResetOnSpawn = false,
        Size = UDim2.fromScale(4.5, 6), -- scale = studs on a BillboardGui
        MaxDistance = Settings.MaxDistance,
        Enabled = false,
    })

    local box = New("Frame", {
        Parent = gui,
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
    }, { Stroke(Theme.Accent, 1.5, 0) })

    -- health: green vertical bar left of the box, number beside it
    local healthBack = New("Frame", {
        Parent = gui,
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
        Parent = gui,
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
        Parent = gui,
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
        Parent = gui,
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
        Parent = gui,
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
    Silent      = false,
    TeamCheck   = true,       -- shared with Punch aura: skip players on your own Team
    Priority    = "Screen",   -- "Screen" (closest to FOV center) | "Distance" (closest in studs) | "Health" (lowest HP)
}

-- Shared by Aimbot and Punch aura so "ignore my team" means the same thing everywhere.
local function IsEnemy(player)
    if not AimSettings.TeamCheck then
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

local function FindTarget(camera)
    local viewport = camera.ViewportSize
    local center = Vector2.new(viewport.X / 2, viewport.Y / 2)
    local cameraPosition = camera.CFrame.Position
    -- range is measured from the local character when it exists, since the camera
    -- can sit well behind or beside the player in third person
    local localRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    local rangeOrigin = (localRoot and localRoot.Position) or cameraPosition
    local candidates = {}

    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer and IsEnemy(player) then
            local character = player.Character
            local humanoid = character and character:FindFirstChildOfClass("Humanoid")
            local part = character and character:FindFirstChild(AimSettings.TargetPart)
            if humanoid and humanoid.Health > 0 and part and part:IsA("BasePart") then
                local position = part.Position
                if AimMath.IsSaneVector(position)
                    and (position - rangeOrigin).Magnitude <= AimSettings.AimDistance then
                    local screen, onScreen = camera:WorldToViewportPoint(position)
                    if onScreen and screen.Z > 0 then
                        local screenDistance = (Vector2.new(screen.X, screen.Y) - center).Magnitude
                        if screenDistance <= AimSettings.FovRadius then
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

    if AimSettings.Priority == "Distance" then
        table.sort(candidates, function(a, b) return a.WorldDistance < b.WorldDistance end)
    elseif AimSettings.Priority == "Health" then
        table.sort(candidates, function(a, b) return a.Humanoid.Health < b.Humanoid.Health end)
    else
        table.sort(candidates, function(a, b) return a.ScreenDistance < b.ScreenDistance end)
    end

    for _, candidate in ipairs(candidates) do
        if not AimSettings.WallCheck or IsVisible(camera, candidate.Character, candidate.Position) then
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

local function AimStep(dt)
    local camera = workspace.CurrentCamera
    local wantsTarget = AimSettings.Aimbot or AimSettings.Silent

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
        Aim.SilentCache = nil
        return
    end

    local target = FindTarget(camera)
    Aim.Target = target

    if AimSettings.Silent and target then
        Aim.SilentCache = { Position = target.Position, Part = target.Part, Time = os.clock() }
    else
        Aim.SilentCache = nil
    end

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
-- Hooks: silent aim + shot probe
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

local VALID_METHODS = {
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

local function SilentNamecall(self, method, ...)
    if method ~= Config.SilentAim.Method or self ~= Workspace then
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
        local redirected = AimMath.Redirect(origin, direction, cache.Position)
        if not redirected then
            return nil
        end
        return table.pack(origin, redirected, params)
    end

    -- FindPartOnRay, FindPartOnRayWithIgnoreList, FindPartOnRayWithWhitelist
    local ray = ...
    if typeof(ray) ~= "Ray" then
        return nil
    end
    local redirected = AimMath.Redirect(ray.Origin, ray.Direction, cache.Position)
    if not redirected then
        return nil
    end
    return table.pack(Ray.new(ray.Origin, redirected), select(2, ...))
end

local function SilentIndex(self, key)
    if self ~= Mouse then
        return nil
    end
    local cache = FreshSilent()
    if not cache then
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

-- Shot probe: counts workspace ray calls and remote fires per calling script.
local Probe = { Counts = {}, Keys = 0, Enabled = false, Alive = false }
local PROBE_MAX_KEYS = 60
local PROBE_RAY_METHODS = {
    Raycast = true,
    FindPartOnRay = true,
    FindPartOnRayWithIgnoreList = true,
    FindPartOnRayWithWhitelist = true,
}

local function ProbeNamecall(self, method)
    local label
    if PROBE_RAY_METHODS[method] and self == Workspace then
        label = method
    elseif (method == "FireServer" or method == "InvokeServer") and typeof(self) == "Instance" then
        label = method .. " " .. self.Name
    else
        return
    end
    local key = label .. " <- " .. (CallerName() or "?")
    local count = Probe.Counts[key]
    if count then
        Probe.Counts[key] = count + 1
    elseif Probe.Keys < PROBE_MAX_KEYS then
        Probe.Counts[key] = 1
        Probe.Keys += 1
    end
end

local function ProbeSummary()
    local entries = {}
    for key, count in pairs(Probe.Counts) do
        table.insert(entries, { key = key, count = count })
    end
    table.sort(entries, function(a, b)
        return a.count > b.count
    end)
    local lines = {}
    for index = 1, math.min(#entries, 6) do
        lines[index] = entries[index].count .. "x  " .. entries[index].key
    end
    if #lines == 0 then
        return "No calls logged yet. Reset counts, fire once, then read this."
    end
    return table.concat(lines, "\n")
end

local function SilentStatus()
    local method = Config.SilentAim.Method
    if not Hooks.Supported then
        return false, "Silent aim is gated: this executor lacks hookmetamethod, getnamecallmethod, checkcaller or newcclosure."
    end
    if not method then
        return false, "Silent aim is gated: Config.SilentAim.Method is unset. Use Misc > Shot probe to find which call your gun uses."
    end
    if not VALID_METHODS[method] then
        return false, "Silent aim is gated: Config.SilentAim.Method \"" .. tostring(method) .. "\" is not a supported method."
    end
    return true, "Silent aim method: " .. method
        .. (Config.SilentAim.CallerName and (" / caller: " .. Config.SilentAim.CallerName) or " / every caller")
end

local function OnNamecall(self, method, ...)
    if Probe.Enabled then
        ProbeNamecall(self, method)
    end
    if AimSettings.Silent and Config.SilentAim.Method and Config.SilentAim.Method ~= "MouseHit" then
        return SilentNamecall(self, method, ...)
    end
    return nil
end

local function OnIndex(self, key)
    if AimSettings.Silent and Config.SilentAim.Method == "MouseHit" then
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
local window = Library.new("Femboy Hub 🌸", guiParent, { ConfigFile = "FemboyHub.json" })
loading:Step(0.4, "building menu...")

local function Unload()
    loading:Close()
    Aim.Stop()
    Combat.Stop()
    Combat.StopBulletWatch()
    Probe.Alive = false
    Probe.Enabled = false
    Shared.OnNamecall = nil
    Shared.OnIndex = nil
    Esp.Stop()
    window:Destroy()
    if getgenv then
        getgenv().FemboyHubUnload = nil
    end
end
if getgenv then
    getgenv().FemboyHubUnload = Unload
end

local espTab = window:AddTab("ESP")
local espPlayers = espTab:AddGroupbox("Players", "left")
espPlayers:AddToggle("ESP enabled", Settings.ESP, function(v) Settings.ESP = v end, "esp.enabled")
espPlayers:AddToggle("Box", Settings.Box, function(v) Settings.Box = v end, "esp.box")
espPlayers:AddToggle("Health bar + number", Settings.Health, function(v) Settings.Health = v end, "esp.health")
espPlayers:AddToggle("Name", Settings.Name, function(v) Settings.Name = v end, "esp.name")
espPlayers:AddToggle("Bounty bar + number", Settings.Bounty, function(v) Settings.Bounty = v end, "esp.bounty")

local espRange = espTab:AddGroupbox("Range", "right")
espRange:AddSlider("Max distance", 100, 3000, Settings.MaxDistance, function(v) Settings.MaxDistance = v end, "esp.maxDistance", 50, " studs")
local bountyConfigured = Config.Bounty.Source ~= nil and Config.Bounty.Name ~= nil
espRange:AddLabel(bountyConfigured
    and ("Bounty source: " .. Config.Bounty.Source .. " / " .. Config.Bounty.Name
        .. (Config.Bounty.BarMax and (" / bar max " .. Config.Bounty.BarMax) or " / bar max unset (bar drawn full)"))
    or "Bounty source is UNSET. Fill Config.Bounty at the top of the script; the yellow bounty bar stays hidden until then.")

local aimTab = window:AddTab("Aim")
local aimbotBox = aimTab:AddGroupbox("Aimbot", "left")
aimbotBox:AddToggle("Aimbot", AimSettings.Aimbot, function(v) AimSettings.Aimbot = v end, "aim.enabled")
aimbotBox:AddToggle("Hold AIM button (off = always aim)", AimSettings.HoldButton, function(v) AimSettings.HoldButton = v end, "aim.holdButton")
aimbotBox:AddToggle("Wall check", AimSettings.WallCheck, function(v) AimSettings.WallCheck = v end, "aim.wallCheck")
aimbotBox:AddToggle("Show FOV circle", AimSettings.ShowFov, function(v) AimSettings.ShowFov = v end, "aim.showFov")
aimbotBox:AddDropdown("Target part", { "Head", "HumanoidRootPart" }, AimSettings.TargetPart, function(v) AimSettings.TargetPart = v end, "aim.targetPart")
aimbotBox:AddDropdown("Target priority", { "Screen", "Distance", "Health" }, AimSettings.Priority, function(v) AimSettings.Priority = v end, "aim.priority")
aimbotBox:AddToggle("Team check (shared with Punch aura)", AimSettings.TeamCheck, function(v) AimSettings.TeamCheck = v end, "aim.teamCheck")
aimbotBox:AddLabel("Team check only has anyone to skip if this game actually assigns Teams; if it doesn't, the toggle has nothing to filter.")

local aimTuning = aimTab:AddGroupbox("Tuning", "right")
aimTuning:AddSlider("FOV radius", 40, 400, AimSettings.FovRadius, function(v) AimSettings.FovRadius = v end, "aim.fov", 5, " px")
aimTuning:AddSlider("Smoothing (1 = snap)", 1, 20, AimSettings.Smoothing, function(v) AimSettings.Smoothing = v end, "aim.smoothing", 1)
aimTuning:AddSlider("Aim distance", 50, 1500, AimSettings.AimDistance, function(v) AimSettings.AimDistance = v end, "aim.distance", 10, " studs")
aimTuning:AddLabel("FOV, smoothing and distance are uncalibrated starting values. Tune them in game.")

local silentBox = aimTab:AddGroupbox("Silent aim")
local silentReady, silentReason = SilentStatus()
local silentLabel = silentBox:AddLabel(silentReason)
local silentToggle
silentToggle = silentBox:AddToggle("Silent aim", false, function(v)
    if v then
        local ready, reason = SilentStatus()
        local hooked = ready and (Config.SilentAim.Method == "MouseHit" and InstallIndexHook() or InstallNamecallHook())
        if not ready or not hooked then
            silentLabel:Set(ready and "Silent aim is gated: the hook failed to install on this executor." or reason)
            if silentToggle then
                silentToggle:Set(false)
            end
            return
        end
    end
    AimSettings.Silent = v
end)
silentBox:AddLabel("Uses the same FOV circle and target part as the aimbot.")

local combatTab = window:AddTab("Combat")
local punchBox = combatTab:AddGroupbox("Punch aura", "left")
punchBox:AddToggle("Punch aura", CombatSettings.PunchAura, function(v) CombatSettings.PunchAura = v end, "combat.punch")
punchBox:AddToggle("Face target", CombatSettings.PunchFace, function(v) CombatSettings.PunchFace = v end, "combat.punchFace")
punchBox:AddToggle("Wall check", CombatSettings.PunchWallCheck, function(v) CombatSettings.PunchWallCheck = v end, "combat.punchWall")
punchBox:AddLabel("Needs a melee Tool equipped. This swings and faces the target automatically; it does not teleport you, so it only lands hits within the server's own real range, same as swinging by hand. Shares the Aim tab's Team check, and reuses the aimbot's current target first when one is already found and in range.")

local punchTuning = combatTab:AddGroupbox("Tuning", "right")
punchTuning:AddSlider("Range", 2, 30, CombatSettings.PunchRange, function(v) CombatSettings.PunchRange = v end, "combat.punchRange", 1, " studs")
punchTuning:AddSlider("Interval", 0.1, 2, CombatSettings.PunchInterval, function(v) CombatSettings.PunchInterval = v end, "combat.punchInterval", 0.1, " s")
punchTuning:AddLabel("Range and interval are uncalibrated starting values. Tune them in game.")

local miscTab = window:AddTab("Misc")
local visualsBox = miscTab:AddGroupbox("Gun color", "left")
local gunColorLabel = visualsBox:AddLabel("Recolors the currently equipped tool. Cosmetic only; a texture-painted gun may not visibly change.")
visualsBox:AddColorSwatches("Presets", {
    Theme.Accent, Color3.fromRGB(255, 70, 70), Color3.fromRGB(80, 255, 120),
    Color3.fromRGB(90, 160, 255), Theme.Yellow, Color3.new(0, 0, 0), Color3.new(1, 1, 1),
}, function(color)
    local ok, err = Combat.RecolorGun(color)
    gunColorLabel:Set(ok and "Gun recolored." or err)
end)
visualsBox:AddButton("Reset gun color", function()
    Combat.ResetGunColor()
    gunColorLabel:Set("Colors reset to original.")
end)

local bulletBox = miscTab:AddGroupbox("Bullet track", "right")
bulletBox:AddLabel("Heuristic: trails any fast, unanchored part. Not a confirmed bullet format for this build, so false trails on thrown or launched objects are possible.")
local bulletToggle
bulletToggle = bulletBox:AddToggle("Bullet track", false, function(v)
    CombatSettings.BulletTrack = v
    if v then
        Combat.StartBulletWatch()
    end
end, "combat.bulletTrack")
bulletBox:AddSlider("Velocity threshold", 10, 300, CombatSettings.BulletVelocity, function(v) CombatSettings.BulletVelocity = v end, "combat.bulletVelocity", 5, " studs/s")
bulletBox:AddSlider("Trail lifetime", 0.1, 2, CombatSettings.BulletTrailLife, function(v) CombatSettings.BulletTrailLife = v end, "combat.bulletLife", 0.1, " s")
bulletBox:AddColorSwatches("Trail color", {
    Theme.Yellow, Theme.Accent, Color3.fromRGB(255, 70, 70), Color3.fromRGB(90, 160, 255), Color3.new(1, 1, 1),
}, function(color)
    CombatSettings.BulletColor = color
end)
local bulletProbeLabel = bulletBox:AddLabel("Probe is off.")
bulletBox:AddButton("Probe fast parts (5s)", function()
    BulletProbe.Start(5)
    bulletProbeLabel:Set("Probing for 5 seconds...")
    task.delay(5.2, function()
        bulletProbeLabel:Set(BulletProbe.Summary())
    end)
end)

local hubBox = miscTab:AddGroupbox("Hub", "left")
hubBox:AddButton("Hide menu (tap 🌸 to reopen)", function() window:SetVisible(false) end)
hubBox:AddButton("ESP diagnostics", function()
    window:Notify("ESP diagnostics", Esp.Diagnose(), 12)
end)
hubBox:AddButton("Save settings now", function()
    window:Notify("Femboy Hub", window:SaveConfig() and "Settings saved." or "Could not save: executor has no writefile.", 3)
end)
hubBox:AddButton("Unload Femboy Hub", Unload)

local probeBox = miscTab:AddGroupbox("Shot probe", "right")
probeBox:AddLabel("Logs which ray calls and remotes fire, per script. Camera and movement scripts add noise: reset, fire once, then read the entries that jump.")
local probeLabel = probeBox:AddLabel("Probe is off.")
local probeToggle
probeToggle = probeBox:AddToggle("Shot probe", false, function(v)
    if v and not InstallNamecallHook() then
        probeLabel:Set("Probe is gated: this executor lacks hookmetamethod, getnamecallmethod, checkcaller or newcclosure.")
        if probeToggle then
            probeToggle:Set(false)
        end
        return
    end
    Probe.Enabled = v
    probeLabel:Set(v and ProbeSummary() or "Probe is off.")
end)
probeBox:AddButton("Reset probe counts", function()
    Probe.Counts = {}
    Probe.Keys = 0
    if Probe.Enabled then
        probeLabel:Set(ProbeSummary())
    end
end)

Shared.OnNamecall = OnNamecall
Shared.OnIndex = OnIndex

Probe.Alive = true
task.spawn(function()
    while Probe.Alive do
        task.wait(1)
        if Probe.Alive and Probe.Enabled then
            probeLabel:Set(ProbeSummary())
        end
    end
end)

loading:Step(0.7, "starting esp...")
Esp.Start(guiParent)
loading:Step(0.85, "starting aim...")
Aim.Start(guiParent)
Combat.Start()
window:_applyColumnLayout()
local restored = window:LoadConfig()
loading:Finish()
window:Notify("Femboy Hub", restored and "Settings restored. Tap the 🌸 button to reopen the menu after hiding it." or "Ready. Tap the – button to hide the menu, 🌸 to reopen.", 4)
