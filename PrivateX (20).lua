--[[
    Private X | Criminality | mobile-first
    Single file: own Linoria-style menu + ESP (box, health bar, name, bounty).
    No Drawing library needed: ESP is screen-space Frames in a ScreenGui.
]]

local Players          = game:GetService("Players")
local RunService       = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService     = game:GetService("TweenService")
local HttpService      = game:GetService("HttpService")
local SoundService     = game:GetService("SoundService")

local LocalPlayer = Players.LocalPlayer

--------------------------------------------------------------------------------
-- Config: every game-dependent value lives here.
-- Bounty: the storage location for this build is unknown. "Auto" searches for
-- numeric values or attributes whose name contains "bounty" (a heuristic;
-- ESP diagnostics shows what it picked). To force one, set Source to
-- "Attribute" | "CharacterAttribute" | "Leaderstats" | "PlayerValue" and Name.
--------------------------------------------------------------------------------
local Config = {
    Bounty = {
        Source = "Auto",
        Name   = nil,
        BarMax = nil,   -- unknown; the bar is drawn full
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
    -- plain loading screen without the banner. Needs HttpGet, writefile and getcustomasset.
    LoadingScreen = {
        BannerUrl = nil,
    },

    -- Bullet track: no confirmed bullet format for this build, so detection is a
    -- heuristic (a small BasePart that appears near you and moves fast; speed is
    -- measured from its displacement, so anchored and tweened bullets count too),
    -- not a real signature. NamePattern/ClassName narrow it once you know the real
    -- instance (see the bullet probe in Misc).
    BulletTrack = {
        NamePattern = nil, -- Lua pattern matched against the part's Name; nil = any name
        ClassName   = nil, -- exact ClassName to require; nil = any BasePart
    },
}

--------------------------------------------------------------------------------
-- Shared helpers
--------------------------------------------------------------------------------
-- LinoriaLib's default blue palette, shared by the loading screen, button and overlays.
local Theme = {
    Bg      = Color3.fromRGB(20, 20, 20),
    Panel   = Color3.fromRGB(28, 28, 28),
    Panel2  = Color3.fromRGB(36, 36, 36),
    Box     = Color3.fromRGB(24, 24, 24),
    Off     = Color3.fromRGB(50, 50, 50),
    Accent  = Color3.fromRGB(0, 85, 255),
    Text    = Color3.fromRGB(255, 255, 255),
    Dim     = Color3.fromRGB(170, 170, 170),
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
-- UI library: Private X's own, Linoria-styled. No downloads or source patching.
-- Mouse and touch. Color pickers and dropdowns open inline so nothing is clipped.
--------------------------------------------------------------------------------
local CONFIG_FILE = "PrivateX.json"

local function CreateUILibrary(guiParent)
    local Toggles, Options = {}, {}
    local Library = { Unloaded = false, ToggleKeybind = nil }
    local connections, unloadCallbacks = {}, {}
    local black = Color3.new(0, 0, 0)
    -- Open dropdown lists, shared across every tab/groupbox, so opening one
    -- closes any other that was left open instead of stacking.
    local OpenDropdowns = {}
    local function CloseOtherDropdowns(except)
        for list in pairs(OpenDropdowns) do
            if list ~= except then
                list.Visible = false
                OpenDropdowns[list] = nil
            end
        end
    end

    local function Connect(signal, handler)
        table.insert(connections, signal:Connect(handler))
    end

    local function Call(handler, ...)
        if handler then
            local ok, err = pcall(handler, ...)
            if not ok then
                warn("[Private X] UI callback: " .. tostring(err))
            end
        end
    end

    local gui = New("ScreenGui", {
        Name = "PrivateXMenu",
        ResetOnSpawn = false,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        DisplayOrder = 40,
        Parent = guiParent,
    })

    -- shared drag handling: only the input that started a drag can move it
    local drag = nil -- { Input, Move, Release }
    local function StartDrag(input, move, release)
        if drag then
            return
        end
        drag = { Input = input, Move = move, Release = release }
        move(input.Position)
    end
    Connect(UserInputService.InputChanged, function(input)
        if drag and (input == drag.Input or (drag.Input.UserInputType == Enum.UserInputType.MouseButton1
            and input.UserInputType == Enum.UserInputType.MouseMovement)) then
            drag.Move(input.Position)
        end
    end)
    Connect(UserInputService.InputEnded, function(input)
        if drag and (input == drag.Input or (drag.Input.UserInputType == Enum.UserInputType.MouseButton1
            and input.UserInputType == Enum.UserInputType.MouseButton1)) then
            local release = drag.Release
            drag = nil
            Call(release)
        end
    end)

    local listening = nil -- key picker waiting for a key
    Connect(UserInputService.InputBegan, function(input, processed)
        if input.UserInputType ~= Enum.UserInputType.Keyboard then
            return
        end
        if listening then
            local picker = listening
            listening = nil
            picker:SetValue(input.KeyCode.Name)
        elseif not processed and Library.ToggleKeybind and input.KeyCode.Name == Library.ToggleKeybind.Value then
            Library:Toggle()
        end
    end)

    local function Box(parent, props)
        props.Parent = parent
        props.BorderColor3 = props.BorderColor3 or Theme.Off
        props.BackgroundColor3 = props.BackgroundColor3 or Theme.Panel
        return New("Frame", props)
    end

    local function Text(parent, text, props)
        local merged = {
            Parent = parent,
            BackgroundTransparency = 1,
            Text = text,
            TextColor3 = Theme.Text,
            TextStrokeTransparency = 0.5,
            TextXAlignment = Enum.TextXAlignment.Left,
            Font = Enum.Font.Code,
            TextSize = 14,
            Size = UDim2.new(1, 0, 0, 16),
        }
        for key, value in pairs(props or {}) do
            merged[key] = value
        end
        return New("TextLabel", merged)
    end

    local function Button(parent, text, props)
        local merged = {
            Parent = parent,
            BackgroundColor3 = Theme.Panel,
            BorderColor3 = black,
            AutoButtonColor = false,
            Text = text,
            TextColor3 = Theme.Text,
            Font = Enum.Font.Code,
            TextSize = 14,
            Size = UDim2.new(1, 0, 0, 22),
        }
        for key, value in pairs(props or {}) do
            merged[key] = value
        end
        return New("TextButton", merged)
    end

    local function List(parent, padding)
        return New("UIListLayout", {
            Parent = parent,
            SortOrder = Enum.SortOrder.LayoutOrder,
            Padding = UDim.new(0, padding),
        })
    end

    local function Stack(parent)
        local frame = New("Frame", {
            Parent = parent,
            BackgroundTransparency = 1,
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
        })
        List(frame, 3)
        return frame
    end

    local function OnChangedMethod(self, handler)
        self.Changed = handler
        Call(handler, self.Value)
    end

    -- a horizontal value bar; returns redraw(fraction, text)
    local function Bar(parent, page, onFraction)
        local bar = New("TextButton", {
            Parent = parent,
            Size = UDim2.new(1, -2, 0, 18),
            BackgroundColor3 = Theme.Panel,
            BorderColor3 = black,
            AutoButtonColor = false,
            Text = "",
        })
        local fill = Box(bar, { BackgroundColor3 = Theme.Accent, BorderSizePixel = 0, Size = UDim2.fromScale(0, 1) })
        local label = Text(bar, "", { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 2 })
        bar.InputBegan:Connect(function(input)
            if not IsPointer(input) then
                return
            end
            page.ScrollingEnabled = false -- or the column scrolls under the finger
            StartDrag(input, function(position)
                local width = math.max(bar.AbsoluteSize.X, 1)
                onFraction(math.clamp((position.X - bar.AbsolutePosition.X) / width, 0, 1))
            end, function()
                page.ScrollingEnabled = true
            end)
        end)
        return function(fraction, text)
            fill.Size = UDim2.fromScale(math.clamp(fraction, 0, 1), 1)
            label.Text = text
        end
    end

    local function Groupbox(page, title)
        local frame = Box(page, { Size = UDim2.new(1, -2, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundColor3 = Theme.Bg })
        Box(frame, { Size = UDim2.new(1, 0, 0, 2), BackgroundColor3 = Theme.Accent, BorderSizePixel = 0 })
        local content = New("Frame", {
            Parent = frame,
            Position = UDim2.fromOffset(6, 6),
            Size = UDim2.new(1, -12, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
        })
        List(content, 6)
        New("UIPadding", { Parent = content, PaddingBottom = UDim.new(0, 8) })

        local box, order = {}, 0
        local function Row()
            order += 1
            local row = Stack(content)
            row.LayoutOrder = order
            return row
        end
        Text(Row(), title)

        function box:AddToggle(flag, info)
            local row = Row()
            local button = New("TextButton", { Parent = row, BackgroundTransparency = 1, Text = "",
                Size = UDim2.new(1, 0, 0, 20) })
            local check = Box(button, { Position = UDim2.fromOffset(1, 3), Size = UDim2.fromOffset(14, 14),
                BorderColor3 = black })
            Text(button, info.Text, { Position = UDim2.fromOffset(22, 2), Size = UDim2.new(1, -22, 0, 16) })
            local toggle = { Value = info.Default == true, Callback = info.Callback, OnChanged = OnChangedMethod }
            local function Draw()
                check.BackgroundColor3 = toggle.Value and Theme.Accent or Theme.Panel
            end
            function toggle:SetValue(value)
                self.Value = value == true
                Draw()
                Call(self.Callback, self.Value)
                Call(self.Changed, self.Value)
            end
            button.Activated:Connect(function()
                toggle:SetValue(not toggle.Value)
            end)
            Draw()
            Toggles[flag] = toggle
            return toggle
        end

        function box:AddSlider(flag, info)
            local row = Row()
            Text(row, info.Text)
            local slider = { Value = info.Default, Callback = info.Callback, OnChanged = OnChangedMethod }
            local redraw
            local function Round(value)
                local scale = 10 ^ (info.Rounding or 0)
                return math.clamp(math.floor(value * scale + 0.5) / scale, info.Min, info.Max)
            end
            local function Draw()
                redraw((slider.Value - info.Min) / (info.Max - info.Min),
                    tostring(slider.Value) .. (info.Suffix or ""))
            end
            function slider:SetValue(value)
                value = tonumber(value)
                if not value then
                    return
                end
                value = Round(value)
                if value == self.Value then
                    return
                end
                self.Value = value
                Draw()
                Call(self.Callback, value)
                Call(self.Changed, self.Value)
            end
            redraw = Bar(row, page, function(fraction)
                slider:SetValue(info.Min + (info.Max - info.Min) * fraction)
            end)
            Draw()
            Options[flag] = slider
            return slider
        end

        function box:AddDropdown(flag, info)
            local row = Row()
            Text(row, info.Text)
            local head = Button(row, "", { Size = UDim2.new(1, -2, 0, 22) })
            local list = Stack(row)
            list.Visible = false
            local dropdown = { Value = info.Default, Callback = info.Callback, OnChanged = OnChangedMethod }
            local function Draw()
                head.Text = tostring(dropdown.Value) .. "  ▼"
            end
            function dropdown:SetValue(value)
                if not table.find(info.Values, value) then
                    return
                end
                self.Value = value
                Draw()
                Call(self.Callback, value)
                Call(self.Changed, self.Value)
            end
            head.Activated:Connect(function()
                local opening = not list.Visible
                CloseOtherDropdowns(list)
                list.Visible = opening
                OpenDropdowns[list] = opening or nil
            end)
            for index, value in ipairs(info.Values) do
                local choice = Button(list, value, { LayoutOrder = index, Size = UDim2.new(1, -2, 0, 22),
                    BackgroundColor3 = Theme.Bg })
                choice.Activated:Connect(function()
                    list.Visible = false
                    OpenDropdowns[list] = nil
                    dropdown:SetValue(value)
                end)
            end
            Draw()
            Options[flag] = dropdown
            return dropdown
        end

        function box:AddButton(text, handler)
            local button = Button(Row(), text, { Size = UDim2.new(1, -2, 0, 24) })
            button.Activated:Connect(function()
                Call(handler)
            end)
            return button
        end

        function box:AddLabel(text, wrap)
            local row = Row()
            local head = New("Frame", { Parent = row, BackgroundTransparency = 1,
                Size = UDim2.new(1, 0, 0, 18), AutomaticSize = Enum.AutomaticSize.Y })
            local textLabel = Text(head, text, { TextWrapped = wrap == true,
                AutomaticSize = Enum.AutomaticSize.Y, Size = UDim2.new(1, wrap and 0 or -40, 0, 18) })
            local label = {}
            function label:SetText(value)
                textLabel.Text = value
            end

            function label:AddColorPicker(flag, info)
                local swatch = Button(head, "", { AnchorPoint = Vector2.new(1, 0),
                    Position = UDim2.new(1, -2, 0, 1), Size = UDim2.fromOffset(32, 16) })
                local panel = Stack(row)
                panel.Visible = false
                local picker = { Value = info.Default, Callback = info.Callback, OnChanged = OnChangedMethod }
                local redraws = {}
                local function Draw()
                    swatch.BackgroundColor3 = picker.Value
                    for _, redraw in ipairs(redraws) do
                        redraw()
                    end
                end
                function picker:SetValueRGB(color)
                    self.Value = color
                    Draw()
                    Call(self.Callback, color)
                    Call(self.Changed, color)
                end
                for _, channel in ipairs({ "R", "G", "B" }) do
                    local redraw
                    redraw = Bar(panel, page, function(fraction)
                        local color = picker.Value
                        local parts = { R = color.R, G = color.G, B = color.B }
                        parts[channel] = math.floor(fraction * 255 + 0.5) / 255
                        picker:SetValueRGB(Color3.new(parts.R, parts.G, parts.B))
                    end)
                    table.insert(redraws, function()
                        local amount = picker.Value[channel]
                        redraw(amount, channel .. " " .. math.floor(amount * 255 + 0.5))
                    end)
                end
                swatch.Activated:Connect(function()
                    panel.Visible = not panel.Visible
                end)
                Draw()
                Options[flag] = picker
                return self
            end

            function label:AddKeyPicker(flag, info)
                local button = Button(head, "", { AnchorPoint = Vector2.new(1, 0),
                    Position = UDim2.new(1, -2, 0, 0), Size = UDim2.fromOffset(90, 18) })
                local picker = { Value = info.Default, OnChanged = OnChangedMethod }
                function picker:SetValue(value)
                    self.Value = value
                    button.Text = value
                    Call(self.Changed, value)
                end
                button.Activated:Connect(function()
                    button.Text = "press..."
                    listening = picker
                end)
                button.Text = picker.Value
                Options[flag] = picker
                return self
            end

            return label
        end

        return box
    end

    function Library:CreateWindow(info)
        local window = {}
        local holder = Box(gui, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
            Size = info.Size, BorderColor3 = Theme.Accent, BorderMode = Enum.BorderMode.Inset, Active = true })
        window.Holder = holder

        local title = New("TextButton", { Parent = holder, BackgroundTransparency = 1, AutoButtonColor = false,
            Text = "", Size = UDim2.new(1, 0, 0, 26) })
        Text(title, info.Title, { Position = UDim2.fromOffset(8, 5), TextSize = 16 })
        title.InputBegan:Connect(function(input)
            if not IsPointer(input) then
                return
            end
            local from, start = input.Position, holder.Position
            StartDrag(input, function(position)
                local delta = position - from
                holder.Position = UDim2.new(start.X.Scale, start.X.Offset + delta.X,
                    start.Y.Scale, start.Y.Offset + delta.Y)
            end)
        end)

        local tabBar = New("Frame", { Parent = holder, BackgroundTransparency = 1,
            Position = UDim2.fromOffset(8, 28), Size = UDim2.new(1, -16, 0, 24) })
        New("UIListLayout", { Parent = tabBar, FillDirection = Enum.FillDirection.Horizontal,
            SortOrder = Enum.SortOrder.LayoutOrder })
        local body = Box(holder, { Position = UDim2.fromOffset(8, 54), Size = UDim2.new(1, -16, 1, -62),
            BackgroundColor3 = Theme.Bg })

        local tabs = {}
        local function Select(chosen)
            for _, tab in ipairs(tabs) do
                tab.Page.Visible = tab == chosen
                tab.Button.BackgroundColor3 = tab == chosen and Theme.Bg or Theme.Panel
                tab.Button.TextColor3 = tab == chosen and Theme.Accent or Theme.Text
            end
        end

        function window:AddTab(name)
            local tab = {}
            tab.Button = Button(tabBar, name, { LayoutOrder = #tabs + 1, BorderColor3 = Theme.Off,
                TextScaled = true })
            New("UITextSizeConstraint", { Parent = tab.Button, MaxTextSize = 14, MinTextSize = 8 })
            tab.Page = New("Frame", { Parent = body, BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1),
                Visible = false })
            local columns = {}
            for side = 0, 1 do
                local column = New("ScrollingFrame", { Parent = tab.Page, BackgroundTransparency = 1,
                    BorderSizePixel = 0, Position = UDim2.new(side * 0.5, side == 0 and 6 or 3, 0, 6),
                    Size = UDim2.new(0.5, -9, 1, -12), CanvasSize = UDim2.new(),
                    AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollBarThickness = 2 })
                List(column, 8)
                New("UIPadding", { Parent = column, PaddingTop = UDim.new(0, 1), PaddingLeft = UDim.new(0, 1),
                    PaddingRight = UDim.new(0, 1) })
                columns[side + 1] = column
            end
            function tab:AddLeftGroupbox(boxTitle)
                return Groupbox(columns[1], boxTitle)
            end
            function tab:AddRightGroupbox(boxTitle)
                return Groupbox(columns[2], boxTitle)
            end
            tab.Button.Activated:Connect(function()
                Select(tab)
            end)
            table.insert(tabs, tab)
            for _, other in ipairs(tabs) do
                other.Button.Size = UDim2.new(1 / #tabs, -2, 1, 0)
            end
            Select(tabs[1])
            return tab
        end

        Library.Holder = holder
        return window
    end

    function Library:Toggle()
        if self.Holder then
            self.Holder.Visible = not self.Holder.Visible
        end
    end

    local notices = New("Frame", { Parent = gui, BackgroundTransparency = 1,
        Position = UDim2.fromOffset(8, 60), Size = UDim2.fromOffset(280, 300) })
    List(notices, 6)

    function Library:Notify(text, seconds)
        if self.Unloaded then
            return
        end
        local note = Box(notices, { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
            BorderColor3 = black })
        Box(note, { Size = UDim2.new(0, 2, 1, 0), BackgroundColor3 = Theme.Accent, BorderSizePixel = 0 })
        Text(note, text, { Position = UDim2.fromOffset(8, 0), Size = UDim2.new(1, -12, 0, 22),
            TextWrapped = true, AutomaticSize = Enum.AutomaticSize.Y })
        task.delay(seconds or 4, function()
            note:Destroy()
        end)
    end

    function Library:OnUnload(handler)
        table.insert(unloadCallbacks, handler)
    end

    function Library:Unload()
        for _, handler in ipairs(unloadCallbacks) do
            Call(handler)
        end
        table.clear(unloadCallbacks)
        self.Unloaded = true
        for _, connection in ipairs(connections) do
            connection:Disconnect()
        end
        gui:Destroy()
    end

    return Library, Toggles, Options
end

-- Linoria-style Open/Close button: Linoria only toggles by key, phones need
-- something to tap. Draggable; returns setOpen(bool) and destroy().
local function CreateLauncher(guiParent, onTap)
    local gui = New("ScreenGui", {
        Name = "PrivateXLauncher",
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
-- Living character only. The root falls back for rigs without HumanoidRootPart.
local function GetBody(player)
    local character = player.Character
    if not (character and character.Parent) then
        return nil
    end
    local humanoid = character:FindFirstChildOfClass("Humanoid")
    if not humanoid or humanoid.Health <= 0 then
        return nil
    end
    local root = character:FindFirstChild("HumanoidRootPart")
        or character:FindFirstChild("Torso")
        or character:FindFirstChild("UpperTorso")
        or character.PrimaryPart
    if not (root and root:IsA("BasePart")) then
        return nil
    end
    return character, humanoid, root
end

local Settings = {
    ESP         = true,
    Box         = true,
    Health      = true,
    Name        = true,
    Bounty      = true,
    Distance    = true,
    MaxDistance = 1500,

    BoxColor      = Theme.Accent,
    NameColor     = Theme.Text,
    DistanceColor = Theme.Dim,
    HealthColor   = Theme.Green,
}

local BOUNTY_RESCAN_SECONDS = 45
local BOUNTY_OBJECTS_PER_FRAME = 100 -- the search is spread over frames

-- Accepts 5000 or "$5,000"; anything else is not a bounty.
local function ParseAmount(value)
    if type(value) == "string" then
        value = tonumber((string.gsub(value, "[%$,%s]", "")))
    end
    if type(value) == "number" and value == value and value >= 0 and value < math.huge then
        return value
    end
    return nil
end

local BountyFinder = {
    Readers = {},     -- [Player] = { Read = function, Path = string, Exact = bool }
    LastScan = -math.huge,
}

local function IsBountyName(name)
    return string.find(string.lower(name), "bounty", 1, true) ~= nil
end

local function Offer(found, player, name, path, read)
    if not IsBountyName(name) then
        return
    end
    local ok, value = pcall(read)
    if not ok or ParseAmount(value) == nil then
        return
    end
    local exact = string.lower(name) == "bounty"
    if not found[player] or (exact and not found[player].Exact) then
        found[player] = { Read = read, Path = path, Exact = exact }
    end
end

-- Checks one instance's own value and attributes on behalf of a player.
local function Inspect(found, player, object)
    if object:IsA("ValueBase") then
        Offer(found, player, object.Name, object:GetFullName(), function()
            return object.Parent and object.Value
        end)
    end
    for name in pairs(object:GetAttributes()) do
        Offer(found, player, name, object:GetFullName() .. " @" .. name, function()
            return object.Parent and object:GetAttribute(name)
        end)
    end
end

local function SearchBounties()
    local found, byName, seen = {}, {}, 0
    local function Pace()
        seen += 1
        if seen % BOUNTY_OBJECTS_PER_FRAME == 0 then
            task.wait()
        end
    end
    for _, player in ipairs(Players:GetPlayers()) do
        byName[player.Name] = player
        local roots = { player }
        if player.Character then
            table.insert(roots, player.Character)
        end
        for _, root in ipairs(roots) do
            Inspect(found, player, root)
            for _, object in ipairs(root:GetDescendants()) do
                Inspect(found, player, object)
                Pace()
            end
        end
    end
    -- some games keep per-player data in a folder named after the player
    for _, object in ipairs(game:GetService("ReplicatedStorage"):GetDescendants()) do
        Pace()
        local owner, node = nil, object
        while node and not owner do
            owner = byName[node.Name]
            node = node.Parent
        end
        if owner then
            Inspect(found, owner, object)
        end
    end
    BountyFinder.Readers = found
end

-- Starts a background pass if one is due; readers keep the last result meanwhile.
function BountyFinder.Scan(now)
    if BountyFinder.Busy or now - BountyFinder.LastScan < BOUNTY_RESCAN_SECONDS then
        return
    end
    BountyFinder.Busy = true
    task.spawn(function()
        local ok, err = pcall(SearchBounties)
        if not ok then
            warn("[Private X] bounty search: " .. tostring(err))
        end
        BountyFinder.LastScan = os.clock()
        BountyFinder.Busy = false
    end)
end


-- Bounty popups ("Kopfgeldalarm" with "name: $amount"), taken from a screenshot
-- of the German client, 2026-12-13. How the popup is built is assumed, not dumped.
local ALERT_TITLES = { "kopfgeld", "bounty" }

local BountyAlerts = {
    Known = {},       -- [Player] = { Amount, Character }
    Connections = setmetatable({}, { __mode = "k" }), -- [label] = connection
    Added = nil,
    Count = 0,
}

-- "132repc: $1277" on any line of the text. Returns name, amount or nil.
local function ParseAlert(text)
    local plain = string.gsub(text, "<[^>]->", "")
    for line in string.gmatch(plain, "[^\n]+") do
        local name, digits = string.match(line, "^%s*([%w_ ]-)%s*:%s*%$%s*([%d%.,]+)%s*$")
        if name and name ~= "" then
            local amount = tonumber((string.gsub(digits, "[%.,]", "")))
            if amount then
                return name, amount
            end
        end
    end
    return nil
end

local function HasAlertTitle(text)
    local lower = string.lower(text)
    for _, word in ipairs(ALERT_TITLES) do
        if string.find(lower, word, 1, true) then
            return true
        end
    end
    return false
end

-- The title may be this label or one nearby in the same popup.
local function InBountyPopup(label)
    if HasAlertTitle(label.Text) then
        return true
    end
    local node = label.Parent
    for _ = 1, 3 do
        if not node or node:IsA("LayerCollector") or node:IsA("PlayerGui") then
            break
        end
        for _, other in ipairs(node:GetDescendants()) do
            if other:IsA("TextLabel") and HasAlertTitle(other.Text) then
                return true
            end
        end
        node = node.Parent
    end
    return false
end

local function ReadAlert(label)
    local name, amount = ParseAlert(label.Text)
    if not name or not InBountyPopup(label) then
        return
    end
    for _, player in ipairs(Players:GetPlayers()) do
        if player.Name == name or player.DisplayName == name then
            BountyAlerts.Known[player] = { Amount = amount, Character = player.Character }
            BountyAlerts.Count += 1
            return
        end
    end
end

local function WatchLabel(object)
    if not object:IsA("TextLabel") or BountyAlerts.Connections[object] then
        return
    end
    BountyAlerts.Connections[object] = object:GetPropertyChangedSignal("Text"):Connect(function()
        pcall(ReadAlert, object)
    end)
    -- deferred: the popup's title may be added after this label
    task.defer(pcall, ReadAlert, object)
end

function BountyAlerts.Start()
    local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if not playerGui then
        return
    end
    BountyAlerts.Added = playerGui.DescendantAdded:Connect(WatchLabel)
    for _, object in ipairs(playerGui:GetDescendants()) do
        WatchLabel(object)
    end
end

function BountyAlerts.Stop()
    if BountyAlerts.Added then
        BountyAlerts.Added:Disconnect()
        BountyAlerts.Added = nil
    end
    for _, connection in pairs(BountyAlerts.Connections) do
        connection:Disconnect()
    end
    table.clear(BountyAlerts.Connections)
    table.clear(BountyAlerts.Known)
end

-- A respawn is assumed to clear the bounty.
function BountyAlerts.Amount(player)
    local known = BountyAlerts.Known[player]
    if known and known.Character ~= player.Character then
        BountyAlerts.Known[player] = nil
        return nil
    end
    return known and known.Amount or nil
end

local function ReadBounty(player)
    local announced = BountyAlerts.Amount(player)
    if announced then
        return announced
    end
    local source, name = Config.Bounty.Source, Config.Bounty.Name
    local value
    if source == "Auto" then
        if Settings.Bounty then
            BountyFinder.Scan(os.clock())
        end
        local reader = BountyFinder.Readers[player]
        if reader then
            local ok, result = pcall(reader.Read)
            value = ok and result or nil
        end
    elseif source and name then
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
    end
    return ParseAmount(value)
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

-- Screen-space ESP: plain frames placed with WorldToViewportPoint every frame.
-- Body extents in studs around the root; UNCALIBRATED for this game's rigs.
local ESP_ABOVE_ROOT = 3
local ESP_BELOW_ROOT = 3.2
local ESP_WIDTH_RATIO = 0.55       -- box width / box height
local ESP_GRACE_SECONDS = 0.35     -- ride out brief streaming gaps instead of flickering
local ESP_BIND = "PrivateXEsp"

local EspMath = {}

-- Screen box from the projected head and feet points (pixels).
function EspMath.Box(topX, topY, bottomX, bottomY)
    local height = math.max(math.abs(bottomY - topY), 4)
    local width = math.max(height * ESP_WIDTH_RATIO, 3)
    local centerX = (topX + bottomX) / 2
    return math.floor(centerX - width / 2 + 0.5), math.floor(math.min(topY, bottomY) + 0.5),
        math.floor(width + 0.5), math.floor(height + 0.5)
end

local Esp = {
    _entries = {},
    _gui = nil,
    _removing = nil,
}

-- Style: corner brackets, hairline bars, small type. UNCALIBRATED sizes.
local ESP_OUTLINE = Color3.fromRGB(0, 0, 0)
local ESP_TEXT_MIN, ESP_TEXT_MAX = 10, 13
local ESP_HEALTH_SPEED = 12        -- higher = the health bar catches up faster
local ESP_SMALL_BOX = 32           -- below this height the health number is hidden

local function EspText(parent, anchor, font)
    return New("TextLabel", {
        Parent = parent,
        AnchorPoint = anchor,
        Size = UDim2.fromOffset(200, 14),
        BackgroundTransparency = 1,
        TextStrokeColor3 = ESP_OUTLINE,
        TextStrokeTransparency = 0.45,
        Font = font or Enum.Font.GothamMedium,
        TextSize = ESP_TEXT_MAX,
    })
end

local function EspFill(parent, color)
    return New("Frame", {
        Parent = parent,
        BackgroundColor3 = color,
        BorderColor3 = ESP_OUTLINE,
        BorderSizePixel = 1,
    })
end

local function CreateEntry()
    local holder = New("Frame", { Parent = Esp._gui, BackgroundTransparency = 1, Visible = false })
    local box = New("Frame", { Parent = holder, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 })

    -- two bars per corner: { anchor/position x, y }
    local corners = {}
    for _, corner in ipairs({ { 0, 0 }, { 1, 0 }, { 0, 1 }, { 1, 1 } }) do
        local point = Vector2.new(corner[1], corner[2])
        for _, horizontal in ipairs({ true, false }) do
            -- outlines sit on a lower layer so they never notch the other bar
            local back = New("Frame", {
                Parent = box,
                AnchorPoint = point,
                Position = UDim2.new(point.X, point.X * 2 - 1, point.Y, point.Y * 2 - 1),
                BackgroundColor3 = ESP_OUTLINE,
                BorderSizePixel = 0,
            })
            local bar = New("Frame", {
                Parent = box,
                AnchorPoint = point,
                Position = UDim2.fromScale(point.X, point.Y),
                BorderSizePixel = 0,
                ZIndex = 2,
            })
            table.insert(corners, { Frame = bar, Back = back, Horizontal = horizontal })
        end
    end

    local healthBack = EspFill(holder, Color3.fromRGB(20, 20, 20))
    healthBack.AnchorPoint = Vector2.new(1, 0)
    healthBack.Position = UDim2.fromOffset(-7, 0)
    healthBack.Size = UDim2.new(0, 4, 1, 0)
    local healthFill = New("Frame", {
        Parent = healthBack,
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.fromScale(0, 1),
        BorderSizePixel = 0,
    })

    local bountyBack = EspFill(holder, Color3.fromRGB(20, 20, 20))
    bountyBack.Position = UDim2.new(0, 0, 1, 4)
    bountyBack.Size = UDim2.new(1, 0, 0, 2)

    local entry = {
        Holder = holder,
        Box = box,
        Corners = corners,
        HealthBack = healthBack,
        HealthFill = healthFill,
        HealthText = EspText(holder, Vector2.new(1, 0.5)),
        NameLabel = EspText(holder, Vector2.new(0.5, 1), Enum.Font.GothamBold),
        DistanceLabel = EspText(holder, Vector2.new(0.5, 0)),
        BountyBack = bountyBack,
        BountyFill = New("Frame", { Parent = bountyBack, BackgroundColor3 = Theme.Yellow, BorderSizePixel = 0 }),
        BountyText = EspText(holder, Vector2.new(0.5, 0)),
        Ratio = nil,
        LastSeen = 0,
    }
    entry.HealthText.TextXAlignment = Enum.TextXAlignment.Right
    entry.NameLabel.Position = UDim2.new(0.5, 0, 0, -3)
    entry.BountyText.TextColor3 = Theme.Yellow
    return entry
end

local function UpdateEntry(player, entry, camera, now, dt)
    local character, humanoid, root = GetBody(player)
    if not (Settings.ESP and character) then
        local dead = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
        if not Settings.ESP or (dead and dead.Health <= 0) or now - entry.LastSeen > ESP_GRACE_SECONDS then
            entry.Holder.Visible = false
            entry.Ratio = nil -- a respawn starts from its own health
        end
        return
    end
    entry.LastSeen = now

    local position = root.Position
    local _, _, localRoot = GetBody(LocalPlayer)
    local distance = (position - (localRoot and localRoot.Position or camera.CFrame.Position)).Magnitude
    local top = camera:WorldToViewportPoint(position + Vector3.new(0, ESP_ABOVE_ROOT, 0))
    local bottom = camera:WorldToViewportPoint(position - Vector3.new(0, ESP_BELOW_ROOT, 0))
    local center, onScreen = camera:WorldToViewportPoint(position)
    -- Z <= 0 is behind the camera, where projected points are mirrored
    if not onScreen or center.Z <= 0 or top.Z <= 0 or bottom.Z <= 0 or distance > Settings.MaxDistance then
        entry.Holder.Visible = false
        return
    end

    local x, y, width, height = EspMath.Box(top.X, top.Y, bottom.X, bottom.Y)
    entry.Holder.Position = UDim2.fromOffset(x, y)
    entry.Holder.Size = UDim2.fromOffset(width, height)
    entry.Holder.ZIndex = math.max(1, 10000 - math.floor(distance)) -- nearer players on top
    entry.Holder.Visible = true

    local textSize = math.clamp(math.floor(height * 0.12), ESP_TEXT_MIN, ESP_TEXT_MAX)

    entry.Box.Visible = Settings.Box
    local lengthX = math.max(3, math.floor(width * 0.28))
    local lengthY = math.max(3, math.floor(height * 0.2))
    local reshape = entry.ShapeX ~= lengthX or entry.ShapeY ~= lengthY or entry.ShapeColor ~= Settings.BoxColor
    entry.ShapeX, entry.ShapeY, entry.ShapeColor = lengthX, lengthY, Settings.BoxColor
    for _, corner in ipairs(reshape and entry.Corners or {}) do
        corner.Frame.BackgroundColor3 = Settings.BoxColor
        local barWidth, barHeight = lengthX, 1
        if not corner.Horizontal then
            barWidth, barHeight = 2, lengthY
        else
            barHeight = 2
        end
        corner.Frame.Size = UDim2.fromOffset(barWidth, barHeight)
        corner.Back.Size = UDim2.fromOffset(barWidth + 2, barHeight + 2)
    end

    local target = humanoid.MaxHealth > 0 and math.clamp(humanoid.Health / humanoid.MaxHealth, 0, 1) or 0
    local ratio = entry.Ratio or target
    ratio = ratio + (target - ratio) * (1 - math.exp(-ESP_HEALTH_SPEED * dt))
    entry.Ratio = ratio
    entry.HealthBack.Visible = Settings.Health
    entry.HealthFill.Size = UDim2.fromScale(1, ratio)
    local healthColor = Color3.fromRGB(255, 60, 60):Lerp(Settings.HealthColor, ratio)
    entry.HealthFill.BackgroundColor3 = healthColor
    -- the number rides the top of the fill
    entry.HealthText.Visible = Settings.Health and height >= ESP_SMALL_BOX
    entry.HealthText.Position = UDim2.new(0, -12, 1 - ratio, 4)
    entry.HealthText.TextColor3 = healthColor
    entry.HealthText.TextSize = ESP_TEXT_MIN
    entry.HealthText.Text = tostring(math.floor(humanoid.Health + 0.5))

    entry.NameLabel.Visible = Settings.Name
    entry.NameLabel.TextColor3 = Settings.NameColor
    entry.NameLabel.TextSize = textSize
    entry.NameLabel.Text = player.DisplayName

    if now >= (entry.BountyAt or 0) then
        entry.BountyAt = now + 1
        entry.Bounty = ReadBounty(player)
    end
    local bounty = Settings.Bounty and entry.Bounty or nil
    if bounty == 0 then
        bounty = nil -- only players who currently have one are marked
    end
    entry.BountyBack.Visible = bounty ~= nil
    entry.BountyText.Visible = bounty ~= nil

    -- rows under the box stack downward, so they cannot overlap each other
    local row = bounty ~= nil and 8 or 3
    entry.DistanceLabel.Visible = Settings.Distance
    if Settings.Distance then
        entry.DistanceLabel.Position = UDim2.new(0.5, 0, 1, row)
        entry.DistanceLabel.TextColor3 = Settings.DistanceColor
        entry.DistanceLabel.TextSize = math.max(ESP_TEXT_MIN, textSize - 1)
        entry.DistanceLabel.Text = string.format("%d studs", math.floor(distance + 0.5))
        row += textSize + 1
    end
    if bounty then
        local barMax = Config.Bounty.BarMax
        local filled = 1
        if type(barMax) == "number" and barMax > 0 then
            filled = math.clamp(bounty / barMax, 0, 1)
        end
        entry.BountyFill.Size = UDim2.fromScale(filled, 1)
        entry.BountyText.Position = UDim2.new(0.5, 0, 1, row)
        entry.BountyText.TextSize = textSize
        entry.BountyText.Text = "BOUNTY " .. FormatMoney(bounty)
    end
end

function Esp.RecordError(err)
    local text = tostring(err)
    if Esp.LastError ~= text then
        Esp.LastError = text
        warn("[Private X] ESP error: " .. text)
    end
end

-- Readback of what the ESP actually holds right now, for checking in game.
function Esp.Diagnose()
    local total, visible, sample = 0, 0, nil
    for _, entry in pairs(Esp._entries) do
        total = total + 1
        if entry.Holder.Visible then
            visible = visible + 1
            sample = sample or entry
        end
    end
    local lines = {
        string.format("players %d, entries %d, on screen %d", #Players:GetPlayers() - 1, total, visible),
        "gui parent: " .. tostring(Esp._gui and Esp._gui.Parent),
    }
    if sample then
        table.insert(lines, "box size=" .. tostring(sample.Holder.AbsoluteSize))
    end
    local sources = 0
    for player, reader in pairs(BountyFinder.Readers) do
        sources = sources + 1
        if sources == 1 then
            table.insert(lines, "bounty from " .. reader.Path .. " = " .. tostring(ReadBounty(player)))
        end
    end
    table.insert(lines, "bounty sources found: " .. sources)
    table.insert(lines, "bounty popups read: " .. BountyAlerts.Count)
    table.insert(lines, "last error: " .. (Esp.LastError or "none"))
    return table.concat(lines, "\n")
end

local ESP_STEP_SECONDS = 1 / 30
local espElapsed = 0
local function EspStep(frameTime)
    espElapsed += frameTime
    if espElapsed < ESP_STEP_SECONDS then
        return
    end
    local dt = espElapsed
    espElapsed = 0
    local camera = workspace.CurrentCamera
    if not camera then
        return
    end
    local now = os.clock()
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            local ok, err = pcall(function()
                local entry = Esp._entries[player]
                if not entry or entry.Holder.Parent ~= Esp._gui then
                    entry = CreateEntry()
                    Esp._entries[player] = entry
                end
                UpdateEntry(player, entry, camera, now, dt)
            end)
            if not ok then
                Esp.RecordError(err)
            end
        end
    end
end

function Esp.Start(guiParent)
    Esp._gui = New("ScreenGui", {
        Name = "PrivateXEsp",
        ResetOnSpawn = false,
        IgnoreGuiInset = true, -- matches WorldToViewportPoint coordinates
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        DisplayOrder = -1,     -- under the menu
        Parent = guiParent,
    })
    -- after the camera (and aimbot) have moved, so boxes do not trail a frame behind
    RunService:BindToRenderStep(ESP_BIND, Enum.RenderPriority.Camera.Value + 2, EspStep)
    Esp._removing = Players.PlayerRemoving:Connect(function(player)
        local entry = Esp._entries[player]
        if entry then
            entry.Holder:Destroy()
            Esp._entries[player] = nil
        end
    end)
end

function Esp.Stop()
    pcall(function()
        RunService:UnbindFromRenderStep(ESP_BIND)
    end)
    if Esp._removing then
        Esp._removing:Disconnect()
        Esp._removing = nil
    end
    table.clear(Esp._entries)
    if Esp._gui then
        Esp._gui:Destroy()
        Esp._gui = nil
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

--------------------------------------------------------------------------------
-- Sounds: hit (you take damage), got-hit (your shot/punch lands), kill.
-- SoundIds are Roblox asset ids; the three defaults are generic free click/hit
-- sounds from the Roblox library, not pulled from Criminality's own assets.
--------------------------------------------------------------------------------
-- Community-reported ids, cross-checked across a couple of "Roblox sound id"
-- list sites, not pulled from this game's own files, and NOT verified to still
-- resolve: Roblox moderates audio and takes assets down over time. If one
-- stays silent, pick a different pack; it means that id died, not a bug here.
local MEME_PACKS = {
    {
        Name = "Classic (default)",
        Hit = "9125671276", GotHit = "9125671292", Kill = "9125671323",
    },
    {
        Name = "Vine boom / Bruh / Oof",
        Hit = "5044897021",   -- bruh sound effect
        GotHit = "5153845714", -- vine boom
        Kill = "5987688492",  -- "oof" death sound
    },
    {
        Name = "Sheesh / Za Warudo / Oof",
        Hit = "6591330256",   -- sheesh
        GotHit = "5679636294", -- "za warudo" (jojo time-stop)
        Kill = "5987688492",
    },
    {
        Name = "MLG (air horn + sad violin)",
        Hit = "221842357",    -- sad violin + air horn combo
        GotHit = "5153845714", -- vine boom
        Kill = "221842357",
    },
}

local SoundSettings = {
    Enabled    = true,
    Volume     = 0.5,
    HitId      = "rbxassetid://9125671276", -- you took damage
    GotHitId   = "rbxassetid://82101850973207", -- your shot/punch landed (id you gave me)
    KillId     = "rbxassetid://9125671323", -- an enemy you hit died
}

local SoundBoard = { Cache = {}, LastPlayed = {} }
local SOUND_MIN_GAP = 0.15 -- s: one real hit can trigger several call sites in one frame

function SoundBoard.Play(key)
    if not SoundSettings.Enabled then
        return
    end
    local now = os.clock()
    if now - (SoundBoard.LastPlayed[key] or 0) < SOUND_MIN_GAP then
        return -- same hit re-reported (e.g. two raycast methods firing for one shot)
    end
    local id = SoundSettings[key .. "Id"]
    if type(id) ~= "string" or id == "" then
        return
    end
    SoundBoard.LastPlayed[key] = now
    local sound = SoundBoard.Cache[id]
    if not sound then
        sound = New("Sound", { SoundId = id, Parent = SoundService })
        SoundBoard.Cache[id] = sound
    end
    sound.Volume = SoundSettings.Volume
    sound:Play()
end

function SoundBoard.Stop()
    for _, sound in pairs(SoundBoard.Cache) do
        sound:Destroy()
    end
    table.clear(SoundBoard.Cache)
end

local function ApplyMemePack(name)
    for _, pack in ipairs(MEME_PACKS) do
        if pack.Name == name then
            SoundSettings.HitId = "rbxassetid://" .. pack.Hit
            SoundSettings.GotHitId = "rbxassetid://" .. pack.GotHit
            SoundSettings.KillId = "rbxassetid://" .. pack.Kill
            SoundBoard.Stop() -- drop cached Sounds so the new ids actually load
            return
        end
    end
end



-- Silent aim has its own settings. All tuning values are UNCALIBRATED.
local SilentSettings = {
    Enabled      = false,
    ShowFov      = true,
    FovRadius    = 120,   -- pixels around the crosshair
    MaxDistance  = 500,   -- studs from your character
    TeamCheck    = true,
    WallCheck    = true,
    TargetPart   = "Head",
    HitChance    = 100,   -- percent
    MinRayLength = 50,    -- Auto mode: shorter rays are not treated as shots
}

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
    return myTeam == nil or LocalPlayer.Neutral or player.Neutral or player.Team ~= myTeam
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
            local character, humanoid, root = GetBody(player)
            local part = character and (character:FindFirstChild(settings.TargetPart) or root)
            -- a ForceField means spawn protection: not a valid target
            if part and part:IsA("BasePart") and not character:FindFirstChildOfClass("ForceField") then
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

-- Silent aim core --------------------------------------------------------
local Silent = {
    Current = nil,   -- Player being tracked
    Pending = nil,   -- { Key, Since }: challenger waiting out the switch delay
    LastScan = 0,
    TargetName = nil,
    Redirected = 0,
    Ignored = 0,     -- rays seen while targeting that Auto did not treat as shots
}
-- Small random jitter on top of a fixed interval so scans don't land on an
-- exact, repeating cadence. A timing-pattern tweak, not a guarantee against
-- detection of any kind.
local function Jittered(base, pct)
    return base * (1 + (math.random() * 2 - 1) * pct)
end
local SILENT_SCAN_INTERVAL = 1 / 20
local SILENT_SWITCH_MARGIN = 20          -- px a challenger must be closer to the crosshair
local SILENT_SWITCH_DELAY = 0.12         -- s it must stay closer
local SILENT_ROLL_WINDOW = 0.05          -- s: reads belonging to one shot share a roll
local SILENT_MIN_DOT = math.cos(math.rad(15))
local SILENT_SEE_THROUGH_LIMIT = 6       -- passable parts skipped per visibility check

-- candidates: array of { Key, ScreenDistance }, already valid and visible.
-- Returns the key to track and the pending challenger.
function Silent.Choose(candidates, current, pending, now)
    local best, held = nil, nil
    for _, candidate in ipairs(candidates) do
        if not best or candidate.ScreenDistance < best.ScreenDistance then
            best = candidate
        end
        if candidate.Key == current then
            held = candidate
        end
    end
    if not best then
        return nil, nil
    end
    if not held then
        return best.Key, nil
    end
    if held.ScreenDistance - best.ScreenDistance < SILENT_SWITCH_MARGIN then
        return current, nil
    end
    if not pending or pending.Key ~= best.Key then
        pending = { Key = best.Key, Since = now }
    end
    if now - pending.Since >= SILENT_SWITCH_DELAY then
        return best.Key, nil
    end
    return current, pending
end

-- Compares against the point under the crosshair at the ray's length, so a
-- muzzle that sits beside the camera still counts.
function Silent.LooksLikeShot(origin, direction, cameraPosition, aimDirection, minLength)
    local length = direction.Magnitude
    if length < minLength or length < 1e-3 then
        return false
    end
    local expected = cameraPosition + aimDirection * length - origin
    if expected.Magnitude < 1e-3 then
        return false
    end
    return (direction / length):Dot(expected.Unit) >= SILENT_MIN_DOT
end

-- Ray toward the target, lengthened if needed so it can reach.
function Silent.Redirect(origin, direction, targetPosition)
    local toTarget = targetPosition - origin
    local distance = toTarget.Magnitude
    if distance < 1e-3 then
        return nil
    end
    return toTarget / distance * math.max(direction.Magnitude, distance + 2)
end

-- Invisible and non-collidable parts do not block; anything solid does.
function Silent.CanSee(origin, position, character)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    -- first-person viewmodels live under the camera and must not block the check
    local ignored = { workspace.CurrentCamera }
    if LocalPlayer.Character then
        table.insert(ignored, LocalPlayer.Character)
    end
    for _ = 1, SILENT_SEE_THROUGH_LIMIT do
        params.FilterDescendantsInstances = ignored
        local result = Workspace:Raycast(origin, position - origin, params)
        if not result or result.Instance:IsDescendantOf(character) then
            return true
        end
        local hit = result.Instance
        if not hit:IsA("BasePart") or (hit.Transparency < 0.9 and hit.CanCollide) then
            return false
        end
        table.insert(ignored, hit)
    end
    return false
end

-- Screen point the player is aiming at, in viewport coordinates.
function Silent.Crosshair(camera)
    local touchOnly = UserInputService.TouchEnabled and not UserInputService.MouseEnabled
    if touchOnly or UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter then
        return camera.ViewportSize / 2
    end
    return UserInputService:GetMouseLocation()
end

function Silent.Reset()
    Silent.Current, Silent.Pending, Silent.TargetName = nil, nil, nil
    Aim.SilentCache = nil
end

function Silent.Scan(camera, crosshair, now)
    local localCharacter, _, localRoot = GetBody(LocalPlayer)
    if not localCharacter then
        Silent.Reset()
        return
    end
    local cameraPosition = camera.CFrame.Position

    local inFov = {}
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer and IsEnemy(player, SilentSettings.TeamCheck) then
            local character, humanoid, root = GetBody(player)
            if character and not character:FindFirstChildOfClass("ForceField") then
                local part = character:FindFirstChild(SilentSettings.TargetPart) or root
                if part:IsA("BasePart") and AimMath.IsSaneVector(part.Position)
                    and (part.Position - localRoot.Position).Magnitude <= SilentSettings.MaxDistance then
                    local screen = camera:WorldToViewportPoint(part.Position)
                    local offset = (Vector2.new(screen.X, screen.Y) - crosshair).Magnitude
                    if screen.Z > 0 and offset <= SilentSettings.FovRadius then
                        table.insert(inFov, { Key = player, ScreenDistance = offset,
                            Character = character, Humanoid = humanoid, Part = part })
                    end
                end
            end
        end
    end
    table.sort(inFov, function(a, b) return a.ScreenDistance < b.ScreenDistance end)

    -- raycast only the nearest visible one and the currently tracked one
    local function visible(candidate)
        return not SilentSettings.WallCheck
            or Silent.CanSee(cameraPosition, candidate.Part.Position, candidate.Character)
    end
    local usable = {}
    for _, candidate in ipairs(inFov) do
        if (#usable == 0 or candidate.Key == Silent.Current) and visible(candidate) then
            table.insert(usable, candidate)
        end
    end

    Silent.Current, Silent.Pending = Silent.Choose(usable, Silent.Current, Silent.Pending, now)
    for _, candidate in ipairs(usable) do
        if candidate.Key == Silent.Current then
            Silent.TargetName = candidate.Key.DisplayName
            Aim.SilentCache = {
                Character = candidate.Character,
                Humanoid = candidate.Humanoid,
                Part = candidate.Part,
                CameraPosition = cameraPosition,
                AimDirection = camera:ViewportPointToRay(crosshair.X, crosshair.Y).Direction.Unit,
                Time = now,
            }
            return
        end
    end
    Silent.TargetName, Aim.SilentCache = nil, nil
end

local function SilentStep()
    local camera = workspace.CurrentCamera
    local radius = SilentSettings.FovRadius
    local crosshair = camera and Silent.Crosshair(camera)
    SetAimProp("SilentCircleVisible", Aim.SilentCircle, "Visible",
        camera ~= nil and SilentSettings.Enabled and SilentSettings.ShowFov)
    SetAimProp("SilentCircleSize", Aim.SilentCircle, "Size", UDim2.fromOffset(radius * 2, radius * 2))

    if not (camera and SilentSettings.Enabled) then
        Silent.Reset()
        return
    end
    SetAimProp("SilentCirclePos", Aim.SilentCircle, "Position", UDim2.fromOffset(crosshair.X, crosshair.Y))

    local now = os.clock()
    if now - Silent.LastScan >= Jittered(SILENT_SCAN_INTERVAL, 0.25) then
        Silent.LastScan = now
        Silent.Scan(camera, crosshair, now)
    end
end

local AIM_SCAN_INTERVAL = 1 / 20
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

    local active = not AimSettings.HoldButton or Aim.Held
    if not active then
        Aim.Target, Aim.LastScan = nil, nil
        return
    end
    local now = os.clock()
    if not Aim.LastScan or now - Aim.LastScan >= Jittered(AIM_SCAN_INTERVAL, 0.25) then
        Aim.LastScan = now
        Aim.Target = FindTarget(camera, AimSettings)
    end
    local target = Aim.Target
    if target and (target.Humanoid.Health <= 0 or not target.Part.Parent) then
        Aim.Target, target = nil, nil
    end

    if target then
        target.Position = target.Part.Position -- follow it between searches
        local cameraCFrame = camera.CFrame
        if (target.Position - cameraCFrame.Position).Magnitude > 0.5 then
            local desired = CFrame.lookAt(cameraCFrame.Position, target.Position)
            camera.CFrame = cameraCFrame:Lerp(desired, AimMath.SmoothAlpha(AimSettings.Smoothing, dt))
        end
    end
end

function Aim.Start(guiParent)
    Aim.Overlay = New("ScreenGui", {
        Name = "PrivateXOverlay",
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

    RunService:BindToRenderStep("PrivateXAim", Enum.RenderPriority.Camera.Value + 1, AimStep)
end

function Aim.Stop()
    pcall(function()
        RunService:UnbindFromRenderStep("PrivateXAim")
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
        Silent.Reset()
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
    PunchRange     = 8,     -- studs, uncalibrated
    PunchInterval  = 0.4,   -- seconds between swings, uncalibrated
    PunchFace      = true,
    PunchWallCheck = false,
    PunchTeamCheck = true,
    PunchMethod    = "Activate", -- "Activate" | "Click" (executor mouse1click)

    SpinBot         = false,
    SpinMode        = "Spin", -- "Spin" | "Jitter" | "Random"
    SpinSpeed       = 1080,   -- degrees per second in Spin mode, uncalibrated
    SpinJitter      = 90,     -- degrees either side of your view yaw in Jitter mode, uncalibrated
    SpinFaceOnShoot = true,   -- face the camera while a tool is being used

    BulletTrack     = false,
    BulletTeamCheck = true,
    BulletWallCheck = true,
    BulletVelocity  = 60,   -- studs/s a part must exceed to count as a bullet, uncalibrated
    BulletSpawn     = 25,   -- studs: only parts appearing this close to you are yours
    BulletTurnRate  = 180,  -- degrees per second
    BulletCone      = 30,   -- degrees: a target must be this close to the bullet's path
    BulletDistance  = 500,  -- studs
    BulletTrailLife = 0.6,
    BulletColor     = Theme.Yellow,

    GunColorEnabled  = false,
    GunColor         = Theme.Accent,
    GunHideTextures  = true,  -- textured meshes ignore Color unless the texture is removed
    GunViewmodel     = false, -- also color everything parented to the camera (arms too)
    GunForceMaterial = true,  -- Neon/Glass/Metal otherwise shift the color's actual look
}
local GUN_REFRESH_INTERVAL = 0.6
local BULLET_DECIDE_SECONDS = 0.4 -- velocity is often applied a few frames after spawn
local BULLET_MAX_LIFE = 3
local BULLET_MAX_TRACKED = 60

-- Turns velocity toward toTarget by at most maxRadians, keeping its speed.
function AimMath.SteerVelocity(velocity, toTarget, maxRadians)
    local speed = velocity.Magnitude
    if speed < 1e-3 or toTarget.Magnitude < 1e-3 then
        return velocity
    end
    local forward, desired = velocity / speed, toTarget.Unit
    local angle = math.acos(math.clamp(forward:Dot(desired), -1, 1))
    if angle <= maxRadians then
        return desired * speed
    end
    local axis = forward:Cross(desired)
    if axis.Magnitude < 1e-6 then
        return velocity -- target is directly behind: leave the bullet alone
    end
    local side = axis.Unit:Cross(forward)
    return (forward * math.cos(maxRadians) + side * math.sin(maxRadians)) * speed
end

-- Yaw (radians about +Y, 0 = facing -Z) of a direction, or nil when it is vertical or invalid.
function AimMath.YawOf(direction)
    if direction.X ~= direction.X or direction.Z ~= direction.Z then
        return nil
    end
    if direction.X * direction.X + direction.Z * direction.Z < 1e-6 then
        return nil
    end
    return math.atan2(-direction.X, -direction.Z)
end

-- Yaw the root should face this frame. Spin: the current yaw advanced at speedDeg.
-- Jitter: the view yaw flipped by +-jitterDeg every frame. Random: any yaw (roll is in [0, 1)).
function AimMath.NextSpinYaw(mode, currentYaw, viewYaw, speedDeg, jitterDeg, dt, flip, roll)
    if mode == "Jitter" then
        return viewYaw + (flip and 1 or -1) * math.rad(jitterDeg)
    elseif mode == "Random" then
        return (roll * 2 - 1) * math.pi
    end
    return currentYaw + math.rad(speedDeg) * math.clamp(dt, 0, 0.1)
end

local Combat = {
    _connection = nil,
    _bulletConn = nil,
    _accumulator = 0,
    _gunAccumulator = 0,
    _bullets = {},        -- [BasePart] = { Born, Active, Player, Part, Trail... }
    _gunOriginals = {},   -- [Instance] = { property = original value }
    PunchStatus = "Off.",
    BulletStatus = "Off.",
    SpinStatus = "Off.",
    SpinLabel = nil,      -- set by the Misc tab
    _spinConns = {},
    _shootHeld = false,
    _shootHeldAt = 0,
    _shootUntil = 0,
    _lastFaceTime = 0,    -- punch aura stamps this when it turns your character
    _spinFlip = false,
}

-- ---- punch aura ----
local function FindPunchTarget(localRoot)
    local best, bestDistance = nil, CombatSettings.PunchRange
    local camera = workspace.CurrentCamera
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer and IsEnemy(player, CombatSettings.PunchTeamCheck) then
            local character, _, root = GetBody(player)
            if character and not character:FindFirstChildOfClass("ForceField") then
                local distance = (root.Position - localRoot.Position).Magnitude
                if distance <= bestDistance
                    and (not CombatSettings.PunchWallCheck or not camera or IsVisible(camera, character, root.Position)) then
                    best, bestDistance = { Player = player, Root = root }, distance
                end
            end
        end
    end
    return best, bestDistance
end

local function PunchStep(dt)
    if not CombatSettings.PunchAura then
        Combat.PunchStatus = "Off."
        return
    end
    Combat._accumulator += dt
    if Combat._accumulator < CombatSettings.PunchInterval then
        return
    end
    Combat._accumulator = 0

    local character, localHumanoid, localRoot = GetBody(LocalPlayer)
    if not character then
        Combat.PunchStatus = "Waiting for your character."
        return
    end
    local target, distance = FindPunchTarget(localRoot)
    if not target then
        Combat.PunchStatus = "No valid player in range."
        return
    end

    -- With empty hands, take the fists out. The "fist" name is an assumption;
    -- a weapon you are already holding is never swapped away.
    local tool = character:FindFirstChildOfClass("Tool")
    if not tool then
        local backpack = LocalPlayer:FindFirstChildOfClass("Backpack")
        for _, item in ipairs(backpack and backpack:GetChildren() or {}) do
            if item:IsA("Tool") and string.find(string.lower(item.Name), "fist", 1, true) then
                localHumanoid:EquipTool(item)
                Combat.PunchStatus = "Equipping " .. item.Name .. "."
                return -- swing on the next interval, once it is in hand
            end
        end
        Combat.PunchStatus = "No fists found. Equip your fists or a melee."
        return
    end

    if CombatSettings.PunchFace then
        local position = localRoot.Position
        local lookAt = Vector3.new(target.Root.Position.X, position.Y, target.Root.Position.Z)
        if (lookAt - position).Magnitude > 0.1 then
            localRoot.CFrame = CFrame.lookAt(position, lookAt)
            Combat._lastFaceTime = os.clock()
        end
    end

    if CombatSettings.PunchMethod == "Click" then
        if type(mouse1click) ~= "function" then
            Combat.PunchStatus = "Click needs mouse1click, which this executor lacks."
            return
        end
        mouse1click()
    else
        tool:Activate()
    end
    Combat._lastPunchTarget = target.Player.Character
    Combat.PunchStatus = string.format("Swinging %s at %s (%.1f studs).", tool.Name, target.Player.DisplayName, distance)
    SoundBoard.Play("GotHit")
end

-- ---- gun color ----
local function GunSet(object, property, value)
    local saved = Combat._gunOriginals[object]
    if not saved then
        saved = {}
        Combat._gunOriginals[object] = saved
    end
    if saved[property] == nil then
        saved[property] = object[property]
    end
    if object[property] ~= value then
        object[property] = value
    end
end

local function PaintObject(object)
    local color, hide = CombatSettings.GunColor, CombatSettings.GunHideTextures
    if object:IsA("BasePart") then
        if object.Transparency >= 1 then
            return
        end
        GunSet(object, "Color", color)
        if CombatSettings.GunForceMaterial then
            GunSet(object, "Material", Enum.Material.SmoothPlastic)
        end
        if hide and object:IsA("MeshPart") then
            GunSet(object, "TextureID", "")
        elseif hide and object:IsA("UnionOperation") then
            GunSet(object, "UsePartColor", true)
        end
    elseif hide and object:IsA("SpecialMesh") then
        GunSet(object, "TextureId", "")
    elseif hide and object:IsA("SurfaceAppearance") then
        GunSet(object, "Parent", nil)
    elseif hide and object:IsA("Decal") then -- also covers Texture
        GunSet(object, "Transparency", 1)
    end
end

function Combat.ResetGunColor()
    for object, saved in pairs(Combat._gunOriginals) do
        for property, value in pairs(saved) do
            pcall(function()
                object[property] = value
            end)
        end
    end
    table.clear(Combat._gunOriginals)
end

-- Repainted on a timer, so re-equips, respawns and the game recoloring it are covered.
function Combat.PaintGun()
    if not CombatSettings.GunColorEnabled then
        return false, "Off."
    end
    local roots = {}
    local character = LocalPlayer.Character
    local tool = character and character:FindFirstChildOfClass("Tool")
    if tool then
        table.insert(roots, tool)
    end
    if CombatSettings.GunViewmodel and workspace.CurrentCamera then
        table.insert(roots, workspace.CurrentCamera)
    end
    if #roots == 0 then
        return false, "No tool is equipped right now."
    end
    for _, root in ipairs(roots) do
        for _, descendant in ipairs(root:GetDescendants()) do
            local ok, err = pcall(PaintObject, descendant)
            if not ok then
                return false, "Paint failed: " .. tostring(err)
            end
        end
    end
    return true, "Painting " .. (tool and tool.Name or "viewmodel") .. "."
end

-- Restore first, so turning an option off really undoes it.
function Combat.RefreshGun()
    Combat.ResetGunColor()
    return Combat.PaintGun()
end

-- ---- bullet tracking ----
-- No new top-level locals below: the script is at Luau's limit of 200 in the main
-- chunk, so helpers and tuning live on Combat.
Combat.Tune = {
    MaxSize   = 12,   -- studs: a longer part is scenery or a vehicle, not a bullet. Uncalibrated.
    MaxSpeed  = 4000, -- studs/s: a faster measured speed is a teleport, not flight. Uncalibrated.
    Reacquire = 0.05, -- seconds between target searches for one bullet
}

local function IsBulletCandidate(instance)
    if not instance:IsA("BasePart") then
        return false
    end
    if Config.BulletTrack.ClassName and instance.ClassName ~= Config.BulletTrack.ClassName then
        return false
    end
    if Config.BulletTrack.NamePattern and not string.match(instance.Name, Config.BulletTrack.NamePattern) then
        return false
    end
    -- Anchored parts are allowed on purpose: many games fly bullets by CFrame or tween.
    -- Anchored map geometry (streaming in as you move) collides, tracers do not.
    if instance.Anchored and instance.CanCollide then
        return false
    end
    local size = instance.Size
    if math.max(size.X, size.Y, size.Z) > Combat.Tune.MaxSize then
        return false
    end
    local camera = workspace.CurrentCamera
    if camera and instance:IsDescendantOf(camera) then
        return false -- viewmodel parts move with every camera flick
    end
    -- limbs, accessories and held tools are fast parts too
    if instance:FindFirstAncestorOfClass("Tool") or instance:FindFirstAncestorOfClass("Accessory") then
        return false
    end
    local model = instance:FindFirstAncestorOfClass("Model")
    while model do
        if model:FindFirstChildOfClass("Humanoid") then
            return false
        end
        model = model:FindFirstAncestorOfClass("Model")
    end
    return true
end

-- Current aim point of a player, or nil once they stop being a valid target.
local function BulletAimPoint(player)
    if not player.Parent or not IsEnemy(player, CombatSettings.BulletTeamCheck) then
        return nil
    end
    local character, _, root = GetBody(player)
    if not character or character:FindFirstChildOfClass("ForceField") then
        return nil
    end
    return character:FindFirstChild(AimSettings.TargetPart) or root, character
end

Combat.BulletParams = RaycastParams.new()
Combat.BulletParams.FilterType = Enum.RaycastFilterType.Exclude
pcall(function()
    Combat.BulletParams.RespectCanCollide = true -- tracers and effects must not count as walls
end)

-- Line of sight from the bullet itself (the old check cast from the camera, and
-- tracers, effects and other bullets in between made it fail). Ignores the bullet,
-- the camera, your character and every tracked bullet.
function Combat.BulletLineClear(part, targetCharacter, targetPosition)
    local ignore = { part }
    local camera = workspace.CurrentCamera
    if camera then
        table.insert(ignore, camera)
    end
    local mine = LocalPlayer.Character
    if mine then
        table.insert(ignore, mine)
    end
    for other in pairs(Combat._bullets) do
        table.insert(ignore, other)
    end
    Combat.BulletParams.FilterDescendantsInstances = ignore
    local origin = part.Position
    local result = Workspace:Raycast(origin, targetPosition - origin, Combat.BulletParams)
    return result == nil or result.Instance:IsDescendantOf(targetCharacter)
end

-- Stops tracking a bullet. The trail is kept briefly so it fades out instead of
-- vanishing; with immediate it goes now.
function Combat.DropBullet(part, immediate)
    local bullet = Combat._bullets[part]
    Combat._bullets[part] = nil
    local pieces = bullet and bullet.Pieces
    if not pieces then
        return
    end
    local function destroy()
        for _, piece in ipairs(pieces) do
            piece:Destroy()
        end
    end
    if immediate then
        destroy()
    else
        task.delay(CombatSettings.BulletTrailLife + 0.5, destroy)
    end
end

local function AcquireBulletTarget(part, direction)
    local best, bestAngle = nil, math.rad(CombatSettings.BulletCone)
    local position = part.Position
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            local aim, character = BulletAimPoint(player)
            if aim then
                local offset = aim.Position - position
                local distance = offset.Magnitude
                if distance > 1e-3 and distance <= CombatSettings.BulletDistance then
                    local angle = math.acos(math.clamp(direction:Dot(offset / distance), -1, 1))
                    if angle <= bestAngle
                        and (not CombatSettings.BulletWallCheck
                            or Combat.BulletLineClear(part, character, aim.Position)) then
                        best, bestAngle = player, angle
                    end
                end
            end
        end
    end
    return best
end

-- A Trail's width is the gap between its two attachments, so they sit across the
-- flight line (the part's Y axis), not along it: the old attachments lay on the
-- travel axis, which collapses the ribbon to almost nothing. Returns the pieces.
local function AddTrail(part)
    local half = math.clamp(math.max(part.Size.X, part.Size.Y, part.Size.Z) / 2, 0.1, 0.4)
    local a0 = New("Attachment", { Parent = part, Position = Vector3.new(0, half, 0) })
    local a1 = New("Attachment", { Parent = part, Position = Vector3.new(0, -half, 0) })
    local trail = New("Trail", {
        Parent = part,
        Attachment0 = a0,
        Attachment1 = a1,
        FaceCamera = true,
        LightEmission = 1,
        MinLength = 0.05,
        Lifetime = CombatSettings.BulletTrailLife,
        Color = ColorSequence.new(CombatSettings.BulletColor),
        Transparency = NumberSequence.new(0, 1),
    })
    return { trail, a0, a1 }
end

local function BulletStep(dt)
    local now, tune = os.clock(), Combat.Tune
    local maxTurn = math.rad(CombatSettings.BulletTurnRate) * math.min(dt, 0.1)
    local _, _, localRoot = GetBody(LocalPlayer)
    for part, bullet in pairs(Combat._bullets) do
        local age = now - bullet.Born
        if not part.Parent or age > BULLET_MAX_LIFE or not AimMath.IsSaneVector(part.Position) then
            Combat.DropBullet(part)
        else
            local position = part.Position
            -- Speed from displacement works for physics, anchored and tweened bullets;
            -- the engine velocity only exists for physics ones. The larger one wins.
            local velocity = Vector3.zero
            if bullet.LastPos then
                velocity = (position - bullet.LastPos) / math.max(now - bullet.LastTime, 1e-3)
            end
            bullet.LastPos, bullet.LastTime = position, now
            local engine = part.AssemblyLinearVelocity
            if AimMath.IsSaneVector(engine) and engine.Magnitude > velocity.Magnitude then
                velocity = engine
            end
            local speed = velocity.Magnitude
            if speed ~= speed or speed > tune.MaxSpeed then
                velocity, speed = Vector3.zero, 0 -- a teleport or a bad sample, not flight
            end

            if not bullet.Active then
                -- "near you" is checked on every sample of the decide window, not once
                -- at spawn: many games place the part a frame after parenting it
                if localRoot and (position - localRoot.Position).Magnitude <= CombatSettings.BulletSpawn then
                    bullet.NearSeen = true
                end
                if bullet.NearSeen and speed >= CombatSettings.BulletVelocity then
                    bullet.Active = true
                    local ok, pieces = pcall(AddTrail, part)
                    if ok then
                        bullet.Pieces = pieces
                    end
                    Combat.BulletStatus = string.format("Tracking %s (%s, %.0f studs/s). No target in the cone yet.",
                        part.Name, part.Anchored and "anchored: trail only" or "physics: steerable", speed)
                elseif age > BULLET_DECIDE_SECONDS then
                    Combat.DropBullet(part)
                end
            elseif speed < 1 then
                Combat.DropBullet(part) -- it landed
            else
                local aim = bullet.Target and BulletAimPoint(bullet.Target)
                if not aim and now >= (bullet.NextAcquire or 0) then
                    bullet.NextAcquire = now + tune.Reacquire
                    bullet.Target = AcquireBulletTarget(part, velocity.Unit)
                    aim = bullet.Target and BulletAimPoint(bullet.Target)
                end
                if aim then
                    local toTarget = aim.Position - position
                    if toTarget.Magnitude < 2 then
                        Combat.DropBullet(part) -- arrived: stop, or it would orbit
                    elseif part.Anchored then
                        Combat.BulletStatus = "Tracking " .. part.Name .. " toward " .. bullet.Target.DisplayName
                            .. " (anchored bullet: trail only, steering needs a physics part)."
                    else
                        local steered = AimMath.SteerVelocity(velocity, toTarget, maxTurn)
                        part.AssemblyLinearVelocity = steered
                        part.CFrame = CFrame.lookAt(position, position + steered)
                        Combat.BulletStatus = "Steering " .. part.Name .. " at " .. bullet.Target.DisplayName .. "."
                    end
                end
            end
        end
    end
end

function Combat.StartBulletWatch()
    if Combat._bulletConn then
        return
    end
    Combat.BulletStatus = "Waiting for a bullet. Fire once."
    Combat._bulletConn = Workspace.DescendantAdded:Connect(function(instance)
        if not instance:IsA("BasePart") then
            return
        end
        task.defer(function()
            if not (CombatSettings.BulletTrack and instance.Parent and IsBulletCandidate(instance)) then
                return
            end
            local tracked = 0
            for _ in pairs(Combat._bullets) do
                tracked += 1
            end
            if tracked >= BULLET_MAX_TRACKED then
                return
            end
            local _, _, localRoot = GetBody(LocalPlayer)
            local position = instance.Position
            Combat._bullets[instance] = {
                Born = os.clock(),
                Active = false,
                LastPos = position,
                LastTime = os.clock(),
                NearSeen = localRoot ~= nil
                    and (position - localRoot.Position).Magnitude <= CombatSettings.BulletSpawn,
            }
        end)
    end)
end

function Combat.StopBulletWatch()
    if Combat._bulletConn then
        Combat._bulletConn:Disconnect()
        Combat._bulletConn = nil
    end
    for part in pairs(Combat._bullets) do
        Combat.DropBullet(part, true)
    end
    table.clear(Combat._bullets)
    Combat.BulletStatus = "Off."
end

-- ---- spinbot ----
-- Turns your own root around the up axis every frame, so the yaw other clients and
-- the server see keeps changing; the position is never written. Whether that costs
-- enemies hits depends on how this game validates shots, which is not confirmed.
-- AutoRotate is switched off while it runs (the Humanoid fights every write
-- otherwise) and put back when it stops or the character changes.
function Combat.ResetSpin()
    local humanoid = Combat._spinHumanoid
    if humanoid and type(Combat._spinAutoRotate) == "boolean" then
        pcall(function()
            humanoid.AutoRotate = Combat._spinAutoRotate
        end)
    end
    Combat._spinHumanoid, Combat._spinAutoRotate = nil, nil
    for _, connection in ipairs(Combat._spinConns) do
        connection:Disconnect()
    end
    table.clear(Combat._spinConns)
    Combat._spinTool, Combat._shootHeld = nil, false
    Combat.SpinStatus = "Off."
end

-- Follows the equipped tool so the spin can pause while it is being used.
function Combat.WatchSpinTool(character)
    local tool = character:FindFirstChildOfClass("Tool")
    if tool == Combat._spinTool then
        return
    end
    for _, connection in ipairs(Combat._spinConns) do
        connection:Disconnect()
    end
    table.clear(Combat._spinConns)
    Combat._spinTool, Combat._shootHeld = tool, false
    if tool then
        table.insert(Combat._spinConns, tool.Activated:Connect(function()
            Combat._shootHeld, Combat._shootHeldAt = true, os.clock()
            Combat._shootUntil = os.clock() + 0.4
        end))
        table.insert(Combat._spinConns, tool.Deactivated:Connect(function()
            Combat._shootHeld = false
            Combat._shootUntil = os.clock() + 0.2
        end))
    end
end

function Combat.SpinStep(dt)
    if not CombatSettings.SpinBot then
        return
    end
    local character, humanoid, root = GetBody(LocalPlayer)
    local camera = workspace.CurrentCamera
    if not (character and camera) then
        Combat.SpinStatus = "Waiting for your character."
        return
    end
    if humanoid ~= Combat._spinHumanoid then
        Combat.ResetSpin() -- gives AutoRotate back to a previous character's humanoid
        Combat._spinHumanoid, Combat._spinAutoRotate = humanoid, humanoid.AutoRotate
    end
    if humanoid.AutoRotate then
        humanoid.AutoRotate = false
    end
    if humanoid.Sit or humanoid.SeatPart or humanoid.PlatformStand or root.Anchored
        or root.CFrame.UpVector.Y < 0.9 then
        Combat.SpinStatus = "Paused: seated, ragdolled or tilted."
        return
    end
    local now = os.clock()
    if now - Combat._lastFaceTime < 0.3 then
        Combat.SpinStatus = "Paused: punch aura is facing a target."
        return
    end

    Combat.WatchSpinTool(character)
    local viewYaw = AimMath.YawOf(camera.CFrame.LookVector)
    local currentYaw = AimMath.YawOf(root.CFrame.LookVector)
    if not (viewYaw and currentYaw) then
        return
    end

    local shooting = false
    if CombatSettings.SpinFaceOnShoot and Combat._spinTool then
        shooting = (Combat._shootHeld and now - Combat._shootHeldAt < 4)
            or now < Combat._shootUntil
            or UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
    end

    local yaw
    if shooting then
        yaw = viewYaw
        Combat.SpinStatus = "Facing the camera while you shoot."
    else
        Combat._spinFlip = not Combat._spinFlip
        yaw = AimMath.NextSpinYaw(CombatSettings.SpinMode, currentYaw, viewYaw,
            CombatSettings.SpinSpeed, CombatSettings.SpinJitter, dt, Combat._spinFlip, math.random())
        Combat.SpinStatus = "Spinning (" .. tostring(CombatSettings.SpinMode) .. ")."
    end
    if yaw ~= yaw then
        return
    end
    root.CFrame = CFrame.new(root.Position) * CFrame.Angles(0, yaw, 0)
end

function Combat.Start()
    Combat._connection = RunService.Heartbeat:Connect(function(dt)
        local ok, err = pcall(PunchStep, dt)
        if not ok then
            Combat.PunchStatus = "Error: " .. tostring(err)
        end
        ok, err = pcall(BulletStep, dt)
        if not ok then
            Combat.BulletStatus = "Error: " .. tostring(err)
        end
        ok, err = pcall(Combat.SpinStep, dt)
        if not ok then
            Combat.SpinStatus = "Error: " .. tostring(err)
        end
        Combat._gunAccumulator += dt
        if Combat._gunAccumulator >= GUN_REFRESH_INTERVAL then
            Combat._gunAccumulator = 0
            if CombatSettings.GunColorEnabled then
                pcall(Combat.PaintGun)
            end
        end
    end)
end

function Combat.Stop()
    if Combat._connection then
        Combat._connection:Disconnect()
        Combat._connection = nil
    end
    CombatSettings.PunchAura = false
    CombatSettings.GunColorEnabled = false
    CombatSettings.SpinBot = false
    Combat.ResetSpin()
    Combat.ResetGunColor()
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
        if not instance:IsA("BasePart") then
            return
        end
        local startPosition, startTime = instance.Position, os.clock()
        -- sampled shortly after spawn by displacement as well as engine velocity, so
        -- anchored and tweened bullets show up (marked [anchored])
        task.delay(0.06, function()
            if not instance.Parent then
                return
            end
            local engine = instance.AssemblyLinearVelocity
            local moved = (instance.Position - startPosition).Magnitude / math.max(os.clock() - startTime, 1e-3)
            local speed = math.max(moved, AimMath.IsSaneVector(engine) and engine.Magnitude or 0)
            if speed >= 20 and speed <= Combat.Tune.MaxSpeed then
                local key = instance.ClassName .. ":" .. instance.Name .. (instance.Anchored and " [anchored]" or "")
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
    return #lines > 0 and table.concat(lines, "\n") or "Nothing fast enough logged yet."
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

-- The namecall hook misses saved references (local cast = workspace.Raycast).
-- This hooks the ray functions themselves. Like the others, it stays installed
-- for the session and passes through while silent aim is off.
local function InstallDirectHooks()
    if Shared.DirectCovered ~= nil then
        return Shared.DirectCovered
    end
    if not Hooks.Supported or type(hookfunction) ~= "function" then
        return false
    end
    local hooked = {}
    for name in pairs(RAY_METHODS) do
        hooked[name] = pcall(function()
            local original
            original = hookfunction(Workspace[name], newcclosure(function(self, ...)
                local handler = Shared.OnNamecall
                if handler and self == Workspace and not hookBusy and not checkcaller() then
                    hookBusy = true
                    local handled, replaced = pcall(handler, self, name, ...)
                    hookBusy = false
                    if handled and replaced then
                        Shared.DirectCount = (Shared.DirectCount or 0) + 1
                        return original(self, table.unpack(replaced, 1, replaced.n))
                    end
                end
                return original(self, ...)
            end))
        end)
    end
    -- set even on a partial failure, so a retry never stacks a second hook
    Shared.DirectCovered = hooked.Raycast == true
    return Shared.DirectCovered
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

-- Re-validates the tracked target at shot time and reads its live position.
local function FreshSilent()
    local cache = Aim.SilentCache
    if not cache or os.clock() - cache.Time > SILENT_MAX_AGE then
        return nil
    end
    if cache.Humanoid.Health <= 0 or not cache.Part.Parent or not cache.Character.Parent then
        return nil
    end
    local position = cache.Part.Position
    if not AimMath.IsSaneVector(position) then
        return nil
    end
    return cache, position
end

local rollTime, rollHit = 0, false
local function RollShot()
    local now = os.clock()
    if now - rollTime > SILENT_ROLL_WINDOW then
        rollTime, rollHit = now, AimMath.HitRoll(SilentSettings.HitChance, math.random())
    end
    return rollHit
end

-- Returns the new direction for a shot ray, or nil to leave the call alone.
local function ShotDirection(cache, position, origin, direction)
    if Config.SilentAim.Method == "Auto"
        and not Silent.LooksLikeShot(origin, direction, cache.CameraPosition, cache.AimDirection,
            SilentSettings.MinRayLength) then
        Silent.Ignored += 1
        return nil
    end
    local redirected = Silent.Redirect(origin, direction, position)
    -- The muzzle can be behind cover the camera sees past. This casts from
    -- inside a namecall hook, so it needs setnamecallmethod to be safe.
    if not redirected or (SilentSettings.WallCheck and setnamecallmethod
        and not Silent.CanSee(origin, position, cache.Character)) then
        return nil
    end
    if not RollShot() then
        return nil
    end
    Silent.Redirected += 1
    SoundBoard.Play("GotHit")
    return redirected
end

local function SilentNamecall(self, method, ...)
    local selected = Config.SilentAim.Method
    local wanted = method == selected or (selected == "Auto" and RAY_METHODS[method] == true)
    if not wanted or self ~= Workspace then
        return nil
    end
    local cache, position = FreshSilent()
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
        local redirected = ShotDirection(cache, position, origin, direction)
        return redirected and table.pack(origin, redirected, params) or nil
    end

    -- FindPartOnRay, FindPartOnRayWithIgnoreList, FindPartOnRayWithWhitelist
    local ray = ...
    if typeof(ray) ~= "Ray" then
        return nil
    end
    local redirected = ShotDirection(cache, position, ray.Origin, ray.Direction)
    if not redirected then
        return nil
    end
    -- keeps every trailing argument, including explicit nils
    local arguments = table.pack(...)
    arguments[1] = Ray.new(ray.Origin, redirected)
    return arguments
end

local function SilentIndex(self, key)
    if self ~= Mouse or (key ~= "Hit" and key ~= "Target" and key ~= "UnitRay") then
        return nil
    end
    local cache, position = FreshSilent()
    if not cache or not RollShot() then
        return nil
    end
    Silent.Redirected += 1 -- counts reads, not shots
    if key == "Target" then
        return cache.Part
    end
    local from = cache.CameraPosition
    if key == "Hit" then
        return CFrame.lookAt(from, position).Rotation + position
    end
    return Ray.new(from, (position - from).Unit)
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

local function HandleNamecall(self, method, ...)
    if SilentSettings.Enabled and Config.SilentAim.Method and Config.SilentAim.Method ~= "MouseHit" then
        return SilentNamecall(self, method, ...)
    end
    return nil
end

local function HandleIndex(self, key)
    local selected = Config.SilentAim.Method
    if SilentSettings.Enabled and (selected == "MouseHit" or selected == "Auto") then
        return SilentIndex(self, key)
    end
    return nil
end

-- The hooks pcall their handlers so the game never sees our errors; record them.
local function Guard(handler, ...)
    local ok, result = pcall(handler, ...)
    if ok then
        return result
    end
    Silent.LastError = tostring(result)
    return nil
end

local function OnNamecall(self, method, ...)
    return Guard(HandleNamecall, self, method, ...)
end

local function OnIndex(self, key)
    return Guard(HandleIndex, self, key)
end

--------------------------------------------------------------------------------
-- Spinning crosshair, drawn at the same point silent aim measures from.
--------------------------------------------------------------------------------
local Crosshair = {
    Settings = {
        Enabled   = true,
        Speed     = 5000, -- degrees per second
        Length    = 10,   -- pixels
        Gap       = 5,
        Thickness = 2,
        Dot       = true,
        Color     = Theme.Accent,
    },
    Angle = 0,
    Gui = nil,
}
local CROSSHAIR_BIND = "PrivateXCrosshair"

local function CrosshairStep(dt)
    local settings, camera = Crosshair.Settings, workspace.CurrentCamera
    if not (settings.Enabled and camera) then
        Crosshair.Gui.Enabled = false
        return
    end
    Crosshair.Gui.Enabled = true
    Crosshair.Angle = (Crosshair.Angle + settings.Speed * dt) % 360
    local center = Silent.Crosshair(camera)
    local reach = settings.Gap + settings.Length / 2
    for index, arm in ipairs(Crosshair.Arms) do
        local degrees = Crosshair.Angle + (index - 1) * 90
        local radians = math.rad(degrees)
        arm.Position = UDim2.fromOffset(center.X + math.cos(radians) * reach, center.Y + math.sin(radians) * reach)
        arm.Size = UDim2.fromOffset(settings.Length, settings.Thickness)
        arm.Rotation = degrees
        arm.BackgroundColor3 = settings.Color
    end
    Crosshair.Center.Visible = settings.Dot
    Crosshair.Center.Position = UDim2.fromOffset(center.X, center.Y)
    Crosshair.Center.Size = UDim2.fromOffset(settings.Thickness + 1, settings.Thickness + 1)
    Crosshair.Center.BackgroundColor3 = settings.Color
end

function Crosshair.Start(guiParent)
    Crosshair.Gui = New("ScreenGui", {
        Name = "PrivateXCrosshair",
        ResetOnSpawn = false,
        IgnoreGuiInset = true,
        DisplayOrder = 50,
        Parent = guiParent,
    })
    local function Piece()
        return New("Frame", {
            Parent = Crosshair.Gui,
            AnchorPoint = Vector2.new(0.5, 0.5),
            BorderSizePixel = 0,
        }, { Stroke(Color3.new(0, 0, 0), 1, 0.3) })
    end
    Crosshair.Arms = { Piece(), Piece(), Piece(), Piece() }
    Crosshair.Center = Piece()
    RunService:BindToRenderStep(CROSSHAIR_BIND, Enum.RenderPriority.Camera.Value + 3, CrosshairStep)
end

function Crosshair.Stop()
    if Crosshair.Gui then
        RunService:UnbindFromRenderStep(CROSSHAIR_BIND)
        Crosshair.Gui:Destroy()
        Crosshair.Gui = nil
    end
end

--------------------------------------------------------------------------------
-- Hit alert. How this game records the attacker is unknown: a "creator" tag is a
-- common Roblox convention; otherwise the name is a labeled guess.
--------------------------------------------------------------------------------
local HitAlert = {
    Enabled = true,
    MinDamage = 5,
    Cooldown = 1.5,
    Last = -math.huge,
    Connections = {},
    Health = nil,
}

local function TaggedAttacker(humanoid)
    local tag = humanoid:FindFirstChild("creator") or humanoid:FindFirstChild("Creator")
    local value = tag and tag:IsA("ObjectValue") and tag.Value
    if value and value:IsA("Player") and value ~= LocalPlayer then
        return value
    end
    return nil
end

-- The armed enemy whose head points most directly at you, with a clear line.
local function GuessAttacker()
    local camera = workspace.CurrentCamera
    local character, _, root = GetBody(LocalPlayer)
    if not (camera and character) then
        return nil
    end
    local best, bestDot = nil, 0.95
    for _, player in ipairs(Players:GetPlayers()) do
        local other = player ~= LocalPlayer and GetBody(player)
        local head = other and other:FindFirstChild("Head")
        if head and other:FindFirstChildOfClass("Tool") then
            local offset = root.Position - head.Position
            if offset.Magnitude > 1 and offset.Magnitude <= 400 then
                local dot = head.CFrame.LookVector:Dot(offset.Unit)
                if dot > bestDot and IsVisible(camera, other, head.Position) then
                    best, bestDot = player, dot
                end
            end
        end
    end
    return best
end

function HitAlert.Start(notify)
    local healthConnection
    local function Watch(character)
        if healthConnection then
            healthConnection:Disconnect()
            healthConnection = nil
        end
        local humanoid = character:WaitForChild("Humanoid", 10)
        if not humanoid or character ~= LocalPlayer.Character or not HitAlert.Connections[1] then
            return
        end
        HitAlert.Health = humanoid.Health
        healthConnection = humanoid.HealthChanged:Connect(function(health)
            local damage = HitAlert.Health - health
            HitAlert.Health = health
            local now = os.clock()
            if not HitAlert.Enabled or damage < HitAlert.MinDamage or now - HitAlert.Last < HitAlert.Cooldown then
                return
            end
            HitAlert.Last = now
            local attacker, note = TaggedAttacker(humanoid), ""
            if not attacker then
                attacker, note = GuessAttacker(), " (guess)"
            end
            local who = attacker and (attacker.DisplayName .. " hit you" .. note) or "Hit by someone unknown"
            notify(string.format("%s: -%d HP", who, math.floor(damage + 0.5)), 3)
            SoundBoard.Play("Hit")
        end)
    end
    HitAlert.Connections[1] = LocalPlayer.CharacterAdded:Connect(Watch)
    HitAlert.Disconnect = function()
        if healthConnection then
            healthConnection:Disconnect()
            healthConnection = nil
        end
    end
    if LocalPlayer.Character then
        task.spawn(Watch, LocalPlayer.Character)
    end
end

-- Kill sound: fires when a humanoid you recently targeted (aimbot, silent aim or
-- punch aura) dies. There is no server confirmation that YOUR hit killed them.
local KillWatch = { Connections = {}, Added = nil }

local function WatchDeath(player)
    if KillWatch.Connections[player] then
        KillWatch.Connections[player]:Disconnect()
    end
    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if not humanoid then
        KillWatch.Connections[player] = nil
        return
    end
    KillWatch.Connections[player] = humanoid.Died:Connect(function()
        local recent = (Aim.Target and Aim.Target.Character == character)
            or (Aim.SilentCache and Aim.SilentCache.Character == character)
            or (Combat._lastPunchTarget == character)
        if recent then
            SoundBoard.Play("Kill")
        end
    end)
end

function KillWatch.Start()
    KillWatch.Added = Players.PlayerAdded:Connect(function(player)
        player.CharacterAdded:Connect(function() WatchDeath(player) end)
    end)
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            player.CharacterAdded:Connect(function() WatchDeath(player) end)
            if player.Character then
                WatchDeath(player)
            end
        end
    end
end

function KillWatch.Stop()
    if KillWatch.Added then
        KillWatch.Added:Disconnect()
        KillWatch.Added = nil
    end
    for _, connection in pairs(KillWatch.Connections) do
        connection:Disconnect()
    end
    table.clear(KillWatch.Connections)
end

function HitAlert.Stop()
    for _, connection in ipairs(HitAlert.Connections) do
        connection:Disconnect()
    end
    table.clear(HitAlert.Connections)
    if HitAlert.Disconnect then
        HitAlert.Disconnect()
    end
end

--------------------------------------------------------------------------------
-- Hitbox: enlarges one enemy part on this client, restored when turned off.
-- Whether this game counts hits on the enlarged part is UNKNOWN.
--------------------------------------------------------------------------------
local Hitbox = {
    Settings = { Enabled = false, Size = 4, Part = "Head", TeamCheck = true, Show = true },
    Originals = {},   -- [BasePart] = { Size, CanCollide, Massless, Outline }
    Connection = nil,
    Elapsed = 0,
    GuiParent = nil,
}
local HITBOX_REFRESH_SECONDS = 0.2

function Hitbox.Restore(part)
    local original = Hitbox.Originals[part]
    if not original then
        return
    end
    Hitbox.Originals[part] = nil
    if original.Outline then
        original.Outline:Destroy()
    end
    pcall(function()
        part.Size = original.Size
        part.CanCollide = original.CanCollide
        part.Massless = original.Massless
    end)
end

function Hitbox.Refresh()
    local settings, wanted = Hitbox.Settings, {}
    if settings.Enabled then
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer and IsEnemy(player, settings.TeamCheck) then
                local character = GetBody(player)
                local part = character and character:FindFirstChild(settings.Part)
                if part and part:IsA("BasePart") then
                    wanted[part] = true
                end
            end
        end
    end
    -- dead, respawned, teammate or a different part selected: put it back
    for part in pairs(Hitbox.Originals) do
        if not wanted[part] then
            Hitbox.Restore(part)
        end
    end
    local size = Vector3.new(settings.Size, settings.Size, settings.Size)
    for part in pairs(wanted) do
        local original = Hitbox.Originals[part]
        if not original then
            original = { Size = part.Size, CanCollide = part.CanCollide, Massless = part.Massless }
            Hitbox.Originals[part] = original
        end
        if part.Size ~= size then
            part.Size = size
        end
        part.CanCollide = false
        part.Massless = true
        if settings.Show and not original.Outline then
            original.Outline = New("SelectionBox", {
                Adornee = part,
                Color3 = Theme.Accent,
                LineThickness = 0.03,
                Parent = Hitbox.GuiParent,
            })
        elseif not settings.Show and original.Outline then
            original.Outline:Destroy()
            original.Outline = nil
        end
    end
end

function Hitbox.Start(guiParent)
    Hitbox.GuiParent = guiParent
    Hitbox.Connection = RunService.Heartbeat:Connect(function(dt)
        Hitbox.Elapsed += dt
        if Hitbox.Elapsed >= HITBOX_REFRESH_SECONDS then
            Hitbox.Elapsed = 0
            pcall(Hitbox.Refresh)
        end
    end)
end

function Hitbox.Stop()
    if Hitbox.Connection then
        Hitbox.Connection:Disconnect()
        Hitbox.Connection = nil
    end
    for part in pairs(Hitbox.Originals) do
        Hitbox.Restore(part)
    end
end

--------------------------------------------------------------------------------
-- Skybox changer: tints the sky by adjusting workspace.Lighting properties
-- (ClockTime, Ambient, FogColor, Brightness) plus a ColorCorrection tint.
-- Earlier I wrote this as a swap of Lighting.Sky textures with asset ids I
-- had not sourced from anywhere real -- that was a mistake (invented
-- build-dependent data), and those ids were never confirmed to exist. This
-- version only touches engine properties every place has, so it cannot
-- 404 or silently fail to load a texture. It does NOT replace a custom Sky
-- object (a textured skybox) this game may already use; it sits alongside it.
--------------------------------------------------------------------------------
local SKY_PRESETS = {
    { Name = "Default (this game)" },
    { Name = "Clear day", ClockTime = 14, Ambient = Color3.fromRGB(150, 150, 150),
        OutdoorAmbient = Color3.fromRGB(180, 190, 200), Brightness = 2.5,
        FogColor = Color3.fromRGB(180, 210, 255), FogStart = 400, FogEnd = 3000,
        Tint = Color3.fromRGB(255, 255, 255) },
    { Name = "Night", ClockTime = 0, Ambient = Color3.fromRGB(20, 20, 35),
        OutdoorAmbient = Color3.fromRGB(15, 15, 30), Brightness = 0.6,
        FogColor = Color3.fromRGB(5, 5, 15), FogStart = 50, FogEnd = 600,
        Tint = Color3.fromRGB(190, 190, 255) },
    { Name = "Sunset", ClockTime = 18, Ambient = Color3.fromRGB(120, 80, 60),
        OutdoorAmbient = Color3.fromRGB(150, 90, 60), Brightness = 1.6,
        FogColor = Color3.fromRGB(255, 140, 80), FogStart = 150, FogEnd = 1800,
        Tint = Color3.fromRGB(255, 180, 140) },
    { Name = "Red sky", ClockTime = 12, Ambient = Color3.fromRGB(90, 20, 20),
        OutdoorAmbient = Color3.fromRGB(120, 25, 25), Brightness = 1.8,
        FogColor = Color3.fromRGB(120, 10, 10), FogStart = 100, FogEnd = 1500,
        Tint = Color3.fromRGB(255, 90, 90) },
}
local SKY_PROPERTIES = { "ClockTime", "Ambient", "OutdoorAmbient", "Brightness", "FogColor", "FogStart", "FogEnd" }

local SkyChanger = { Original = nil, Tint = nil, Current = "Default (this game)" }

local function SkyTint()
    local lighting = game:GetService("Lighting")
    local tint = lighting:FindFirstChild("PrivateXSkyTint")
    if not tint then
        tint = New("ColorCorrectionEffect", { Name = "PrivateXSkyTint", Parent = lighting })
    end
    return tint
end

-- Captures whatever this game shipped with, once, before anything changes Lighting.
function SkyChanger.Capture()
    if SkyChanger.Original == nil then
        local lighting = game:GetService("Lighting")
        local original = {}
        for _, property in ipairs(SKY_PROPERTIES) do
            original[property] = lighting[property]
        end
        SkyChanger.Original = original
    end
    return SkyChanger.Original
end

function SkyChanger.Apply(name)
    local lighting = game:GetService("Lighting")
    SkyChanger.Capture()

    local preset
    for _, candidate in ipairs(SKY_PRESETS) do
        if candidate.Name == name then
            preset = candidate
            break
        end
    end
    if not preset then
        return
    end
    SkyChanger.Current = name

    for _, property in ipairs(SKY_PROPERTIES) do
        lighting[property] = preset[property] ~= nil and preset[property] or SkyChanger.Original[property]
    end
    local tint = SkyTint()
    tint.TintColor = preset.Tint or Color3.fromRGB(255, 255, 255)
    tint.Enabled = preset.Tint ~= nil
end

function SkyChanger.Restore()
    if SkyChanger.Original ~= nil then
        SkyChanger.Apply("Default (this game)")
        local lighting = game:GetService("Lighting")
        local tint = lighting:FindFirstChild("PrivateXSkyTint")
        if tint then
            tint:Destroy()
        end
    end
end

--------------------------------------------------------------------------------
-- World visuals: fullbright, no fog, field of view and self chams.
-- They live on SkyChanger.World because the main chunk is at Luau's limit of 200
-- local variables: a new top-level local would stop the whole script loading.
-- Lighting is re-asserted every frame while a toggle is on (games rewrite it), and
-- the baseline comes from SkyChanger, so the skybox picker keeps working.
--------------------------------------------------------------------------------
do
    local World = {
        Settings = {
            Fullbright            = false,
            NoFog                 = false,
            FovEnabled            = false,
            Fov                   = 90,
            Chams                 = false,
            ChamsFill             = Theme.Accent,
            ChamsOutline          = Theme.Text,
            ChamsFillTransparency = 0.5,
        },
    }
    SkyChanger.World = World
    local BIND = "PrivateXWorld"
    local FULLBRIGHT_AMBIENT = Color3.fromRGB(178, 178, 178)
    local Lighting = game:GetService("Lighting")

    local function SetIfChanged(object, property, value)
        if object[property] ~= value then
            object[property] = value
        end
    end

    local function StepLight()
        local settings = World.Settings
        local wantLight, wantFog = settings.Fullbright, settings.NoFog

        if (wantLight or wantFog) and not World._touched then
            SkyChanger.Capture() -- baseline before the first write
            World._shadows = Lighting.GlobalShadows
            local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
            World._atmosphere = atmosphere
            World._atmosphereOriginal = atmosphere
                and { Density = atmosphere.Density, Haze = atmosphere.Haze } or nil
            World._touched = true
        end

        -- a toggle that just went off: restore, then let the other one re-assert below
        if World._lastLight and not wantLight then
            if World._shadows ~= nil then
                Lighting.GlobalShadows = World._shadows
            end
            SkyChanger.Apply(SkyChanger.Current)
        end
        if World._lastFog and not wantFog then
            local atmosphere, original = World._atmosphere, World._atmosphereOriginal
            if atmosphere and atmosphere.Parent and original then
                atmosphere.Density, atmosphere.Haze = original.Density, original.Haze
            end
            SkyChanger.Apply(SkyChanger.Current)
        end
        World._lastLight, World._lastFog = wantLight, wantFog
        if not (wantLight or wantFog) then
            World._touched = false
            return
        end

        if wantLight then
            SetIfChanged(Lighting, "Brightness", 2)
            SetIfChanged(Lighting, "ClockTime", 14)
            SetIfChanged(Lighting, "Ambient", FULLBRIGHT_AMBIENT)
            SetIfChanged(Lighting, "OutdoorAmbient", FULLBRIGHT_AMBIENT)
            SetIfChanged(Lighting, "GlobalShadows", false)
        end
        if wantFog then
            SetIfChanged(Lighting, "FogStart", 0)
            SetIfChanged(Lighting, "FogEnd", 1e6)
            local atmosphere = World._atmosphere
            if atmosphere and atmosphere.Parent then
                SetIfChanged(atmosphere, "Density", 0)
                SetIfChanged(atmosphere, "Haze", 0)
            end
        end
    end

    local function StepFov()
        local camera = workspace.CurrentCamera
        if not camera then
            return
        end
        if World.Settings.FovEnabled then
            if World._fovOriginal == nil then
                World._fovOriginal = camera.FieldOfView
            end
            SetIfChanged(camera, "FieldOfView", World.Settings.Fov)
        elseif World._fovOriginal ~= nil then
            camera.FieldOfView = World._fovOriginal
            World._fovOriginal = nil
        end
    end

    local function StepChams()
        local settings = World.Settings
        local character = LocalPlayer.Character
        if settings.Chams and character and character.Parent then
            local highlight = World._highlight
            if not highlight or not highlight.Parent then
                highlight = New("Highlight", {
                    Name = "PrivateXChams",
                    DepthMode = Enum.HighlightDepthMode.Occluded,
                    Parent = World._guiParent,
                })
                World._highlight = highlight
            end
            SetIfChanged(highlight, "Adornee", character)
            SetIfChanged(highlight, "FillColor", settings.ChamsFill)
            SetIfChanged(highlight, "OutlineColor", settings.ChamsOutline)
            SetIfChanged(highlight, "FillTransparency", settings.ChamsFillTransparency)
        elseif World._highlight then
            World._highlight:Destroy()
            World._highlight = nil
        end
    end

    function World.Start(guiParent)
        World._guiParent = guiParent
        RunService:BindToRenderStep(BIND, Enum.RenderPriority.Camera.Value + 4, function()
            pcall(StepLight)
            pcall(StepFov)
            pcall(StepChams)
        end)
    end

    function World.Stop()
        pcall(function()
            RunService:UnbindFromRenderStep(BIND)
        end)
        local settings = World.Settings
        settings.Fullbright, settings.NoFog, settings.FovEnabled, settings.Chams = false, false, false, false
        -- one release pass by hand, since the bound step is gone
        pcall(StepLight)
        pcall(StepFov)
        pcall(StepChams)
    end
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
local BANNER_FILE = "privatex_banner.png"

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
        Name = "PrivateXLoading",
        ResetOnSpawn = false,
        IgnoreGuiInset = true,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        DisplayOrder = 100,
        Parent = guiParent,
    })

    -- a small Linoria window: black edge, accent outline, Code font
    self.Root = New("CanvasGroup", {
        Parent = self.Gui,
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(320, 108),
        BackgroundColor3 = Color3.new(0, 0, 0),
        BorderSizePixel = 0,
        GroupTransparency = 0,
    })

    local window = New("Frame", {
        Parent = self.Root,
        Position = UDim2.fromOffset(1, 1),
        Size = UDim2.new(1, -2, 1, -2),
        BackgroundColor3 = Theme.Panel,
        BorderColor3 = Theme.Accent,
        BorderMode = Enum.BorderMode.Inset,
    })

    self.Banner = New("ImageLabel", {
        Parent = window,
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        ScaleType = Enum.ScaleType.Crop,
        Visible = false,
        ZIndex = 1,
    })

    local function Label(position, text, size)
        return New("TextLabel", {
            Parent = window,
            Position = position,
            Size = UDim2.new(1, -16, 0, 18),
            BackgroundTransparency = 1,
            Text = text,
            TextColor3 = Theme.Text,
            TextStrokeTransparency = 0,
            TextXAlignment = Enum.TextXAlignment.Left,
            Font = Enum.Font.Code,
            TextSize = size,
            ZIndex = 3,
        })
    end
    self.Title = Label(UDim2.fromOffset(8, 5), "Private X v2", 16)
    self.Subtitle = Label(UDim2.fromOffset(16, 40), "Loading", 14)

    -- groupbox behind the progress text and bar
    New("Frame", {
        Parent = window,
        Position = UDim2.fromOffset(8, 30),
        Size = UDim2.new(1, -16, 1, -38),
        BackgroundColor3 = Theme.Bg,
        BorderColor3 = Theme.Off,
        ZIndex = 2,
    }, {
        New("Frame", { Size = UDim2.new(1, 0, 0, 2), BackgroundColor3 = Theme.Accent, BorderSizePixel = 0, ZIndex = 2 }),
    })

    local track = New("Frame", {
        Parent = window,
        Position = UDim2.fromOffset(16, 62),
        Size = UDim2.new(1, -32, 0, 14),
        BackgroundColor3 = Theme.Panel,
        BorderColor3 = Color3.new(0, 0, 0),
        ZIndex = 3,
    })
    self.Track = track

    self.Fill = New("Frame", {
        Parent = track,
        Size = UDim2.fromScale(0, 1),
        BackgroundColor3 = Theme.Accent,
        BorderSizePixel = 0,
        ZIndex = 4,
    })

    self.Status = Label(UDim2.fromOffset(16, 78), "starting...", 13)

    -- Optional banner: fetched off-thread so it never delays startup.
    task.spawn(function()
        local asset = ResolveBannerAsset(bannerUrl)
        if asset and self.Gui then
            self.Banner.Image = asset
            self.Banner.Visible = true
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
    self:Step(1, "ready")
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
    -- the second name is the pre-rename script, if it is still running
    for _, key in ipairs({ "PrivateXUnload", "FemboyHubUnload" }) do
        if env[key] then
            pcall(env[key])
        end
    end
end

local guiParent = ResolveGuiParent()
local loading = Loading.new(guiParent, Config.LoadingScreen.BannerUrl)
loading:Step(0.15, "checking executor support...")

local Library, Toggles, Options = CreateUILibrary(guiParent)

loading:Step(0.4, "building menu...")

local camera = workspace.CurrentCamera
local viewport = camera and camera.ViewportSize or Vector2.new(800, 450)
local window = Library:CreateWindow({
    Title = "Private X v2",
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
    Library.Unloaded = true
    loading:Close()
    destroyLauncher()
    Aim.Stop()
    Combat.Stop()
    Combat.StopBulletWatch()
    SilentSettings.Enabled = false
    Shared.OnNamecall = nil
    Shared.OnIndex = nil
    Esp.Stop()
    BountyAlerts.Stop()
    HitAlert.Stop()
    KillWatch.Stop()
    SoundBoard.Stop()
    SkyChanger.World.Stop()
    SkyChanger.Restore()
    Hitbox.Stop()
    Crosshair.Stop()
    if getgenv then
        getgenv().PrivateXUnload = nil
    end
end
Library:OnUnload(Cleanup)
if getgenv then
    getgenv().PrivateXUnload = function()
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

local function AddColor(box, flag, text, default, callback)
    box:AddLabel(text):AddColorPicker(flag, { Default = default, Title = text, Callback = callback })
    table.insert(savedFlags, { flag = flag, object = Options[flag] })
end

local loadingConfig, saveQueued = false, false

local function SaveConfig()
    if type(writefile) ~= "function" then
        return false
    end
    local data = {}
    for _, entry in ipairs(savedFlags) do
        local value = entry.object.Value
        if typeof(value) == "Color3" then
            value = { value.R, value.G, value.B }
        end
        data[entry.flag] = value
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
        if typeof(entry.object.Value) == "Color3" then
            if type(value) == "table" and type(value[1]) == "number"
                and type(value[2]) == "number" and type(value[3]) == "number" then
                pcall(entry.object.SetValueRGB, entry.object, Color3.new(value[1], value[2], value[3]))
            end
        elseif value ~= nil and typeof(value) == typeof(entry.object.Value) then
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
AddToggle(espPlayers, "esp.distance", "Distance", Settings.Distance, function(v) Settings.Distance = v end)
AddColor(espPlayers, "esp.boxColor", "Box color", Settings.BoxColor, function(v) Settings.BoxColor = v end)
AddColor(espPlayers, "esp.nameColor", "Name color", Settings.NameColor, function(v) Settings.NameColor = v end)
AddColor(espPlayers, "esp.distanceColor", "Distance color", Settings.DistanceColor, function(v) Settings.DistanceColor = v end)
AddColor(espPlayers, "esp.healthColor", "Health color", Settings.HealthColor, function(v) Settings.HealthColor = v end)

local espRange = espTab:AddRightGroupbox("Range")
AddSlider(espRange, "esp.maxDistance", "Max distance", 100, 3000, Settings.MaxDistance, function(v) Settings.MaxDistance = v end, 50, 0, " studs")
espRange:AddLabel("Bounty source: " .. tostring(Config.Bounty.Source)
    .. ". Only players with a bounty above 0 are marked.", true)

local aimTab = window:AddTab("Aim")
local aimbotBox = aimTab:AddLeftGroupbox("Aimbot")
AddToggle(aimbotBox, "aim.enabled", "Aimbot", AimSettings.Aimbot, function(v) AimSettings.Aimbot = v end)
AddToggle(aimbotBox, "aim.holdButton", "Hold AIM button (off = always aim)", AimSettings.HoldButton, function(v) AimSettings.HoldButton = v end)
AddToggle(aimbotBox, "aim.wallCheck", "Wall check", AimSettings.WallCheck, function(v) AimSettings.WallCheck = v end)
AddToggle(aimbotBox, "aim.showFov", "Show FOV circle", AimSettings.ShowFov, function(v) AimSettings.ShowFov = v end)
AddDropdown(aimbotBox, "aim.targetPart", "Target part", { "Head", "HumanoidRootPart" }, AimSettings.TargetPart, function(v) AimSettings.TargetPart = v end)
AddDropdown(aimbotBox, "aim.priority", "Target priority", { "Screen", "Distance", "Health" }, AimSettings.Priority, function(v) AimSettings.Priority = v end)
AddToggle(aimbotBox, "aim.teamCheck", "Team check", AimSettings.TeamCheck, function(v) AimSettings.TeamCheck = v end)
aimbotBox:AddLabel("Team check only has anyone to skip if this game actually assigns Teams; if it doesn't, the toggle has nothing to filter.", true)

local aimTuning = aimTab:AddRightGroupbox("Tuning")
AddSlider(aimTuning, "aim.fov", "FOV radius", 40, 400, AimSettings.FovRadius, function(v) AimSettings.FovRadius = v end, 5, 0, " px")
AddSlider(aimTuning, "aim.smoothing", "Smoothing (1 = snap)", 1, 20, AimSettings.Smoothing, function(v) AimSettings.Smoothing = v end, 1, 0, "")
AddSlider(aimTuning, "aim.distance", "Aim distance", 50, 1500, AimSettings.AimDistance, function(v) AimSettings.AimDistance = v end, 10, 0, " studs")
aimTuning:AddLabel("FOV, smoothing and distance are uncalibrated starting values. Tune them in game.", true)

local hitboxBox = aimTab:AddLeftGroupbox("Hitbox (aimbot + silent aim)")
local hitbox = Hitbox.Settings
AddToggle(hitboxBox, "hitbox.enabled", "Hitbox expander", hitbox.Enabled, function(v) hitbox.Enabled = v end)
AddToggle(hitboxBox, "hitbox.team", "Team check", hitbox.TeamCheck, function(v) hitbox.TeamCheck = v end)
AddToggle(hitboxBox, "hitbox.show", "Show hitbox", hitbox.Show, function(v) hitbox.Show = v end)
AddDropdown(hitboxBox, "hitbox.part", "Hitbox part", { "Head", "HumanoidRootPart" }, hitbox.Part, function(v) hitbox.Part = v end)
AddSlider(hitboxBox, "hitbox.size", "Size", 1, 15, hitbox.Size, function(v) hitbox.Size = v end, 1, 0, " studs")
Hitbox.Start(guiParent)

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
    if ready and Config.SilentAim.Method ~= "MouseHit" and not InstallDirectHooks() then
        reason = reason .. ". Direct calls are not covered: hookfunction is unavailable or failed."
    end
    silentLabel:SetText(reason)
    return ready
end

local silentStats = silentBox:AddLabel("Target: none", true)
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
AddSlider(silentTargeting, "silent.fov", "FOV radius", 40, 400, SilentSettings.FovRadius, function(v) SilentSettings.FovRadius = v end, 5, 0, " px")
AddSlider(silentTargeting, "silent.distance", "Max distance", 50, 1500, SilentSettings.MaxDistance, function(v) SilentSettings.MaxDistance = v end, 10, 0, " studs")
AddSlider(silentTargeting, "silent.minRay", "Min ray length (Auto)", 5, 200, SilentSettings.MinRayLength, function(v) SilentSettings.MinRayLength = v end, 5, 0, " studs")

local miscTab = window:AddTab("Misc")

local punchBox = miscTab:AddLeftGroupbox("Punch aura")
local punchLabel = punchBox:AddLabel("Off.", true)
AddToggle(punchBox, "combat.punch", "Punch aura", CombatSettings.PunchAura, function(v) CombatSettings.PunchAura = v end)
AddToggle(punchBox, "combat.punchTeam", "Team check", CombatSettings.PunchTeamCheck, function(v) CombatSettings.PunchTeamCheck = v end)
AddToggle(punchBox, "combat.punchFace", "Face target", CombatSettings.PunchFace, function(v) CombatSettings.PunchFace = v end)
AddToggle(punchBox, "combat.punchWall", "Wall check", CombatSettings.PunchWallCheck, function(v) CombatSettings.PunchWallCheck = v end)
AddDropdown(punchBox, "combat.punchMethod", "Swing method", { "Activate", "Click" }, CombatSettings.PunchMethod, function(v) CombatSettings.PunchMethod = v end)
AddSlider(punchBox, "combat.punchRange", "Range", 2, 30, CombatSettings.PunchRange, function(v) CombatSettings.PunchRange = v end, 1, 0, " studs")
AddSlider(punchBox, "combat.punchInterval", "Interval", 0.1, 2, CombatSettings.PunchInterval, function(v) CombatSettings.PunchInterval = v end, 0.1, 1, " s")

local visualsBox = miscTab:AddLeftGroupbox("Gun color")
local gunColorLabel = visualsBox:AddLabel("Off.", true)
local function RefreshGun()
    if menuReady then
        local _, message = Combat.RefreshGun()
        gunColorLabel:SetText(message)
    end
end
AddToggle(visualsBox, "misc.gunEnabled", "Custom gun color", false, function(v)
    CombatSettings.GunColorEnabled = v
    local _, message = Combat.RefreshGun()
    gunColorLabel:SetText(message)
end)
AddToggle(visualsBox, "misc.gunTextures", "Hide textures", CombatSettings.GunHideTextures, function(v)
    CombatSettings.GunHideTextures = v
    RefreshGun()
end)
AddToggle(visualsBox, "misc.gunViewmodel", "Color viewmodel too", CombatSettings.GunViewmodel, function(v)
    CombatSettings.GunViewmodel = v
    RefreshGun()
end)
AddToggle(visualsBox, "misc.gunMaterial", "True color (force material)", CombatSettings.GunForceMaterial, function(v)
    CombatSettings.GunForceMaterial = v
    RefreshGun()
end)
AddColor(visualsBox, "misc.gunColor", "Gun color", CombatSettings.GunColor, function(color)
    CombatSettings.GunColor = color
    if menuReady then
        local _, message = Combat.PaintGun()
        gunColorLabel:SetText(message)
    end
end)
visualsBox:AddButton("Reset gun color", function()
    Toggles["misc.gunEnabled"]:SetValue(false)
end)

local bulletBox = miscTab:AddRightGroupbox("Bullet tracking")
local bulletLabel = bulletBox:AddLabel("Off.", true)
AddToggle(bulletBox, "combat.bulletTrack", "Bullet tracking", false, function(v)
    CombatSettings.BulletTrack = v
    if v then
        Combat.StartBulletWatch()
    else
        Combat.StopBulletWatch()
    end
end)
AddToggle(bulletBox, "combat.bulletTeam", "Team check", CombatSettings.BulletTeamCheck, function(v) CombatSettings.BulletTeamCheck = v end)
AddToggle(bulletBox, "combat.bulletWall", "Wall check", CombatSettings.BulletWallCheck, function(v) CombatSettings.BulletWallCheck = v end)
AddSlider(bulletBox, "combat.bulletTurn", "Turn rate", 30, 720, CombatSettings.BulletTurnRate, function(v) CombatSettings.BulletTurnRate = v end, 10, 0, " deg/s")
AddSlider(bulletBox, "combat.bulletCone", "Target cone", 5, 90, CombatSettings.BulletCone, function(v) CombatSettings.BulletCone = v end, 5, 0, " deg")
AddSlider(bulletBox, "combat.bulletDistance", "Max distance", 50, 1500, CombatSettings.BulletDistance, function(v) CombatSettings.BulletDistance = v end, 10, 0, " studs")
AddSlider(bulletBox, "combat.bulletVelocity", "Velocity threshold", 10, 300, CombatSettings.BulletVelocity, function(v) CombatSettings.BulletVelocity = v end, 5, 0, " studs/s")
AddSlider(bulletBox, "combat.bulletSpawn", "Spawn radius", 5, 80, CombatSettings.BulletSpawn, function(v) CombatSettings.BulletSpawn = v end, 5, 0, " studs")
AddSlider(bulletBox, "combat.bulletLife", "Trail lifetime", 0.1, 2, CombatSettings.BulletTrailLife, function(v) CombatSettings.BulletTrailLife = v end, 0.1, 1, " s")
AddColor(bulletBox, "combat.bulletColor", "Trail color", CombatSettings.BulletColor, function(color) CombatSettings.BulletColor = color end)
bulletBox:AddLabel("Only a bullet your client simulates can be steered. Anchored or tweened bullets get the trail only.", true)
local bulletProbeLabel = bulletBox:AddLabel("Probe is off.", true)
bulletBox:AddButton("Probe fast parts (5s)", function()
    BulletProbe.Start(5)
    bulletProbeLabel:SetText("Probing for 5 seconds...")
    task.delay(5.2, function()
        bulletProbeLabel:SetText(BulletProbe.Summary())
    end)
end)

local soundBox = miscTab:AddRightGroupbox("Hit sounds")
AddToggle(soundBox, "misc.sounds", "Hit sounds", SoundSettings.Enabled, function(v) SoundSettings.Enabled = v end)
AddSlider(soundBox, "misc.soundVolume", "Volume", 0, 1, SoundSettings.Volume, function(v) SoundSettings.Volume = v end, 0.05, 2, "")
AddDropdown(soundBox, "misc.soundPack", "Meme pack",
    { "Classic (default)", "Vine boom / Bruh / Oof", "Sheesh / Za Warudo / Oof", "MLG (air horn + sad violin)" },
    "Classic (default)", function(v) ApplyMemePack(v) end)

local skyBox = miscTab:AddRightGroupbox("Skybox")
AddDropdown(skyBox, "misc.skybox", "Skybox",
    { "Default (this game)", "Clear day", "Night", "Sunset", "Red sky" },
    "Default (this game)", function(v) SkyChanger.Apply(v) end)

-- Spinbot and world visuals. A function so its locals do not count against the
-- main chunk's 200-local limit.
function Combat.BuildMiscUI()
    local spinBox = miscTab:AddLeftGroupbox("Spinbot")
    Combat.SpinLabel = spinBox:AddLabel("Off.", true)
    AddToggle(spinBox, "combat.spin", "Spinbot", CombatSettings.SpinBot, function(v)
        CombatSettings.SpinBot = v
        if not v then
            Combat.ResetSpin()
        end
    end)
    AddDropdown(spinBox, "combat.spinMode", "Mode", { "Spin", "Jitter", "Random" }, CombatSettings.SpinMode,
        function(v) CombatSettings.SpinMode = v end)
    AddSlider(spinBox, "combat.spinSpeed", "Spin speed (Spin)", 60, 3600, CombatSettings.SpinSpeed,
        function(v) CombatSettings.SpinSpeed = v end, 60, 0, " deg/s")
    AddSlider(spinBox, "combat.spinJitter", "Jitter angle (Jitter)", 10, 180, CombatSettings.SpinJitter,
        function(v) CombatSettings.SpinJitter = v end, 10, 0, " deg")
    AddToggle(spinBox, "combat.spinFace", "Face camera while shooting", CombatSettings.SpinFaceOnShoot,
        function(v) CombatSettings.SpinFaceOnShoot = v end)

    local world = SkyChanger.World.Settings
    local worldBox = miscTab:AddRightGroupbox("World visuals")
    AddToggle(worldBox, "misc.fullbright", "Fullbright", world.Fullbright, function(v) world.Fullbright = v end)
    AddToggle(worldBox, "misc.noFog", "Remove fog", world.NoFog, function(v) world.NoFog = v end)
    AddToggle(worldBox, "misc.fovOn", "Field of view override", world.FovEnabled, function(v) world.FovEnabled = v end)
    AddSlider(worldBox, "misc.fov", "Field of view", 30, 120, world.Fov, function(v) world.Fov = v end, 1, 0, " deg")
    worldBox:AddLabel("The FOV override is re-applied every frame, so it also overrides FOV changes the game makes.", true)

    local chamsBox = miscTab:AddRightGroupbox("Self chams")
    AddToggle(chamsBox, "misc.chams", "Self chams", world.Chams, function(v) world.Chams = v end)
    AddColor(chamsBox, "misc.chamsFill", "Fill color", world.ChamsFill, function(color) world.ChamsFill = color end)
    AddColor(chamsBox, "misc.chamsOutline", "Outline color", world.ChamsOutline, function(color) world.ChamsOutline = color end)
    AddSlider(chamsBox, "misc.chamsAlpha", "Fill transparency", 0, 1, world.ChamsFillTransparency,
        function(v) world.ChamsFillTransparency = v end, 0.05, 2, "")
end
Combat.BuildMiscUI()

local hubBox = miscTab:AddLeftGroupbox("Hub")
hubBox:AddButton("Close menu", function() task.spawn(Library.Toggle, Library) end)
hubBox:AddButton("ESP diagnostics", function()
    Library:Notify("ESP diagnostics\n" .. Esp.Diagnose(), 12)
end)
hubBox:AddButton("Save settings now", function()
    Library:Notify(SaveConfig() and "Settings saved." or "Could not save: executor has no writefile.", 3)
end)
AddToggle(hubBox, "misc.hitAlert", "Hit alert", HitAlert.Enabled, function(v) HitAlert.Enabled = v end)
hubBox:AddButton("Unload Private X", function()
    Library:Unload()
end)
hubBox:AddLabel("Menu key"):AddKeyPicker("MenuKeybind", { Default = "RightShift", NoUI = true, Text = "Menu key" })
Library.ToggleKeybind = Options.MenuKeybind

Shared.OnNamecall = OnNamecall
Shared.OnIndex = OnIndex

local crossTab = window:AddTab("Crosshair")
local crossBox = crossTab:AddLeftGroupbox("Crosshair")
local cross = Crosshair.Settings
AddToggle(crossBox, "cross.enabled", "Crosshair", cross.Enabled, function(v) cross.Enabled = v end)
AddToggle(crossBox, "cross.dot", "Center dot", cross.Dot, function(v) cross.Dot = v end)
AddColor(crossBox, "cross.color", "Crosshair color", cross.Color, function(v) cross.Color = v end)
local shapeBox = crossTab:AddRightGroupbox("Spin and shape")
AddSlider(shapeBox, "cross.speed", "Spin speed", 0, 5000, cross.Speed, function(v) cross.Speed = v end, 50, 0, " deg/s")
AddSlider(shapeBox, "cross.length", "Length", 2, 40, cross.Length, function(v) cross.Length = v end, 1, 0, " px")
AddSlider(shapeBox, "cross.gap", "Gap", 0, 30, cross.Gap, function(v) cross.Gap = v end, 1, 0, " px")
AddSlider(shapeBox, "cross.thickness", "Thickness", 1, 8, cross.Thickness, function(v) cross.Thickness = v end, 1, 0, " px")
Crosshair.Start(guiParent)
SkyChanger.World.Start(guiParent)

task.spawn(function()
    while not Library.Unloaded and punchLabel do
        if not window.Holder.Visible then
            task.wait(0.5)
            continue
        end
        punchLabel:SetText(Combat.PunchStatus)
        silentStats:SetText(string.format("Target: %s\nRedirected: %d\nIgnored rays: %d\nError: %s\nDirect calls redirected: %d",
            Silent.TargetName or "none", Silent.Redirected, Silent.Ignored, Silent.LastError or "none",
            Shared.DirectCount or 0))
        if CombatSettings.BulletTrack then
            bulletLabel:SetText(Combat.BulletStatus)
        else
            bulletLabel:SetText("Off.")
        end
        if Combat.SpinLabel then
            Combat.SpinLabel:SetText(CombatSettings.SpinBot and Combat.SpinStatus or "Off.")
        end
        task.wait(0.5)
    end
end)

loading:Step(0.7, "starting esp...")
Esp.Start(guiParent)
BountyAlerts.Start()
HitAlert.Start(function(text, seconds)
    Library:Notify(text, seconds)
end)
KillWatch.Start()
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
