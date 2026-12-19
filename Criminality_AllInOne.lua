-- Criminality (assumed from "Crimalaty") — mobile, single-file build.
-- Everything (ui library + combat + visuals) is in this ONE script now — no readfile,
-- no loadstring, no second file. Paste this whole thing into your executor and run it.
-- Combat (aimbot + silent aim) and Visuals (ESP, bounty ESP, chams, radar).
-- Silent aim needs hookmetamethod, newcclosure, checkcaller, getnamecallmethod; if your
-- executor lacks any of them, silent aim is gated off and the menu says so — everything
-- else still runs.

----------------------------------------------------------------------
-- WrenchUI — small Luau UI library
----------------------------------------------------------------------
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local CoreGui = game:GetService("CoreGui")

local Library = {
	Flags = {},
	Alive = true,
	Gui = nil,
	Theme = {
		Background = Color3.fromRGB(16, 16, 22),
		Panel = Color3.fromRGB(24, 24, 32),
		Element = Color3.fromRGB(36, 36, 48),
		Outline = Color3.fromRGB(54, 54, 72),
		Accent = Color3.fromRGB(255, 130, 200),
		Text = Color3.fromRGB(235, 235, 245),
		SubText = Color3.fromRGB(150, 150, 170),
	},
}

local connections = {}
local unloadCallbacks = {}

local function track(conn)
	table.insert(connections, conn)
	return conn
end

local function make(class, props, parent)
	local inst = Instance.new(class)
	for k, v in pairs(props) do
		inst[k] = v
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

local function round(parent, radius)
	make("UICorner", { CornerRadius = UDim.new(0, radius or 6) }, parent)
end

local function outline(parent, color)
	make("UIStroke", { Color = color or Library.Theme.Outline, Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, parent)
end

local function pad(parent, all)
	make("UIPadding", {
		PaddingTop = UDim.new(0, all), PaddingBottom = UDim.new(0, all),
		PaddingLeft = UDim.new(0, all), PaddingRight = UDim.new(0, all),
	}, parent)
end

local function list(parent, gap)
	return make("UIListLayout", { Padding = UDim.new(0, gap or 6), SortOrder = Enum.SortOrder.LayoutOrder }, parent)
end

local function tween(obj, seconds, props)
	TweenService:Create(obj, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props):Play()
end

local function text(parent, str, size, color, alignment)
	return make("TextLabel", {
		BackgroundTransparency = 1,
		Text = str,
		TextSize = size or 13,
		Font = Enum.Font.GothamMedium,
		TextColor3 = color or Library.Theme.Text,
		TextXAlignment = alignment or Enum.TextXAlignment.Left,
	}, parent)
end

local function fire(callback, ...)
	if callback then
		local ok, err = pcall(callback, ...)
		if not ok then
			warn("[WrenchUI] callback error: " .. tostring(err))
		end
	end
end

local function guiParent()
	local ok, hidden = pcall(function()
		return gethui()
	end)
	if ok and hidden then
		return hidden
	end
	return CoreGui
end

local function isPress(input)
	return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
end

local function isMove(input)
	return input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch
end

----------------------------------------------------------------------
-- Section (element factory)
----------------------------------------------------------------------
local Section = {}
Section.__index = Section

function Section:_row(height)
	return make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, height) }, self.Body)
end

function Section:AddLabel(str)
	local row = self:_row(18)
	local lbl = text(row, str, 12, Library.Theme.SubText)
	lbl.Size = UDim2.new(1, 0, 1, 0)
	return { SetText = function(_, s) lbl.Text = s end }
end

function Section:AddButton(o)
	local btn = make("TextButton", {
		Size = UDim2.new(1, 0, 0, 36),
		BackgroundColor3 = Library.Theme.Element,
		AutoButtonColor = false,
		Text = o.Name,
		TextSize = 13,
		Font = Enum.Font.GothamMedium,
		TextColor3 = Library.Theme.Text,
	}, self.Body)
	round(btn, 5)
	outline(btn)
	track(btn.MouseEnter:Connect(function() tween(btn, 0.12, { BackgroundColor3 = Library.Theme.Outline }) end))
	track(btn.MouseLeave:Connect(function() tween(btn, 0.12, { BackgroundColor3 = Library.Theme.Element }) end))
	track(btn.MouseButton1Click:Connect(function() fire(o.Callback) end))
end

function Section:AddToggle(o)
	local flag = o.Flag or o.Name
	local obj = { Value = o.Default == true }
	local row = self:_row(32)
	local lbl = text(row, o.Name, 14)
	lbl.Size = UDim2.new(1, -56, 1, 0)

	local switch = make("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(38, 18),
		BackgroundColor3 = Library.Theme.Element,
		Text = "",
		AutoButtonColor = false,
	}, row)
	round(switch, 9)
	outline(switch)
	local knob = make("Frame", {
		Size = UDim2.fromOffset(12, 12),
		Position = UDim2.new(0, 3, 0.5, -6),
		BackgroundColor3 = Library.Theme.SubText,
	}, switch)
	round(knob, 6)

	function obj:Set(value, silent)
		self.Value = value and true or false
		Library.Flags[flag] = self.Value
		tween(switch, 0.12, { BackgroundColor3 = self.Value and Library.Theme.Accent or Library.Theme.Element })
		tween(knob, 0.12, {
			Position = self.Value and UDim2.new(1, -15, 0.5, -6) or UDim2.new(0, 3, 0.5, -6),
			BackgroundColor3 = self.Value and Color3.new(1, 1, 1) or Library.Theme.SubText,
		})
		if not silent then
			fire(o.Callback, self.Value)
		end
	end

	track(switch.MouseButton1Click:Connect(function() obj:Set(not obj.Value) end))
	obj:Set(obj.Value, true)
	return obj
end

function Section:AddSlider(o)
	local flag = o.Flag or o.Name
	local inc = o.Increment or 1
	local suffix = o.Suffix or ""
	local obj = { Value = o.Default or o.Min }
	local row = self:_row(40)

	local lbl = text(row, o.Name, 13)
	lbl.Size = UDim2.new(1, -70, 0, 18)
	local valueLabel = text(row, "", 12, Library.Theme.SubText, Enum.TextXAlignment.Right)
	valueLabel.AnchorPoint = Vector2.new(1, 0)
	valueLabel.Position = UDim2.new(1, 0, 0, 0)
	valueLabel.Size = UDim2.new(0, 70, 0, 18)

	local bar = make("TextButton", {
		Position = UDim2.new(0, 0, 0, 25),
		Size = UDim2.new(1, 0, 0, 8),
		BackgroundColor3 = Library.Theme.Element,
		Text = "",
		AutoButtonColor = false,
	}, row)
	round(bar, 4)
	local fill = make("Frame", { Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = Library.Theme.Accent, BorderSizePixel = 0 }, bar)
	round(fill, 4)

	function obj:Set(value, silent)
		value = math.clamp(value, o.Min, o.Max)
		value = math.floor(value / inc + 0.5) * inc
		value = tonumber(string.format("%.4f", value))
		self.Value = value
		Library.Flags[flag] = value
		fill.Size = UDim2.new((value - o.Min) / (o.Max - o.Min), 0, 1, 0)
		valueLabel.Text = tostring(value) .. suffix
		if not silent then
			fire(o.Callback, value)
		end
	end

	local section = self
	local dragging = false
	local function fromX(x)
		local alpha = math.clamp((x - bar.AbsolutePosition.X) / math.max(bar.AbsoluteSize.X, 1), 0, 1)
		obj:Set(o.Min + (o.Max - o.Min) * alpha)
	end
	track(bar.InputBegan:Connect(function(input)
		if isPress(input) then
			dragging = true
			if section.Page then
				section.Page.ScrollingEnabled = false -- stop the page scrolling while a finger drags the slider
			end
			fromX(input.Position.X)
		end
	end))
	track(UIS.InputChanged:Connect(function(input)
		if dragging and isMove(input) then
			fromX(input.Position.X)
		end
	end))
	track(UIS.InputEnded:Connect(function(input)
		if isPress(input) and dragging then
			dragging = false
			if section.Page then
				section.Page.ScrollingEnabled = true
			end
		end
	end))

	obj:Set(obj.Value, true)
	return obj
end

function Section:AddDropdown(o)
	local flag = o.Flag or o.Name
	local obj = { Value = o.Default or o.Options[1] }

	local holder = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y }, self.Body)
	list(holder, 3)

	local header = make("TextButton", {
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundColor3 = Library.Theme.Element,
		AutoButtonColor = false,
		Text = "",
	}, holder)
	round(header, 5)
	outline(header)
	local nameLabel = text(header, o.Name, 13)
	nameLabel.Position = UDim2.new(0, 8, 0, 0)
	nameLabel.Size = UDim2.new(0.5, -8, 1, 0)
	local valueLabel = text(header, "", 12, Library.Theme.Accent, Enum.TextXAlignment.Right)
	valueLabel.Position = UDim2.new(0.5, 0, 0, 0)
	valueLabel.Size = UDim2.new(0.5, -8, 1, 0)

	local options = make("Frame", {
		BackgroundColor3 = Library.Theme.Element,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Visible = false,
	}, holder)
	round(options, 5)
	list(options, 0)

	function obj:Set(value, silent)
		self.Value = value
		Library.Flags[flag] = value
		valueLabel.Text = tostring(value)
		if not silent then
			fire(o.Callback, value)
		end
	end

	for _, option in ipairs(o.Options) do
		local btn = make("TextButton", {
			Size = UDim2.new(1, 0, 0, 32),
			BackgroundTransparency = 1,
			Text = tostring(option),
			TextSize = 12,
			Font = Enum.Font.Gotham,
			TextColor3 = Library.Theme.SubText,
		}, options)
		track(btn.MouseButton1Click:Connect(function()
			obj:Set(option)
			options.Visible = false
		end))
	end
	track(header.MouseButton1Click:Connect(function() options.Visible = not options.Visible end))

	obj:Set(obj.Value, true)
	return obj
end

function Section:AddKeybind(o)
	local flag = o.Flag or o.Name
	local obj = { Value = o.Default } -- Enum.KeyCode, Enum.UserInputType.MouseButton1..3, or nil
	local row = self:_row(26)
	local lbl = text(row, o.Name, 13)
	lbl.Size = UDim2.new(1, -90, 1, 0)

	local btn = make("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(84, 22),
		BackgroundColor3 = Library.Theme.Element,
		AutoButtonColor = false,
		TextSize = 12,
		Font = Enum.Font.GothamMedium,
		TextColor3 = Library.Theme.Accent,
		Text = "",
	}, row)
	round(btn, 5)
	outline(btn)

	local listening = false
	local function render()
		btn.Text = listening and "..." or (obj.Value and obj.Value.Name or "None")
	end

	function obj:Set(value)
		self.Value = value
		Library.Flags[flag] = value
		render()
	end

	function obj:IsDown()
		local v = self.Value
		if not v then
			return false
		end
		if v.EnumType == Enum.KeyCode then
			return UIS:IsKeyDown(v)
		end
		return UIS:IsMouseButtonPressed(v)
	end

	track(btn.MouseButton1Click:Connect(function()
		listening = true
		render()
	end))
	track(UIS.InputBegan:Connect(function(input)
		if not listening then
			return
		end
		local picked
		if input.UserInputType == Enum.UserInputType.Keyboard then
			picked = input.KeyCode ~= Enum.KeyCode.Escape and input.KeyCode or false
		elseif input.UserInputType == Enum.UserInputType.MouseButton2 or input.UserInputType == Enum.UserInputType.MouseButton3 then
			picked = input.UserInputType
		end
		if picked ~= nil then
			listening = false
			obj:Set(picked or nil)
		end
	end))

	obj:Set(obj.Value)
	return obj
end

local PALETTE = {
	Color3.fromRGB(255, 130, 200), Color3.fromRGB(255, 80, 80), Color3.fromRGB(255, 170, 60),
	Color3.fromRGB(255, 235, 90), Color3.fromRGB(100, 235, 120), Color3.fromRGB(80, 220, 220),
	Color3.fromRGB(90, 150, 255), Color3.fromRGB(170, 110, 255), Color3.fromRGB(255, 255, 255),
}

function Section:AddColor(o)
	local flag = o.Flag or o.Name
	local obj = { Value = o.Default or PALETTE[1] }

	local holder = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y }, self.Body)
	list(holder, 4)

	local row = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 24) }, holder)
	local lbl = text(row, o.Name, 13)
	lbl.Size = UDim2.new(1, -40, 1, 0)
	local swatch = make("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(34, 18),
		Text = "",
		AutoButtonColor = false,
	}, row)
	round(swatch, 5)
	outline(swatch)

	local palette = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 22), Visible = false }, holder)
	make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 5) }, palette)

	function obj:Set(value, silent)
		self.Value = value
		Library.Flags[flag] = value
		swatch.BackgroundColor3 = value
		if not silent then
			fire(o.Callback, value)
		end
	end

	for _, color in ipairs(PALETTE) do
		local chip = make("TextButton", { Size = UDim2.fromOffset(22, 22), BackgroundColor3 = color, Text = "", AutoButtonColor = false }, palette)
		round(chip, 5)
		track(chip.MouseButton1Click:Connect(function()
			obj:Set(color)
			palette.Visible = false
		end))
	end
	track(swatch.MouseButton1Click:Connect(function() palette.Visible = not palette.Visible end))

	obj:Set(obj.Value, true)
	return obj
end

----------------------------------------------------------------------
-- Tab
----------------------------------------------------------------------
local Tab = {}
Tab.__index = Tab

function Tab:AddSection(name)
	local frame = make("Frame", { BackgroundColor3 = Library.Theme.Panel, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y }, self.Page)
	round(frame, 7)
	outline(frame)
	pad(frame, 8)
	list(frame, 6)

	local title = text(frame, string.upper(name), 11, Library.Theme.Accent)
	title.Size = UDim2.new(1, 0, 0, 14)
	title.Font = Enum.Font.GothamBold

	local body = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 1 }, frame)
	list(body, 6)

	return setmetatable({ Body = body, Page = self.Page }, Section)
end

----------------------------------------------------------------------
-- Window
----------------------------------------------------------------------
function Library:OnUnload(callback)
	table.insert(unloadCallbacks, callback)
end

function Library:Unload()
	self.Alive = false
	for _, callback in ipairs(unloadCallbacks) do
		fire(callback)
	end
	for _, conn in ipairs(connections) do
		conn:Disconnect()
	end
	table.clear(connections)
	if self.Gui then
		self.Gui:Destroy()
		self.Gui = nil
	end
end

function Library:Notify(message, seconds)
	if not self.Gui or not self._toasts then
		return
	end
	local toast = make("TextLabel", {
		Size = UDim2.fromOffset(240, 30),
		BackgroundColor3 = self.Theme.Panel,
		Text = message,
		TextSize = 13,
		Font = Enum.Font.GothamMedium,
		TextColor3 = self.Theme.Text,
		BackgroundTransparency = 1,
		TextTransparency = 1,
	}, self._toasts)
	round(toast, 6)
	local stroke = make("UIStroke", { Color = self.Theme.Accent, Thickness = 1, Transparency = 1 }, toast)
	tween(toast, 0.2, { BackgroundTransparency = 0, TextTransparency = 0 })
	tween(stroke, 0.2, { Transparency = 0 })
	task.delay(seconds or 3, function()
		if toast.Parent then
			tween(toast, 0.25, { BackgroundTransparency = 1, TextTransparency = 1 })
			tween(stroke, 0.25, { Transparency = 1 })
			task.wait(0.3)
			toast:Destroy()
		end
	end)
end

-- On-screen hold button for touch devices. Returns { IsDown(), SetVisible(bool) }.
function Library:AddHoldButton(o)
	local btn = make("TextButton", {
		Position = o.Position or UDim2.new(1, -96, 0.5, -34),
		Size = UDim2.fromOffset(68, 68),
		BackgroundColor3 = self.Theme.Panel,
		BackgroundTransparency = 0.15,
		Text = o.Text or "HOLD",
		TextSize = 14,
		Font = Enum.Font.GothamBold,
		TextColor3 = self.Theme.Text,
		AutoButtonColor = false,
		ZIndex = 5,
		Visible = false,
	}, self.Gui)
	round(btn, 34)
	make("UIStroke", { Color = self.Theme.Accent, Thickness = 2 }, btn)

	local held = false
	track(btn.InputBegan:Connect(function(input)
		if isPress(input) then
			held = true
			tween(btn, 0.08, { BackgroundColor3 = self.Theme.Accent })
		end
	end))
	track(UIS.InputEnded:Connect(function(input)
		if held and isPress(input) then
			held = false
			tween(btn, 0.12, { BackgroundColor3 = self.Theme.Panel })
		end
	end))

	return {
		IsDown = function() return held end,
		SetVisible = function(_, visible)
			btn.Visible = visible
			if not visible then
				held = false
			end
		end,
	}
end

function Library:CreateWindow(o)
	local theme = self.Theme
	local gui = make("ScreenGui", {
		Name = o.Name or "WrenchUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	}, guiParent())
	self.Gui = gui

	local toasts = make("Frame", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -12, 1, -12),
		Size = UDim2.fromOffset(240, 300),
		BackgroundTransparency = 1,
	}, gui)
	make("UIListLayout", { VerticalAlignment = Enum.VerticalAlignment.Bottom, Padding = UDim.new(0, 6) }, toasts)
	self._toasts = toasts

	local cam = workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(800, 400)
	local main = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = o.Size or UDim2.fromOffset(math.min(520, vp.X - 24), math.min(340, vp.Y - 24)),
		BackgroundColor3 = theme.Background,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, gui)
	round(main, 9)
	outline(main)

	local top = make("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundColor3 = theme.Panel, BorderSizePixel = 0 }, main)
	local title = text(top, o.Title or "Wrench", 14, theme.Text)
	title.Font = Enum.Font.GothamBold
	title.Position = UDim2.new(0, 12, 0, 0)
	title.Size = UDim2.new(1, -24, 1, 0)
	make("Frame", { Position = UDim2.new(0, 0, 1, -2), Size = UDim2.new(1, 0, 0, 2), BackgroundColor3 = theme.Accent, BorderSizePixel = 0 }, top)

	local tabBar = make("Frame", { Position = UDim2.new(0, 0, 0, 34), Size = UDim2.new(0, 120, 1, -34), BackgroundColor3 = theme.Panel, BorderSizePixel = 0 }, main)
	pad(tabBar, 8)
	list(tabBar, 4)

	local pages = make("Frame", { Position = UDim2.new(0, 120, 0, 34), Size = UDim2.new(1, -120, 1, -34), BackgroundTransparency = 1 }, main)

	-- dragging
	local dragging, dragStart, startPos = false, nil, nil
	track(top.InputBegan:Connect(function(input)
		if isPress(input) then
			dragging, dragStart, startPos = true, input.Position, main.Position
		end
	end))
	track(UIS.InputChanged:Connect(function(input)
		if dragging and isMove(input) then
			local d = input.Position - dragStart
			main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
		end
	end))
	track(UIS.InputEnded:Connect(function(input)
		if isPress(input) then
			dragging = false
		end
	end))

	-- show / hide via keyboard too, harmless on mobile where there's no keyboard
	local toggleKey = o.ToggleKey or Enum.KeyCode.RightShift
	track(UIS.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == toggleKey then
			main.Visible = not main.Visible
		end
	end))

	-- floating bubble: tap toggles the menu, drag moves it (the real way to open it on mobile)
	local fab = make("TextButton", {
		Position = UDim2.new(0, 10, 0.5, -22),
		Size = UDim2.fromOffset(44, 44),
		BackgroundColor3 = theme.Accent,
		Text = "W",
		TextSize = 18,
		Font = Enum.Font.GothamBold,
		TextColor3 = Color3.new(1, 1, 1),
		AutoButtonColor = false,
		ZIndex = 10,
	}, gui)
	round(fab, 22)
	local fabDown, fabStart, fabPos, fabMoved = false, nil, nil, false
	track(fab.InputBegan:Connect(function(input)
		if isPress(input) then
			fabDown, fabStart, fabPos, fabMoved = true, input.Position, fab.Position, false
		end
	end))
	track(UIS.InputChanged:Connect(function(input)
		if fabDown and isMove(input) then
			local d = input.Position - fabStart
			if d.Magnitude > 8 then
				fabMoved = true
			end
			if fabMoved then
				fab.Position = UDim2.new(fabPos.X.Scale, fabPos.X.Offset + d.X, fabPos.Y.Scale, fabPos.Y.Offset + d.Y)
			end
		end
	end))
	track(UIS.InputEnded:Connect(function(input)
		if fabDown and isPress(input) then
			fabDown = false
			if not fabMoved then
				main.Visible = not main.Visible
			end
		end
	end))

	local window = { Tabs = {}, _selected = nil }

	function window:AddTab(name)
		local button = make("TextButton", {
			Size = UDim2.new(1, 0, 0, 34),
			BackgroundColor3 = theme.Element,
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Text = name,
			TextSize = 13,
			Font = Enum.Font.GothamMedium,
			TextColor3 = theme.SubText,
		}, tabBar)
		round(button, 5)

		local page = make("ScrollingFrame", {
			Size = UDim2.new(1, 0, 1, 0),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 3,
			ScrollBarImageColor3 = theme.Accent,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			Visible = false,
		}, pages)
		pad(page, 10)
		list(page, 8)

		local tab = setmetatable({ Page = page, Button = button }, Tab)
		table.insert(self.Tabs, tab)

		local function select()
			for _, t in ipairs(window.Tabs) do
				t.Page.Visible = false
				tween(t.Button, 0.12, { BackgroundTransparency = 1, TextColor3 = theme.SubText })
			end
			page.Visible = true
			tween(button, 0.12, { BackgroundTransparency = 0, TextColor3 = theme.Accent })
		end
		track(button.MouseButton1Click:Connect(select))
		if #self.Tabs == 1 then
			select()
		end
		return tab
	end

	return window
end

----------------------------------------------------------------------
-- Criminality script
----------------------------------------------------------------------
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local GuiService = game:GetService("GuiService")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera
local Mouse = LocalPlayer:GetMouse()

-- Game-specific values. nil = UNSET (not a real value).
local Game = {
	PlaceId = nil, -- UNSET: paste the Criminality PlaceId here if you want a mismatch warning
}

-- Untuned constant: silent aim redirects only calls whose ray origin is this close to the camera or local root.
local ORIGIN_RADIUS = 25

-- Bounty value location: UNCONFIRMED for Criminality. These are guesses from common Roblox
-- conventions (a leaderstats NumberValue or a player Attribute named "Bounty"/"Wanted"), tried
-- in order. If none of them ever fires, bounty ESP stays gated and tells you so — see
-- getBounty() below for the one-line fix once you find the real name in the explorer.
local BountyPaths = {
	{ kind = "attribute", name = "Bounty" },
	{ kind = "attribute", name = "Wanted" },
	{ kind = "leaderstat", name = "Bounty" },
	{ kind = "leaderstat", name = "Wanted" },
}

local hasHooks = typeof(hookmetamethod) == "function"
	and typeof(newcclosure) == "function"
	and typeof(checkcaller) == "function"
	and typeof(getnamecallmethod) == "function"

local function new(class, props, parent)
	local inst = Instance.new(class)
	for k, v in pairs(props) do
		inst[k] = v
	end
	inst.Parent = parent
	return inst
end

----------------------------------------------------------------------
-- UI
----------------------------------------------------------------------
local window = Library:CreateWindow({ Name = "WrenchCrim", Title = "Wrench  |  Criminality" })
local combat = window:AddTab("Combat")
local visuals = window:AddTab("Visuals")
local settings = window:AddTab("Settings")

local PARTS = { "Head", "UpperTorso", "Torso", "HumanoidRootPart" }

local aim = combat:AddSection("Aimbot")
aim:AddToggle({ Name = "Enabled", Flag = "AimEnabled", Default = false })
aim:AddDropdown({ Name = "Activation", Flag = "AimMode", Options = { "Hold button", "Always on" }, Default = "Hold button" })
aim:AddDropdown({ Name = "Aim origin", Flag = "AimOrigin", Options = { "Screen center", "Last touch" }, Default = "Screen center" })
aim:AddDropdown({ Name = "Target part", Flag = "AimPart", Options = PARTS, Default = "Head" })
aim:AddSlider({ Name = "FOV radius", Flag = "AimFOV", Min = 10, Max = 600, Default = 120, Suffix = " px" })
aim:AddSlider({ Name = "Smoothing", Flag = "AimSmoothing", Min = 0, Max = 95, Default = 60, Suffix = "%" })
aim:AddSlider({ Name = "Prediction", Flag = "AimPrediction", Min = 0, Max = 0.3, Default = 0, Increment = 0.01, Suffix = " s" })
aim:AddSlider({ Name = "Max distance", Flag = "AimMaxDist", Min = 50, Max = 2000, Default = 600, Suffix = " st" })
aim:AddToggle({ Name = "Team check", Flag = "AimTeam", Default = false })
aim:AddToggle({ Name = "Wall check", Flag = "AimWall", Default = true })
aim:AddToggle({ Name = "Draw FOV circle", Flag = "AimShowFOV", Default = true })
aim:AddColor({ Name = "FOV color", Flag = "AimFOVColor", Default = Color3.fromRGB(255, 130, 200) })

local silent = combat:AddSection("Silent aim")
silent:AddLabel(hasHooks and "Hooks: available" or "Hooks: executor lacks hookmetamethod/newcclosure/checkcaller")
silent:AddToggle({ Name = "Enabled", Flag = "SilentEnabled", Default = false })
silent:AddToggle({ Name = "Redirect Mouse.Hit / Target", Flag = "SilentMouse", Default = true })
silent:AddToggle({ Name = "Redirect Raycast / FindPartOnRay", Flag = "SilentRaycast", Default = true })
silent:AddDropdown({ Name = "Target part", Flag = "SilentPart", Options = PARTS, Default = "Head" })
silent:AddSlider({ Name = "FOV radius", Flag = "SilentFOV", Min = 10, Max = 800, Default = 200, Suffix = " px" })
silent:AddSlider({ Name = "Hit chance", Flag = "SilentHitChance", Min = 1, Max = 100, Default = 100, Suffix = "%" })
silent:AddSlider({ Name = "Prediction", Flag = "SilentPrediction", Min = 0, Max = 0.3, Default = 0, Increment = 0.01, Suffix = " s" })
silent:AddSlider({ Name = "Max distance", Flag = "SilentMaxDist", Min = 50, Max = 2000, Default = 600, Suffix = " st" })
silent:AddToggle({ Name = "Team check", Flag = "SilentTeam", Default = false })
silent:AddToggle({ Name = "Wall check", Flag = "SilentWall", Default = true })
silent:AddToggle({ Name = "Draw FOV circle", Flag = "SilentShowFOV", Default = false })
silent:AddColor({ Name = "FOV color", Flag = "SilentFOVColor", Default = Color3.fromRGB(170, 110, 255) })

local esp = visuals:AddSection("ESP")
esp:AddToggle({ Name = "Enabled", Flag = "EspEnabled", Default = false })
esp:AddDropdown({ Name = "Box style", Flag = "EspBoxStyle", Options = { "Corner", "Full", "Off" }, Default = "Corner" })
esp:AddToggle({ Name = "Skeleton", Flag = "EspSkeleton", Default = false })
esp:AddToggle({ Name = "Name", Flag = "EspName", Default = true })
esp:AddToggle({ Name = "Weapon", Flag = "EspWeapon", Default = true })
esp:AddToggle({ Name = "Health bar", Flag = "EspHealth", Default = true })
esp:AddToggle({ Name = "Health text", Flag = "EspHealthText", Default = false })
esp:AddToggle({ Name = "Distance", Flag = "EspDistance", Default = true })
esp:AddToggle({ Name = "Tracers", Flag = "EspTracer", Default = false })
esp:AddToggle({ Name = "Off-screen arrows", Flag = "EspArrows", Default = true })
esp:AddSlider({ Name = "Max distance", Flag = "EspMaxDist", Min = 100, Max = 3000, Default = 1500, Suffix = " st" })
esp:AddColor({ Name = "ESP color", Flag = "EspColor", Default = Color3.fromRGB(100, 215, 255) })
esp:AddColor({ Name = "Low health color", Flag = "EspLowColor", Default = Color3.fromRGB(255, 80, 90) })

local bounty = visuals:AddSection("Bounty ESP")
bounty:AddLabel("Bounty source is guessed (Attribute/leaderstat \"Bounty\" or \"Wanted\") — see chat if it never lights up")
bounty:AddToggle({ Name = "Enabled", Flag = "BountyEnabled", Default = true })
bounty:AddToggle({ Name = "Only show bountied players", Flag = "BountyOnly", Default = false })
bounty:AddSlider({ Name = "Min bounty to flag", Flag = "BountyMin", Min = 0, Max = 10000, Default = 1, Suffix = "" })
bounty:AddToggle({ Name = "Pulse glow", Flag = "BountyPulse", Default = true })
bounty:AddColor({ Name = "Bounty color", Flag = "BountyColor", Default = Color3.fromRGB(255, 205, 60) })

local chams = visuals:AddSection("Chams")
chams:AddToggle({ Name = "Enabled", Flag = "ChamsEnabled", Default = false })
chams:AddSlider({ Name = "Fill transparency", Flag = "ChamsFill", Min = 0, Max = 1, Default = 0.6, Increment = 0.05 })
chams:AddColor({ Name = "Fill color", Flag = "ChamsFillColor", Default = Color3.fromRGB(255, 130, 200) })
chams:AddColor({ Name = "Outline color", Flag = "ChamsOutlineColor", Default = Color3.fromRGB(255, 255, 255) })

local radar = visuals:AddSection("Radar")
radar:AddToggle({ Name = "Enabled", Flag = "RadarEnabled", Default = false })
radar:AddSlider({ Name = "Range", Flag = "RadarRange", Min = 100, Max = 3000, Default = 1000, Suffix = " st" })
radar:AddSlider({ Name = "Size", Flag = "RadarSize", Min = 100, Max = 260, Default = 160, Suffix = " px" })

local menu = settings:AddSection("Menu")
menu:AddLabel("Tap the W bubble to open / close. Drag it to move.")
menu:AddButton({ Name = "Unload", Callback = function() Library:Unload() end })

local aimHold = Library:AddHoldButton({ Text = "AIM", Position = UDim2.new(1, -96, 0.5, -34) })

if Game.PlaceId and game.PlaceId ~= Game.PlaceId then
	Library:Notify("PlaceId differs from Game.PlaceId", 5)
end

local F = Library.Flags

----------------------------------------------------------------------
-- Aim origin (touch: screen center by default, or the last touch)
----------------------------------------------------------------------
local lastTouch = nil
local touchConns = {}
local function rememberTouch(touch, processed)
	if not processed then
		local inset = GuiService:GetGuiInset() -- touch positions exclude the inset, viewport coordinates include it
		lastTouch = Vector2.new(touch.Position.X + inset.X, touch.Position.Y + inset.Y)
	end
end
table.insert(touchConns, UIS.TouchStarted:Connect(rememberTouch))
table.insert(touchConns, UIS.TouchMoved:Connect(rememberTouch))

local function aimOrigin()
	if F.AimOrigin == "Last touch" and lastTouch then
		return lastTouch
	end
	return Camera.ViewportSize / 2
end

----------------------------------------------------------------------
-- Targeting
----------------------------------------------------------------------
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude

local function aliveHumanoid(char)
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum and hum.Health > 0 then
		return hum
	end
	return nil
end

local function isVisible(part, char)
	rayParams.FilterDescendantsInstances = { LocalPlayer.Character, char, Camera }
	local origin = Camera.CFrame.Position
	return workspace:Raycast(origin, part.Position - origin, rayParams) == nil
end

-- cfg: { Part, FOV, Team, Wall, MaxDist }
local function pickTarget(cfg, origin)
	local camPos = Camera.CFrame.Position
	local bestPart, bestScore

	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer then
			local char = plr.Character
			if aliveHumanoid(char) and not (cfg.Team and plr.Team ~= nil and plr.Team == LocalPlayer.Team) then
				local part = char:FindFirstChild(cfg.Part) or char:FindFirstChild("HumanoidRootPart")
				if part then
					local screen, onScreen = Camera:WorldToViewportPoint(part.Position)
					if onScreen and screen.Z > 0 and (part.Position - camPos).Magnitude <= cfg.MaxDist then
						local d = (Vector2.new(screen.X, screen.Y) - origin).Magnitude
						if d <= cfg.FOV and (not bestScore or d < bestScore) and (not cfg.Wall or isVisible(part, char)) then
							bestPart, bestScore = part, d
						end
					end
				end
			end
		end
	end
	return bestPart
end

local function predicted(part, seconds)
	local v = part.AssemblyLinearVelocity
	if v.Magnitude ~= v.Magnitude then -- NaN guard
		v = Vector3.zero
	end
	return part.Position + v * seconds
end

local function cfgFor(prefix)
	return {
		Part = F[prefix .. "Part"],
		FOV = F[prefix .. "FOV"],
		Team = F[prefix .. "Team"],
		Wall = F[prefix .. "Wall"],
		MaxDist = F[prefix .. "MaxDist"],
	}
end

local State = { Silent = nil } -- { part, pos } computed per frame, read by the hooks

----------------------------------------------------------------------
-- Silent aim hooks
----------------------------------------------------------------------
local function nearLocal(origin)
	if (Camera.CFrame.Position - origin).Magnitude <= ORIGIN_RADIUS then
		return true
	end
	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	return root ~= nil and (root.Position - origin).Magnitude <= ORIGIN_RADIUS
end

local function rollHit()
	return math.random(1, 100) <= (F.SilentHitChance or 100)
end

local hooksInstalled = false
if hasHooks then
	local ok, err = pcall(function()
		local oldIndex
		oldIndex = hookmetamethod(game, "__index", newcclosure(function(self, key)
			local s = State.Silent
			if s and Library.Alive and F.SilentMouse and self == Mouse and not checkcaller() and rollHit() then
				if key == "Hit" then
					return CFrame.new(s.pos)
				elseif key == "Target" then
					return s.part
				end
			end
			return oldIndex(self, key)
		end))

		local oldNamecall
		oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
			local method = getnamecallmethod()
			local s = State.Silent
			if s and Library.Alive and F.SilentRaycast and self == workspace and not checkcaller() and rollHit() then
				if method == "Raycast" then
					local args = table.pack(...)
					local origin, dir = args[1], args[2]
					if typeof(origin) == "Vector3" and typeof(dir) == "Vector3" and nearLocal(origin) then
						local toTarget = s.pos - origin
						if toTarget.Magnitude > 0 then
							args[2] = toTarget.Unit * dir.Magnitude
							return oldNamecall(self, table.unpack(args, 1, args.n))
						end
					end
				elseif method == "FindPartOnRay" or method == "FindPartOnRayWithIgnoreList" or method == "FindPartOnRayWithWhitelist" then
					local args = table.pack(...)
					local ray = args[1]
					if typeof(ray) == "Ray" and nearLocal(ray.Origin) then
						local toTarget = s.pos - ray.Origin
						if toTarget.Magnitude > 0 then
							args[1] = Ray.new(ray.Origin, toTarget.Unit * ray.Direction.Magnitude)
							return oldNamecall(self, table.unpack(args, 1, args.n))
						end
					end
				end
			end
			return oldNamecall(self, ...)
		end))
	end)
	hooksInstalled = ok
	if not ok then
		Library:Notify("Hook install failed: " .. tostring(err), 6)
	end
end

----------------------------------------------------------------------
-- Bounty resolver — UNCONFIRMED path, see BountyPaths above.
----------------------------------------------------------------------
local bountyFoundPath = nil -- caches whichever BountyPaths entry actually returns a number, once

local function getBounty(plr)
	if bountyFoundPath then
		local p = bountyFoundPath
		if p.kind == "attribute" then
			local v = plr:GetAttribute(p.name)
			if typeof(v) == "number" then
				return v
			end
		else
			local ls = plr:FindFirstChild("leaderstats")
			local stat = ls and ls:FindFirstChild(p.name)
			if stat and typeof(stat.Value) == "number" then
				return stat.Value
			end
		end
		return nil -- cached path stopped matching (e.g. bounty cleared); don't fall through to re-guessing every frame
	end

	for _, p in ipairs(BountyPaths) do
		if p.kind == "attribute" then
			local v = plr:GetAttribute(p.name)
			if typeof(v) == "number" then
				bountyFoundPath = p
				Library:Notify("Bounty source found: Attribute \"" .. p.name .. "\"", 4)
				return v
			end
		else
			local ls = plr:FindFirstChild("leaderstats")
			local stat = ls and ls:FindFirstChild(p.name)
			if stat and typeof(stat.Value) == "number" then
				bountyFoundPath = p
				Library:Notify("Bounty source found: leaderstats." .. p.name, 4)
				return stat.Value
			end
		end
	end
	return nil
end

----------------------------------------------------------------------
-- Overlay (ESP + FOV circles + radar as GUI frames, no Drawing API)
-- Sits at ZIndex 0 so the menu (ZIndex 1) renders above it.
----------------------------------------------------------------------
local overlay = new("Frame", {
	Name = "Overlay",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 0,
	Active = false,
}, Library.Gui)

local function makeCircle(thickness)
	local frame = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Visible = false,
	}, overlay)
	new("UICorner", { CornerRadius = UDim.new(1, 0) }, frame)
	local stroke = new("UIStroke", { Thickness = thickness }, frame)
	return frame, stroke
end

local aimCircle, aimStroke = makeCircle(1.5)
local silentCircle, silentStroke = makeCircle(1.5)

local function setCircle(frame, stroke, visible, center, radius, color)
	frame.Visible = visible
	if visible then
		frame.Position = UDim2.fromOffset(center.X, center.Y)
		frame.Size = UDim2.fromOffset(radius * 2, radius * 2)
		stroke.Color = color
	end
end

local BLACK = Color3.new(0, 0, 0)
local WHITE = Color3.new(1, 1, 1)
local espEntries = {}

local function outlineFrame(parent, thickness, color, z)
	local frame = new("Frame", { BackgroundTransparency = 1, BorderSizePixel = 0, ZIndex = z or 1 }, parent)
	local stroke = new("UIStroke", { Thickness = thickness, Color = color or BLACK }, frame)
	return frame, stroke
end

local function solidFrame(parent, color, z)
	return new("Frame", { BackgroundColor3 = color, BorderSizePixel = 0, ZIndex = z or 1 }, parent)
end

local function corner(parent, size)
	local f = new("Frame", { BackgroundTransparency = 1, BorderSizePixel = 0, Size = UDim2.fromOffset(size, size) }, parent)
	new("UIStroke", { Thickness = 2, Color = WHITE }, f)
	return f
end

local function label(parent, size, bold)
	return new("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(220, size + 2),
		TextSize = size,
		Font = bold and Enum.Font.GothamBold or Enum.Font.GothamMedium,
		TextStrokeTransparency = 0,
		TextColor3 = WHITE,
	}, parent)
end

-- Generic R15 skeleton as part-name pairs (bone-to-bone). Custom Criminality rigs or
-- cosmetic attachments may not match 1:1 — verify in game before trusting it at range.
local SKELETON_R15 = {
	{ "Head", "UpperTorso" }, { "UpperTorso", "LowerTorso" },
	{ "UpperTorso", "LeftUpperArm" }, { "LeftUpperArm", "LeftLowerArm" }, { "LeftLowerArm", "LeftHand" },
	{ "UpperTorso", "RightUpperArm" }, { "RightUpperArm", "RightLowerArm" }, { "RightLowerArm", "RightHand" },
	{ "LowerTorso", "LeftUpperLeg" }, { "LeftUpperLeg", "LeftLowerLeg" }, { "LeftLowerLeg", "LeftFoot" },
	{ "LowerTorso", "RightUpperLeg" }, { "RightUpperLeg", "RightLowerLeg" }, { "RightLowerLeg", "RightFoot" },
}
local SKELETON_R6 = {
	{ "Head", "Torso" }, { "Torso", "Left Arm" }, { "Torso", "Right Arm" },
	{ "Torso", "Left Leg" }, { "Torso", "Right Leg" },
}

local function makeEsp(plr)
	if espEntries[plr] or plr == LocalPlayer then
		return
	end
	local container = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = false }, overlay)
	local e = { Container = container, SkeletonLines = {} }

	e.BountyGlow = outlineFrame(container, 4, nil, 1)
	e.BoxOutline = outlineFrame(container, 3, nil, 2)
	e.Box, e.BoxStroke = outlineFrame(container, 1, WHITE, 2)

	e.TL = corner(container, 10)
	e.TR = corner(container, 10)
	e.BL = corner(container, 10)
	e.BR = corner(container, 10)

	e.BountyTag = label(container, 13, true)
	e.BountyTag.AnchorPoint = Vector2.new(0.5, 1)
	e.BountyTag.TextColor3 = Color3.fromRGB(255, 205, 60)

	e.Name = label(container, 13)
	e.Name.AnchorPoint = Vector2.new(0.5, 1)
	e.Weapon = label(container, 11)
	e.Weapon.AnchorPoint = Vector2.new(0.5, 1)
	e.Weapon.TextColor3 = Color3.fromRGB(210, 210, 220)
	e.Dist = label(container, 12)
	e.Dist.AnchorPoint = Vector2.new(0.5, 0)
	e.HealthText = label(container, 11)
	e.HealthText.AnchorPoint = Vector2.new(0, 0.5)

	e.HealthBack = solidFrame(container, BLACK, 2)
	e.Health = solidFrame(container, Color3.fromRGB(80, 255, 100), 3)
	e.Health.AnchorPoint = Vector2.new(0, 1)
	e.Tracer = solidFrame(container, WHITE, 1)
	e.Tracer.AnchorPoint = Vector2.new(0.5, 0.5)

	e.Arrow = new("ImageLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(20, 20),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Image = "rbxasset://textures/ui/common/midRight.png", -- stock Roblox triangle asset, tint-able
		Visible = false,
	}, overlay)

	-- Roblox caps concurrent Highlights (~31)
	e.Highlight = new("Highlight", { DepthMode = Enum.HighlightDepthMode.AlwaysOnTop, Enabled = false }, Library.Gui)

	espEntries[plr] = e
end

local function removeEsp(plr)
	local e = espEntries[plr]
	if e then
		e.Container:Destroy()
		e.Highlight:Destroy()
		e.Arrow:Destroy()
		if e.RadarDot then
			e.RadarDot:Destroy()
		end
		espEntries[plr] = nil
	end
end

----------------------------------------------------------------------
-- Radar (2D top-down, forward-up — rotates with the camera's yaw)
----------------------------------------------------------------------
local radarFrame = new("Frame", {
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 12, 1, -12),
	BackgroundColor3 = Color3.fromRGB(16, 16, 22),
	BackgroundTransparency = 0.25,
	Visible = false,
}, Library.Gui)
new("UICorner", { CornerRadius = UDim.new(1, 0) }, radarFrame)
new("UIStroke", { Color = Color3.fromRGB(100, 215, 255), Thickness = 1 }, radarFrame)
local radarSelf = new("Frame", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Size = UDim2.fromOffset(6, 6),
	BackgroundColor3 = WHITE,
}, radarFrame)
new("UICorner", { CornerRadius = UDim.new(1, 0) }, radarSelf)

local function updateRadar()
	local size = F.RadarSize
	radarFrame.Visible = F.RadarEnabled
	if not F.RadarEnabled then
		return
	end
	radarFrame.Size = UDim2.fromOffset(size, size)
	radarSelf.Position = UDim2.fromOffset(size / 2, size / 2)

	local camCf = Camera.CFrame
	local range = F.RadarRange
	for plr, e in pairs(espEntries) do
		local char = plr.Character
		local hum = aliveHumanoid(char)
		local root = hum and char:FindFirstChild("HumanoidRootPart")
		if not e.RadarDot then
			e.RadarDot = new("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Size = UDim2.fromOffset(6, 6),
				BackgroundColor3 = F.EspColor,
			}, radarFrame)
			new("UICorner", { CornerRadius = UDim.new(1, 0) }, e.RadarDot)
		end
		if root then
			local rel = camCf:PointToObjectSpace(root.Position) -- X = right, Z = back
			local dist2d = Vector2.new(rel.X, rel.Z).Magnitude
			local bountyNow = F.BountyEnabled and getBounty(plr)
			if dist2d <= range then
				local alpha = (size / 2 - 4) / range
				e.RadarDot.Position = UDim2.fromOffset(size / 2 + rel.X * alpha, size / 2 + rel.Z * alpha)
				e.RadarDot.Visible = true
				e.RadarDot.BackgroundColor3 = (bountyNow and bountyNow >= F.BountyMin) and F.BountyColor or F.EspColor
			else
				e.RadarDot.Visible = false
			end
		else
			e.RadarDot.Visible = false
		end
	end
end

local function updateEsp(plr, e)
	local char = plr.Character
	local hum = aliveHumanoid(char)
	local root = hum and char:FindFirstChild("HumanoidRootPart")

	local bountyValue = F.BountyEnabled and getBounty(plr) or nil
	local hasBounty = bountyValue ~= nil and bountyValue >= F.BountyMin

	if not root then
		e.Container.Visible = false
		e.Highlight.Enabled = false
		e.Arrow.Visible = false
		return
	end

	local dist = (Camera.CFrame.Position - root.Position).Magnitude

	-- Chams
	local hl = e.Highlight
	hl.Enabled = F.ChamsEnabled and dist <= F.EspMaxDist
	if hl.Enabled then
		hl.Adornee = char
		hl.FillColor = hasBounty and F.BountyColor or F.ChamsFillColor
		hl.OutlineColor = F.ChamsOutlineColor
		hl.FillTransparency = F.ChamsFill
	end

	local showThisOne = (F.EspEnabled or (F.BountyEnabled and hasBounty)) and dist <= F.EspMaxDist
	if F.BountyOnly and F.BountyEnabled then
		showThisOne = hasBounty and dist <= F.EspMaxDist
	end

	if not showThisOne then
		e.Container.Visible = false
		e.Arrow.Visible = false
		return
	end

	local top = Camera:WorldToViewportPoint(root.Position + Vector3.new(0, 2.8, 0))
	local bottom = Camera:WorldToViewportPoint(root.Position - Vector3.new(0, 3.2, 0))
	local vp = Camera.ViewportSize
	local onScreen = top.Z > 0 and bottom.Z > 0 and top.X >= 0 and top.X <= vp.X and top.Y >= 0 and top.Y <= vp.Y

	-- off-screen arrow: points from screen center toward the target, clamped to a ring
	if F.EspArrows and not onScreen then
		local dir = root.Position - Camera.CFrame.Position
		local flatDir = Camera.CFrame:VectorToObjectSpace(dir)
		local screenDir = Vector2.new(flatDir.X, -flatDir.Y)
		if screenDir.Magnitude < 0.001 then
			screenDir = Vector2.new(0, -1)
		end
		screenDir = screenDir.Unit
		if flatDir.Z > 0 then -- behind camera: flip so the arrow still points the short way around
			screenDir = -screenDir
		end
		local center = vp / 2
		local ringRadius = math.min(vp.X, vp.Y) / 2 - 40
		e.Arrow.Position = UDim2.fromOffset(center.X + screenDir.X * ringRadius, center.Y + screenDir.Y * ringRadius)
		e.Arrow.Rotation = math.deg(math.atan2(screenDir.Y, screenDir.X)) + 90
		e.Arrow.ImageColor3 = hasBounty and F.BountyColor or F.EspColor
		e.Arrow.Visible = true
	else
		e.Arrow.Visible = false
	end

	if not onScreen then
		e.Container.Visible = false
		return
	end
	e.Container.Visible = true

	-- Box extents approximated from root position (default-avatar proportions, not measured per rig).
	local h = math.abs(bottom.Y - top.Y)
	local w = h * 0.55
	local x, y = top.X - w / 2, top.Y
	local healthFrac = math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
	local color = (healthFrac < 0.3) and F.EspLowColor or F.EspColor
	if hasBounty then
		color = F.BountyColor
	end

	local style = F.EspBoxStyle
	local showBox = F.EspEnabled and style ~= "Off"
	e.Box.Visible, e.BoxOutline.Visible = showBox and style == "Full", showBox and style == "Full"
	e.TL.Visible, e.TR.Visible, e.BL.Visible, e.BR.Visible = showBox and style == "Corner", showBox and style == "Corner", showBox and style == "Corner", showBox and style == "Corner"

	if showBox and style == "Full" then
		local pos, size = UDim2.fromOffset(x, y), UDim2.fromOffset(w, h)
		e.Box.Position, e.Box.Size, e.BoxStroke.Color = pos, size, color
		e.BoxOutline.Position, e.BoxOutline.Size = pos, size
	elseif showBox and style == "Corner" then
		local cs = math.clamp(w * 0.3, 6, 16)
		e.TL.Position, e.TL.Size = UDim2.fromOffset(x, y), UDim2.fromOffset(cs, cs)
		e.TR.Position, e.TR.Size = UDim2.fromOffset(x + w - cs, y), UDim2.fromOffset(cs, cs)
		e.BL.Position, e.BL.Size = UDim2.fromOffset(x, y + h - cs), UDim2.fromOffset(cs, cs)
		e.BR.Position, e.BR.Size = UDim2.fromOffset(x + w - cs, y + h - cs), UDim2.fromOffset(cs, cs)
		for _, c in ipairs({ e.TL, e.TR, e.BL, e.BR }) do
			local stroke = c:FindFirstChildOfClass("UIStroke")
			if stroke then
				stroke.Color = color
			end
		end
	end

	-- bounty glow ring around the box, independent of box style
	e.BountyGlow.Visible = F.BountyEnabled and hasBounty
	if e.BountyGlow.Visible then
		local pulse = F.BountyPulse and (0.6 + 0.4 * math.sin(os.clock() * 6)) or 1
		e.BountyGlow.Position = UDim2.fromOffset(x - 3, y - 3)
		e.BountyGlow.Size = UDim2.fromOffset(w + 6, h + 6)
		local stroke = e.BountyGlow:FindFirstChildOfClass("UIStroke")
		stroke.Color = F.BountyColor
		stroke.Transparency = 1 - pulse
	end

	e.BountyTag.Visible = F.BountyEnabled and hasBounty
	if e.BountyTag.Visible then
		e.BountyTag.Text = "\226\152\133 BOUNTY " .. tostring(bountyValue) -- "☆"
		e.BountyTag.Position = UDim2.fromOffset(top.X, y - 32)
	end

	e.Name.Visible = F.EspName
	if F.EspName then
		e.Name.Text, e.Name.TextColor3 = plr.DisplayName, color
		e.Name.Position = UDim2.fromOffset(top.X, y - 16)
	end

	local weaponName = nil
	if F.EspWeapon then
		local tool = char:FindFirstChildOfClass("Tool")
		weaponName = tool and tool.Name or "Unarmed"
	end
	e.Weapon.Visible = F.EspWeapon
	if F.EspWeapon then
		e.Weapon.Text, e.Weapon.TextColor3 = weaponName, Color3.fromRGB(210, 210, 220)
		e.Weapon.Position = UDim2.fromOffset(top.X, y - 2)
	end

	e.Dist.Visible = F.EspDistance
	if F.EspDistance then
		e.Dist.Text, e.Dist.TextColor3 = string.format("[%d]", dist), color
		e.Dist.Position = UDim2.fromOffset(top.X, y + h + 2)
	end

	e.HealthBack.Visible, e.Health.Visible = F.EspHealth, F.EspHealth
	if F.EspHealth then
		e.HealthBack.Position, e.HealthBack.Size = UDim2.fromOffset(x - 7, y - 1), UDim2.fromOffset(4, h + 2)
		e.Health.Position, e.Health.Size = UDim2.fromOffset(x - 6, y + h), UDim2.fromOffset(2, math.max(h * healthFrac, 1))
		e.Health.BackgroundColor3 = F.EspLowColor:Lerp(Color3.fromRGB(80, 255, 100), healthFrac)
	end

	e.HealthText.Visible = F.EspHealthText
	if F.EspHealthText then
		e.HealthText.Text = tostring(math.ceil(hum.Health)) .. " hp"
		e.HealthText.Position = UDim2.fromOffset(x + w + 4, y + h * (1 - healthFrac))
	end

	-- skeleton (generic rig; best-effort only — see SKELETON_R15/R6 note above)
	if F.EspSkeleton then
		local isR15 = char:FindFirstChild("UpperTorso") ~= nil
		local chain = isR15 and SKELETON_R15 or SKELETON_R6
		for i, pair in ipairs(chain) do
			local a, b = char:FindFirstChild(pair[1]), char:FindFirstChild(pair[2])
			local line = e.SkeletonLines[i]
			if not line then
				line = solidFrame(e.Container, WHITE, 2)
				line.AnchorPoint = Vector2.new(0.5, 0.5)
				e.SkeletonLines[i] = line
			end
			if a and b then
				local pa, za = Camera:WorldToViewportPoint(a.Position)
				local pb, zb = Camera:WorldToViewportPoint(b.Position)
				if za and zb and pa.Z > 0 and pb.Z > 0 then
					local va, vb = Vector2.new(pa.X, pa.Y), Vector2.new(pb.X, pb.Y)
					local mid, delta = (va + vb) / 2, vb - va
					line.Visible = true
					line.Position = UDim2.fromOffset(mid.X, mid.Y)
					line.Size = UDim2.fromOffset(delta.Magnitude, 1)
					line.Rotation = math.deg(math.atan2(delta.Y, delta.X))
					line.BackgroundColor3 = color
				else
					line.Visible = false
				end
			else
				line.Visible = false
			end
		end
	else
		for _, line in ipairs(e.SkeletonLines) do
			line.Visible = false
		end
	end

	e.Tracer.Visible = F.EspTracer
	if F.EspTracer then
		local a, b = Vector2.new(vp.X / 2, vp.Y), Vector2.new(top.X, y + h)
		local mid, delta = (a + b) / 2, b - a
		e.Tracer.Position = UDim2.fromOffset(mid.X, mid.Y)
		e.Tracer.Size = UDim2.fromOffset(delta.Magnitude, 1)
		e.Tracer.Rotation = math.deg(math.atan2(delta.Y, delta.X))
		e.Tracer.BackgroundColor3 = color
	end
end

for _, plr in ipairs(Players:GetPlayers()) do
	makeEsp(plr)
end
local addedConn = Players.PlayerAdded:Connect(makeEsp)
local removingConn = Players.PlayerRemoving:Connect(removeEsp)

----------------------------------------------------------------------
-- Main loop
----------------------------------------------------------------------
local STEP_NAME = "WrenchCrimStep"

RunService:BindToRenderStep(STEP_NAME, Enum.RenderPriority.Camera.Value + 1, function(dt)
	if not Library.Alive then
		return
	end
	Camera = workspace.CurrentCamera
	if not Camera then
		return
	end

	local origin = aimOrigin()
	local holdMode = F.AimMode == "Hold button"
	aimHold:SetVisible(F.AimEnabled and holdMode)

	setCircle(aimCircle, aimStroke, F.AimEnabled and F.AimShowFOV, origin, F.AimFOV, F.AimFOVColor)
	setCircle(silentCircle, silentStroke, F.SilentEnabled and F.SilentShowFOV, origin, F.SilentFOV, F.SilentFOVColor)

	-- aimbot (camera lerp, frame-rate independent)
	if F.AimEnabled and (not holdMode or aimHold:IsDown()) then
		local part = pickTarget(cfgFor("Aim"), origin)
		if part then
			local goal = CFrame.lookAt(Camera.CFrame.Position, predicted(part, F.AimPrediction))
			local alpha = 1 - (F.AimSmoothing / 100) ^ (dt * 60)
			Camera.CFrame = Camera.CFrame:Lerp(goal, math.clamp(alpha, 0, 1))
		end
	end

	-- silent aim target (cached for the hooks)
	if F.SilentEnabled and hooksInstalled then
		local part = pickTarget(cfgFor("Silent"), origin)
		State.Silent = part and { part = part, pos = predicted(part, F.SilentPrediction) } or nil
	else
		State.Silent = nil
	end

	for plr, e in pairs(espEntries) do
		updateEsp(plr, e)
	end
	updateRadar()
end)

Library:OnUnload(function()
	RunService:UnbindFromRenderStep(STEP_NAME)
	State.Silent = nil -- hooks stay installed but pass everything through (Library.Alive == false)
	addedConn:Disconnect()
	removingConn:Disconnect()
	for _, conn in ipairs(touchConns) do
		conn:Disconnect()
	end
	for plr in pairs(espEntries) do
		removeEsp(plr)
	end
	radarFrame:Destroy()
end)

Library:Notify("Wrench loaded. Tap the W bubble for the menu.", 4)
