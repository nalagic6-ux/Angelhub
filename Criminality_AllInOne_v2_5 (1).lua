-- Criminality — single-file build (WrenchUI v2 + combat + ESP). Paste the whole file into your executor.
-- Tabs: Combat (aimbot, silent aim) / ESP / Character / Stats / Visuals / Settings.
-- Silent aim needs hookmetamethod, newcclosure, checkcaller, getnamecallmethod; if your executor
-- lacks any of them, silent aim is gated off and the menu says so. Everything else still runs.
-- v2.5 changes: silent aim's raycast hooks now ignore short/downward rays (was likely redirecting
-- your own crouch/ground-check probes), camera-ray redirect now defaults OFF (it could also catch
-- the game's own tap/click targeting, e.g. the dealer), the ESP box now tracks the character's real
-- bounding box instead of a fixed standing-height offset (fixes crouch misalignment), Safes &
-- Registers now tells you plainly if 0 objects matched, and there's a new Stats tab (session safes/
-- registers opened, bounty and cash gained, nearest-READY-target compass) — all read-only, nothing
-- in this file walks, clicks or farms for you.
-- NOT run in Roblox by the author of this revision: see the notes in chat for what to verify first.

local env = (typeof(getgenv) == "function" and getgenv()) or _G
if env.WrenchCrim and type(env.WrenchCrim.Unload) == "function" then
	pcall(function() env.WrenchCrim:Unload() end) -- re-executing replaces the previous instance
end

----------------------------------------------------------------------
-- WrenchUI v2 — small Luau UI library
----------------------------------------------------------------------
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local CoreGui = game:GetService("CoreGui")
local RunService = game:GetService("RunService")

local Library = {
	Flags = {},
	Alive = true,
	Gui = nil,
	Theme = {
		Background = Color3.fromRGB(12, 14, 20),
		Panel = Color3.fromRGB(18, 21, 29),
		Panel2 = Color3.fromRGB(23, 27, 37),
		Element = Color3.fromRGB(29, 34, 46),
		ElementHover = Color3.fromRGB(39, 45, 61),
		Outline = Color3.fromRGB(42, 49, 66),
		Accent = Color3.fromRGB(64, 156, 255),
		Success = Color3.fromRGB(80, 220, 150),
		Danger = Color3.fromRGB(255, 90, 95),
		Text = Color3.fromRGB(232, 236, 244),
		SubText = Color3.fromRGB(128, 137, 156),
	},
}
env.WrenchCrim = Library

local connections = {}
local unloadCallbacks = {}
local accentBinds = {}
local openDropdowns = {}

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
	return make("UICorner", { CornerRadius = UDim.new(0, radius or 6) }, parent)
end

local function outline(parent, color, thickness)
	return make("UIStroke", {
		Color = color or Library.Theme.Outline,
		Thickness = thickness or 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, parent)
end

local function pad(parent, top, right, bottom, left)
	right = right or top
	bottom = bottom or top
	left = left or right
	return make("UIPadding", {
		PaddingTop = UDim.new(0, top), PaddingRight = UDim.new(0, right),
		PaddingBottom = UDim.new(0, bottom), PaddingLeft = UDim.new(0, left),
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

-- Registers a function that repaints something with the current accent color.
local function bindAccent(fn)
	table.insert(accentBinds, fn)
	fire(fn, Library.Theme.Accent)
end

function Library:SetAccent(color)
	self.Theme.Accent = color
	for _, fn in ipairs(accentBinds) do
		fire(fn, color)
	end
end

local function closeOtherDropdowns(except)
	for _, close in ipairs(openDropdowns) do
		if close ~= except then
			close()
		end
	end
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
	local lbl = text(self.Body, str, 12, Library.Theme.SubText)
	lbl.Size = UDim2.new(1, 0, 0, 0)
	lbl.AutomaticSize = Enum.AutomaticSize.Y
	lbl.TextWrapped = true
	return { SetText = function(_, s) lbl.Text = s end }
end

function Section:AddDivider()
	make("Frame", { Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = Library.Theme.Outline, BorderSizePixel = 0 }, self.Body)
end

function Section:AddButton(o)
	local theme = Library.Theme
	local btn = make("TextButton", {
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundColor3 = theme.Element,
		AutoButtonColor = false,
		Text = o.Name,
		TextSize = 13,
		Font = Enum.Font.GothamMedium,
		TextColor3 = o.Danger and theme.Danger or theme.Text,
	}, self.Body)
	round(btn, 6)
	outline(btn, o.Danger and theme.Danger or theme.Outline)
	track(btn.MouseEnter:Connect(function() tween(btn, 0.12, { BackgroundColor3 = theme.ElementHover }) end))
	track(btn.MouseLeave:Connect(function() tween(btn, 0.12, { BackgroundColor3 = theme.Element }) end))
	track(btn.MouseButton1Click:Connect(function() fire(o.Callback) end))
end

function Section:AddToggle(o)
	local theme = Library.Theme
	local flag = o.Flag or o.Name
	local obj = { Value = o.Default == true }
	local row = self:_row(30)
	local lbl = text(row, o.Name, 13)
	lbl.Size = UDim2.new(1, -54, 1, 0)

	local switch = make("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(40, 20),
		BackgroundColor3 = theme.Element,
		Text = "",
		AutoButtonColor = false,
	}, row)
	round(switch, 10)
	outline(switch)
	local knob = make("Frame", {
		Size = UDim2.fromOffset(14, 14),
		Position = UDim2.new(0, 3, 0.5, -7),
		BackgroundColor3 = theme.SubText,
		BorderSizePixel = 0,
	}, switch)
	round(knob, 7)

	function obj:Set(value, silent)
		self.Value = value and true or false
		Library.Flags[flag] = self.Value
		tween(switch, 0.14, { BackgroundColor3 = self.Value and Library.Theme.Accent or Library.Theme.Element })
		tween(knob, 0.14, {
			Position = self.Value and UDim2.new(1, -17, 0.5, -7) or UDim2.new(0, 3, 0.5, -7),
			BackgroundColor3 = self.Value and Color3.new(1, 1, 1) or Library.Theme.SubText,
		})
		if not silent then
			fire(o.Callback, self.Value)
		end
	end

	bindAccent(function(color)
		if obj.Value then
			switch.BackgroundColor3 = color
		end
	end)
	track(switch.MouseButton1Click:Connect(function() obj:Set(not obj.Value) end))
	-- the label toggles too (bigger tap target); a click button, so a scroll gesture starting on it does not flip the toggle
	local labelHit = make("TextButton", {
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		Size = lbl.Size,
	}, row)
	track(labelHit.MouseButton1Click:Connect(function() obj:Set(not obj.Value) end))
	obj:Set(obj.Value, true)
	return obj
end

function Section:AddSlider(o)
	local theme = Library.Theme
	local flag = o.Flag or o.Name
	local inc = o.Increment or 1
	local suffix = o.Suffix or ""
	local obj = { Value = o.Default or o.Min }
	local row = self:_row(46)

	local lbl = text(row, o.Name, 13)
	lbl.Size = UDim2.new(1, -80, 0, 18)
	local valueLabel = text(row, "", 12, theme.Accent, Enum.TextXAlignment.Right)
	valueLabel.AnchorPoint = Vector2.new(1, 0)
	valueLabel.Position = UDim2.new(1, 0, 0, 0)
	valueLabel.Size = UDim2.new(0, 80, 0, 18)
	valueLabel.Font = Enum.Font.GothamBold

	-- the button is the (taller) touch target; the visible track sits inside it
	local bar = make("TextButton", {
		Position = UDim2.new(0, 0, 0, 22),
		Size = UDim2.new(1, 0, 0, 22),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
	}, row)
	local track_ = make("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 0, 0.5, 0),
		Size = UDim2.new(1, 0, 0, 6),
		BackgroundColor3 = theme.Element,
		BorderSizePixel = 0,
	}, bar)
	round(track_, 3)
	local fill = make("Frame", { Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = theme.Accent, BorderSizePixel = 0 }, track_)
	round(fill, 3)
	local knob = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0, 0, 0.5, 0),
		Size = UDim2.fromOffset(14, 14),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		ZIndex = 2,
	}, track_)
	round(knob, 7)
	local knobStroke = outline(knob, theme.Accent, 2)

	bindAccent(function(color)
		fill.BackgroundColor3 = color
		knobStroke.Color = color
		valueLabel.TextColor3 = color
	end)

	function obj:Set(value, silent)
		value = math.clamp(value, o.Min, o.Max)
		value = math.floor(value / inc + 0.5) * inc
		value = tonumber(string.format("%.4f", value))
		self.Value = value
		Library.Flags[flag] = value
		local alpha = (value - o.Min) / (o.Max - o.Min)
		fill.Size = UDim2.new(alpha, 0, 1, 0)
		knob.Position = UDim2.new(alpha, 0, 0.5, 0)
		valueLabel.Text = tostring(value) .. suffix
		if not silent then
			fire(o.Callback, value)
		end
	end

	local section = self
	local dragging = false
	local function fromX(x)
		local alpha = math.clamp((x - track_.AbsolutePosition.X) / math.max(track_.AbsoluteSize.X, 1), 0, 1)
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
	local theme = Library.Theme
	local flag = o.Flag or o.Name
	local obj = { Value = o.Default or o.Options[1] }

	local holder = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y }, self.Body)
	list(holder, 3)

	local header = make("TextButton", {
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundColor3 = theme.Element,
		AutoButtonColor = false,
		Text = "",
	}, holder)
	round(header, 6)
	local headerStroke = outline(header)
	local nameLabel = text(header, o.Name, 13)
	nameLabel.Position = UDim2.new(0, 10, 0, 0)
	nameLabel.Size = UDim2.new(0.5, -10, 1, 0)
	local valueLabel = text(header, "", 12, theme.Accent, Enum.TextXAlignment.Right)
	valueLabel.Font = Enum.Font.GothamBold
	valueLabel.Position = UDim2.new(0.5, 0, 0, 0)
	valueLabel.Size = UDim2.new(0.5, -10, 1, 0)

	local options = make("Frame", {
		BackgroundColor3 = theme.Panel2,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Visible = false,
	}, holder)
	round(options, 6)
	outline(options)
	pad(options, 3)
	list(options, 0)

	local buttons = {}
	local function close()
		options.Visible = false
		headerStroke.Color = Library.Theme.Outline
	end
	table.insert(openDropdowns, close)

	local function paint()
		for opt, btn in pairs(buttons) do
			local selected = opt == obj.Value
			btn.TextColor3 = selected and Library.Theme.Accent or Library.Theme.SubText
			btn.Font = selected and Enum.Font.GothamBold or Enum.Font.Gotham
		end
	end

	function obj:Set(value, silent)
		self.Value = value
		Library.Flags[flag] = value
		valueLabel.Text = tostring(value)
		paint()
		if not silent then
			fire(o.Callback, value)
		end
	end

	for _, option in ipairs(o.Options) do
		local btn = make("TextButton", {
			Size = UDim2.new(1, 0, 0, 30),
			BackgroundTransparency = 1,
			Text = tostring(option),
			TextSize = 12,
			Font = Enum.Font.Gotham,
			TextColor3 = theme.SubText,
			AutoButtonColor = false,
		}, options)
		buttons[option] = btn
		track(btn.MouseButton1Click:Connect(function()
			obj:Set(option)
			close()
		end))
	end
	track(header.MouseButton1Click:Connect(function()
		local opening = not options.Visible
		closeOtherDropdowns(close)
		options.Visible = opening
		headerStroke.Color = opening and Library.Theme.Accent or Library.Theme.Outline
	end))
	bindAccent(paint)

	obj:Set(obj.Value, true)
	return obj
end

function Section:AddKeybind(o)
	local theme = Library.Theme
	local flag = o.Flag or o.Name
	local obj = { Value = o.Default } -- Enum.KeyCode, Enum.UserInputType.MouseButton2/3, or nil
	local row = self:_row(30)
	local lbl = text(row, o.Name, 13)
	lbl.Size = UDim2.new(1, -110, 1, 0)

	local btn = make("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(104, 24),
		BackgroundColor3 = theme.Element,
		AutoButtonColor = false,
		TextSize = 12,
		Font = Enum.Font.GothamBold,
		TextColor3 = theme.Accent,
		Text = "",
	}, row)
	round(btn, 6)
	outline(btn)
	bindAccent(function(color) btn.TextColor3 = color end)

	local listening = false
	local function render()
		btn.Text = listening and "press a key..." or (obj.Value and obj.Value.Name or "None")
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
			picked = input.KeyCode ~= Enum.KeyCode.Escape and input.KeyCode or false -- Escape clears the bind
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

-- No pink / magenta in the palette.
local PALETTE = {
	Color3.fromRGB(255, 80, 80), Color3.fromRGB(255, 140, 50), Color3.fromRGB(255, 200, 60),
	Color3.fromRGB(255, 240, 100), Color3.fromRGB(170, 230, 80), Color3.fromRGB(80, 220, 120),
	Color3.fromRGB(60, 215, 190), Color3.fromRGB(80, 220, 255), Color3.fromRGB(64, 156, 255),
	Color3.fromRGB(100, 110, 255), Color3.fromRGB(150, 120, 255), Color3.fromRGB(255, 255, 255),
}

function Section:AddColor(o)
	local theme = Library.Theme
	local flag = o.Flag or o.Name
	local obj = { Value = o.Default or PALETTE[9] }

	local holder = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y }, self.Body)
	list(holder, 6)

	local row = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 26) }, holder)
	local lbl = text(row, o.Name, 13)
	lbl.Size = UDim2.new(1, -50, 1, 0)
	local swatch = make("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(40, 20),
		Text = "",
		AutoButtonColor = false,
	}, row)
	round(swatch, 6)
	outline(swatch, theme.Outline, 1)

	local palette = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Visible = false }, holder)
	make("UIGridLayout", { CellSize = UDim2.fromOffset(24, 24), CellPadding = UDim2.fromOffset(6, 6) }, palette)

	function obj:Set(value, silent)
		self.Value = value
		Library.Flags[flag] = value
		swatch.BackgroundColor3 = value
		if not silent then
			fire(o.Callback, value)
		end
	end

	for _, color in ipairs(PALETTE) do
		local chip = make("TextButton", { BackgroundColor3 = color, Text = "", AutoButtonColor = false }, palette)
		round(chip, 6)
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
-- Element registry + config files (needs writefile / readfile in the executor)
----------------------------------------------------------------------
Library.Elements = {}

for _, kind in ipairs({ "Toggle", "Slider", "Dropdown", "Keybind", "Color" }) do
	local original = Section["Add" .. kind]
	Section["Add" .. kind] = function(self, o)
		local obj = original(self, o)
		obj.Kind = kind
		Library.Elements[o.Flag or o.Name] = obj
		return obj
	end
end

local HttpService = game:GetService("HttpService")
local CONFIG_DIR = "WrenchCrim"

local function encodeValue(obj)
	local v = obj.Value
	if obj.Kind == "Color" then
		return { r = math.floor(v.R * 255 + 0.5), g = math.floor(v.G * 255 + 0.5), b = math.floor(v.B * 255 + 0.5) }
	elseif obj.Kind == "Keybind" then
		if not v then
			return { none = true }
		end
		return { enum = v.EnumType == Enum.KeyCode and "KeyCode" or "UserInputType", name = v.Name }
	end
	return v -- Toggle: bool, Slider: number, Dropdown: string
end

local function decodeValue(obj, raw)
	if obj.Kind == "Color" and type(raw) == "table" then
		return Color3.fromRGB(raw.r or 255, raw.g or 255, raw.b or 255)
	elseif obj.Kind == "Keybind" and type(raw) == "table" then
		if raw.none then
			return nil
		end
		local ok, enumItem = pcall(function() return Enum[raw.enum][raw.name] end)
		return ok and enumItem or nil
	end
	return raw
end

function Library:CanSaveConfig()
	return typeof(writefile) == "function" and typeof(readfile) == "function" and typeof(isfile) == "function"
end

function Library:SaveConfig(name)
	if not self:CanSaveConfig() then
		return false, "this executor has no writefile / readfile / isfile"
	end
	local data = {}
	for flag, obj in pairs(self.Elements) do
		data[flag] = encodeValue(obj)
	end
	local ok, err = pcall(function()
		if typeof(isfolder) == "function" and typeof(makefolder) == "function" and not isfolder(CONFIG_DIR) then
			makefolder(CONFIG_DIR)
		end
		writefile(CONFIG_DIR .. "/" .. name .. ".json", HttpService:JSONEncode(data))
	end)
	return ok, err
end

function Library:LoadConfig(name)
	if not self:CanSaveConfig() then
		return false, "this executor has no writefile / readfile / isfile"
	end
	local path = CONFIG_DIR .. "/" .. name .. ".json"
	if not isfile(path) then
		return false, "no saved config yet"
	end
	local ok, data = pcall(function() return HttpService:JSONDecode(readfile(path)) end)
	if not ok or type(data) ~= "table" then
		return false, "config file is not valid JSON"
	end
	for flag, raw in pairs(data) do
		local obj = self.Elements[flag]
		if obj then
			fire(function() obj:Set(decodeValue(obj, raw)) end)
		end
	end
	return true
end

----------------------------------------------------------------------
-- Tab
----------------------------------------------------------------------
local Tab = {}
Tab.__index = Tab

-- opts.Collapsed = true starts the section folded. Tapping the header folds / unfolds it.
function Tab:AddSection(name, opts)
	local theme = Library.Theme
	opts = opts or {}
	local frame = make("Frame", {
		BackgroundColor3 = theme.Panel,
		BackgroundTransparency = 0.2,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BorderSizePixel = 0,
	}, self.Page)
	round(frame, 8)
	outline(frame)
	list(frame, 0)

	local header = make("TextButton", {
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		LayoutOrder = 0,
	}, frame)
	local accentBar = make("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 10, 0.5, 0),
		Size = UDim2.fromOffset(3, 14),
		BackgroundColor3 = theme.Accent,
		BorderSizePixel = 0,
	}, header)
	round(accentBar, 2)
	bindAccent(function(color) accentBar.BackgroundColor3 = color end)
	local title = text(header, string.upper(name), 11, theme.Text)
	title.Font = Enum.Font.GothamBold
	title.Position = UDim2.new(0, 22, 0, 0)
	title.Size = UDim2.new(1, -60, 1, 0)
	local glyph = text(header, "-", 16, theme.SubText, Enum.TextXAlignment.Right)
	glyph.Font = Enum.Font.GothamBold
	glyph.AnchorPoint = Vector2.new(1, 0)
	glyph.Position = UDim2.new(1, -12, 0, 0)
	glyph.Size = UDim2.new(0, 20, 1, 0)

	local body = make("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 1,
	}, frame)
	pad(body, 2, 12, 12, 12)
	list(body, 8)

	local collapsed = opts.Collapsed == true
	local function applyCollapse()
		body.Visible = not collapsed
		glyph.Text = collapsed and "+" or "-"
	end
	applyCollapse()
	track(header.MouseButton1Click:Connect(function()
		collapsed = not collapsed
		applyCollapse()
	end))

	return setmetatable({ Body = body, Page = self.Page }, Section)
end

----------------------------------------------------------------------
-- Window
----------------------------------------------------------------------
function Library:OnUnload(callback)
	table.insert(unloadCallbacks, callback)
end

function Library:Unload()
	if not self.Alive then
		return
	end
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

-- kind: nil (accent), "success", "danger" or "warn"
function Library:Notify(message, seconds, kind)
	if not self.Gui or not self._toasts then
		return
	end
	local theme = self.Theme
	local barColor = theme.Accent
	if kind == "success" then
		barColor = theme.Success
	elseif kind == "danger" then
		barColor = theme.Danger
	elseif kind == "warn" then
		barColor = Color3.fromRGB(255, 190, 60)
	end
	local toast = make("Frame", {
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = theme.Panel,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	}, self._toasts)
	round(toast, 8)
	local stroke = make("UIStroke", { Color = theme.Outline, Thickness = 1, Transparency = 1 }, toast)
	local bar = make("Frame", {
		Position = UDim2.new(0, 6, 0, 8),
		Size = UDim2.new(0, 3, 1, -16),
		BackgroundColor3 = barColor,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	}, toast)
	round(bar, 2)
	local lbl = text(toast, message, 13)
	lbl.Position = UDim2.new(0, 18, 0, 0)
	lbl.Size = UDim2.new(1, -26, 0, 0)
	lbl.AutomaticSize = Enum.AutomaticSize.Y
	lbl.TextWrapped = true
	lbl.TextTransparency = 1
	pad(lbl, 9, 0, 9, 0)

	tween(toast, 0.2, { BackgroundTransparency = 0 })
	tween(stroke, 0.2, { Transparency = 0 })
	tween(bar, 0.2, { BackgroundTransparency = 0 })
	tween(lbl, 0.2, { TextTransparency = 0 })
	task.delay(seconds or 3, function()
		if toast.Parent then
			tween(toast, 0.25, { BackgroundTransparency = 1 })
			tween(stroke, 0.25, { Transparency = 1 })
			tween(bar, 0.25, { BackgroundTransparency = 1 })
			tween(lbl, 0.25, { TextTransparency = 1 })
			task.wait(0.3)
			toast:Destroy()
		end
	end)
end

-- On-screen hold button for touch devices. Returns { IsDown(), SetVisible(bool) }.
function Library:AddHoldButton(o)
	local theme = self.Theme
	local btn = make("TextButton", {
		Position = o.Position or UDim2.new(1, -96, 0.5, -34),
		Size = UDim2.fromOffset(68, 68),
		BackgroundColor3 = theme.Panel,
		BackgroundTransparency = 0.1,
		Text = o.Text or "HOLD",
		TextSize = 14,
		Font = Enum.Font.GothamBold,
		TextColor3 = theme.Text,
		AutoButtonColor = false,
		ZIndex = 5,
		Visible = false,
	}, self.Gui)
	round(btn, 34)
	local stroke = make("UIStroke", { Color = theme.Accent, Thickness = 2 }, btn)
	bindAccent(function(color) stroke.Color = color end)

	local held = false
	track(btn.InputBegan:Connect(function(input)
		if isPress(input) then
			held = true
			tween(btn, 0.08, { BackgroundColor3 = Library.Theme.Accent })
		end
	end))
	track(UIS.InputEnded:Connect(function(input)
		if held and isPress(input) then
			held = false
			tween(btn, 0.12, { BackgroundColor3 = Library.Theme.Panel })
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
		Size = UDim2.fromOffset(250, 300),
		BackgroundTransparency = 1,
	}, gui)
	make("UIListLayout", { VerticalAlignment = Enum.VerticalAlignment.Bottom, Padding = UDim.new(0, 6) }, toasts)
	self._toasts = toasts

	local cam = workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(800, 400)
	local main = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = o.Size or UDim2.fromOffset(math.min(560, vp.X - 24), math.min(370, vp.Y - 24)),
		BackgroundColor3 = theme.Background,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, gui)
	round(main, 12)
	outline(main)
	local scale = make("UIScale", { Scale = 1 }, main)

	-- Snow background. Created first so everything else in the window draws on top of it.
	-- Controlled by the flags SnowEnabled / SnowAmount / SnowSpeed (see the Settings tab).
	local snowLayer = make("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ClipsDescendants = true, Active = false }, main)
	local MAX_FLAKES = 120
	local flakes = {}
	for i = 1, MAX_FLAKES do
		local size = math.random(2, 5)
		local frame = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(size, size),
			BackgroundColor3 = Color3.new(1, 1, 1),
			BackgroundTransparency = 0.25 + math.random() * 0.4,
			BorderSizePixel = 0,
			Visible = false,
		}, snowLayer)
		round(frame, 3)
		flakes[i] = {
			frame = frame,
			x = math.random(), -- 0..1 across the window width
			y = math.random() * 360, -- px from the top
			speed = 18 + math.random() * 32, -- px per second at 100% speed
			sway = 4 + math.random() * 10, -- sideways drift in px
			phase = math.random() * 6.28,
		}
	end
	local snowWasOn = false
	track(RunService.RenderStepped:Connect(function(dt)
		local flags = Library.Flags
		if not (flags.SnowEnabled and main.Visible) then
			if snowWasOn then
				snowWasOn = false
				for _, flake in ipairs(flakes) do
					flake.frame.Visible = false
				end
			end
			return
		end
		snowWasOn = true
		local count = math.floor(flags.SnowAmount or 45)
		local speedMul = (flags.SnowSpeed or 100) / 100
		local height = math.max(snowLayer.AbsoluteSize.Y, 1)
		local t = os.clock()
		for i, flake in ipairs(flakes) do
			if i <= count then
				flake.y = flake.y + flake.speed * speedMul * dt
				if flake.y > height + 6 then
					flake.y = -6
					flake.x = math.random()
				end
				flake.frame.Position = UDim2.new(flake.x, math.sin(t * 0.8 + flake.phase) * flake.sway, 0, flake.y)
				flake.frame.Visible = true
			else
				flake.frame.Visible = false
			end
		end
	end))

	-- title bar
	local top = make("Frame", { Size = UDim2.new(1, 0, 0, 40), BackgroundColor3 = theme.Panel, BackgroundTransparency = 0.2, BorderSizePixel = 0 }, main)
	make("UIGradient", { Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(0.78, 0.78, 0.78)), Rotation = 90 }, top)
	local title = text(top, o.Title or "Wrench", 14, theme.Text)
	title.Font = Enum.Font.GothamBold
	title.Position = UDim2.new(0, 14, 0, 0)
	title.Size = UDim2.new(0.6, 0, 1, 0)
	local subtitle = text(top, o.Subtitle or "", 11, theme.SubText, Enum.TextXAlignment.Right)
	subtitle.AnchorPoint = Vector2.new(1, 0)
	subtitle.Position = UDim2.new(1, -52, 0, 0)
	subtitle.Size = UDim2.new(0.35, 0, 1, 0)
	local closeBtn = make("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -8, 0.5, 0),
		Size = UDim2.fromOffset(28, 28),
		BackgroundColor3 = theme.Element,
		Text = "X",
		TextSize = 12,
		Font = Enum.Font.GothamBold,
		TextColor3 = theme.SubText,
		AutoButtonColor = false,
	}, top)
	round(closeBtn, 7)
	track(closeBtn.MouseEnter:Connect(function() tween(closeBtn, 0.12, { TextColor3 = theme.Danger }) end))
	track(closeBtn.MouseLeave:Connect(function() tween(closeBtn, 0.12, { TextColor3 = theme.SubText }) end))
	local accentLine = make("Frame", {
		Position = UDim2.new(0, 0, 1, -2),
		Size = UDim2.new(1, 0, 0, 2),
		BackgroundColor3 = theme.Accent,
		BorderSizePixel = 0,
	}, top)
	bindAccent(function(color) accentLine.BackgroundColor3 = color end)

	-- sidebar + pages
	local SIDE = 116
	local tabBar = make("Frame", { Position = UDim2.new(0, 0, 0, 40), Size = UDim2.new(0, SIDE, 1, -40), BackgroundColor3 = theme.Panel, BackgroundTransparency = 0.25, BorderSizePixel = 0 }, main)
	pad(tabBar, 8)
	list(tabBar, 4)
	make("Frame", { Position = UDim2.new(0, SIDE, 0, 40), Size = UDim2.new(0, 1, 1, -40), BackgroundColor3 = theme.Outline, BorderSizePixel = 0 }, main)
	local pages = make("Frame", { Position = UDim2.new(0, SIDE + 1, 0, 40), Size = UDim2.new(1, -(SIDE + 1), 1, -40), BackgroundTransparency = 1 }, main)

	local function setOpen(open)
		if open then
			scale.Scale = 0.94
			main.Visible = true
			tween(scale, 0.16, { Scale = 1 })
		else
			main.Visible = false
		end
	end
	track(closeBtn.MouseButton1Click:Connect(function() setOpen(false) end))

	-- dragging (title bar)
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

	-- resize grip (bottom-right corner)
	local grip = make("TextButton", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -2, 1, -2),
		Size = UDim2.fromOffset(24, 24),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		ZIndex = 6,
	}, main)
	for _, def in ipairs({ { 17, 0.5, 0.5 }, { 8.5, 0.72, 0.72 } }) do
		make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(def[2], 0, def[3], 0),
			Size = UDim2.fromOffset(def[1], 2),
			Rotation = -45,
			BackgroundColor3 = theme.SubText,
			BorderSizePixel = 0,
			ZIndex = 6,
		}, grip)
	end
	local resizing, rzStart, rzSize, rzPos = false, nil, nil, nil
	track(grip.InputBegan:Connect(function(input)
		if isPress(input) then
			resizing, rzStart, rzSize, rzPos = true, input.Position, main.AbsoluteSize, main.Position
		end
	end))
	track(UIS.InputChanged:Connect(function(input)
		if resizing and isMove(input) then
			local screen = gui.AbsoluteSize
			local d = input.Position - rzStart
			local w = math.clamp(rzSize.X + d.X, 380, math.max(380, screen.X - 16))
			local h = math.clamp(rzSize.Y + d.Y, 260, math.max(260, screen.Y - 16))
			main.Size = UDim2.fromOffset(w, h)
			-- keep the top-left corner where it was (main is centre-anchored)
			main.Position = UDim2.new(rzPos.X.Scale, rzPos.X.Offset + (w - rzSize.X) / 2, rzPos.Y.Scale, rzPos.Y.Offset + (h - rzSize.Y) / 2)
		end
	end))
	track(UIS.InputEnded:Connect(function(input)
		if isPress(input) then
			resizing = false
		end
	end))

	-- keyboard toggle (harmless on mobile)
	local toggleKey = o.ToggleKey or Enum.KeyCode.RightShift
	track(UIS.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == toggleKey then
			setOpen(not main.Visible)
		end
	end))

	-- floating bubble: tap toggles the menu, drag moves it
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
	local fabStroke = outline(fab, Color3.new(1, 1, 1), 2)
	fabStroke.Transparency = 0.7
	bindAccent(function(color) fab.BackgroundColor3 = color end)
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
				setOpen(not main.Visible)
			end
		end
	end))

	local window = { Tabs = {}, SetOpen = setOpen }

	function window:AddTab(name)
		local button = make("TextButton", {
			Size = UDim2.new(1, 0, 0, 34),
			BackgroundColor3 = theme.Accent,
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Text = name,
			TextSize = 13,
			Font = Enum.Font.GothamMedium,
			TextColor3 = theme.SubText,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, tabBar)
		round(button, 7)
		pad(button, 0, 0, 0, 14)
		local indicator = make("Frame", {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, -10, 0.5, 0),
			Size = UDim2.fromOffset(3, 0),
			BackgroundColor3 = theme.Accent,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
		}, button)
		round(indicator, 2)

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
		bindAccent(function(color)
			page.ScrollBarImageColor3 = color
			indicator.BackgroundColor3 = color
			button.BackgroundColor3 = color
		end)

		local tab = setmetatable({ Page = page, Button = button, Indicator = indicator }, Tab)
		table.insert(self.Tabs, tab)

		local function select()
			for _, t in ipairs(window.Tabs) do
				t.Page.Visible = false
				tween(t.Button, 0.12, { BackgroundTransparency = 1, TextColor3 = Library.Theme.SubText })
				tween(t.Indicator, 0.12, { Size = UDim2.fromOffset(3, 0), BackgroundTransparency = 1 })
			end
			page.Visible = true
			tween(button, 0.12, { BackgroundTransparency = 0.85, TextColor3 = Library.Theme.Text })
			tween(indicator, 0.12, { Size = UDim2.fromOffset(3, 18), BackgroundTransparency = 0 })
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
local new = make

-- Game-specific values. nil = UNSET (not a real value).
local Game = {
	PlaceId = nil, -- UNSET: paste the Criminality PlaceId here if you want a mismatch warning
}

-- Untuned constant: silent aim redirects only calls whose ray origin is this close to the camera or local root.
local ORIGIN_RADIUS = 25

-- Safe / register ESP rules. UNCONFIRMED for Criminality: the object names and the state flag names
-- below are guesses made without a dump of the map. Match = lowercase substrings of the Model / part
-- name; Exclude = substrings that veto a match. State flags are read from BoolValues or boolean
-- Attributes on the object (or in a child named "Values"), names compared lowercase and exactly.
-- Replace these with the real names once you have a Dex screenshot of one intact and one broken/open object.
local PropRules = {
	{ Label = "Safe", Flag = "PropSafes", Match = { "safe" }, Exclude = { "safezone", "safe zone", "safety", "safespot" } },
	{ Label = "Register", Flag = "PropRegisters", Match = { "register" }, Exclude = { "registered" } },
}
local PropStateKeys = {
	Broken = { "broken" },
	Open = { "open", "opened" },
}

-- Bounty value location: UNCONFIRMED for Criminality. Guesses from common Roblox conventions (a
-- leaderstats NumberValue or a Player attribute), tried in order. If none ever fires, bounty ESP
-- stays gated — see getBounty() below for the one-line fix once you know the real name.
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

-- Session stats (Stats tab). Read-only counters — nothing here acts on your behalf, it only
-- watches values the script already reads (prop state, your own bounty / cash) and reports them.
local SessionStats = { Safes = 0, Registers = 0, BountyStart = nil, CashStart = nil }

-- Cash value location: UNCONFIRMED, same situation as bounty — guessed common leaderstat names,
-- cached once one of them returns a number. If none ever fires, the Stats tab says so plainly.
local CashPaths = {
	{ kind = "leaderstat", name = "Cash" },
	{ kind = "leaderstat", name = "Money" },
	{ kind = "leaderstat", name = "Dollars" },
	{ kind = "attribute", name = "Cash" },
}
local cashFoundPath = nil

----------------------------------------------------------------------
-- UI
----------------------------------------------------------------------
local window = Library:CreateWindow({ Name = "WrenchCrim", Title = "Wrench", Subtitle = "Criminality  |  v2.5" })
local combat = window:AddTab("Combat")
local espTab = window:AddTab("ESP")
local characterTab = window:AddTab("Character")
local statsTab = window:AddTab("Stats")
local visuals = window:AddTab("Visuals")
local settings = window:AddTab("Settings")

local PARTS = { "Head", "UpperTorso", "Torso", "HumanoidRootPart" }
local PRIORITIES = { "Closest to crosshair", "Closest distance", "Lowest health" }

-- Combat: aimbot
local aim = combat:AddSection("Aimbot")
aim:AddToggle({ Name = "Enabled", Flag = "AimEnabled", Default = false })
aim:AddDropdown({ Name = "Activation", Flag = "AimMode", Options = { "Hold button", "Always on" }, Default = "Hold button" })
local aimKey = aim:AddKeybind({ Name = "Aim key (PC)", Flag = "AimKey", Default = Enum.UserInputType.MouseButton2 })
aim:AddDropdown({ Name = "Aim origin", Flag = "AimOrigin", Options = { "Screen center", "Last touch" }, Default = "Screen center" })
aim:AddDropdown({ Name = "Target part", Flag = "AimPart", Options = PARTS, Default = "UpperTorso" })
aim:AddDropdown({ Name = "Priority", Flag = "AimPriority", Options = PRIORITIES, Default = "Closest to crosshair" })
aim:AddToggle({ Name = "Sticky target", Flag = "AimSticky", Default = true })
aim:AddSlider({ Name = "FOV radius", Flag = "AimFOV", Min = 10, Max = 600, Default = 80, Suffix = " px" })
aim:AddSlider({ Name = "Strength", Flag = "AimStrength", Min = 1, Max = 100, Default = 12, Suffix = "%" })
aim:AddSlider({ Name = "Max turn speed", Flag = "AimMaxSpeed", Min = 20, Max = 720, Default = 90, Increment = 5, Suffix = " deg/s" })
aim:AddSlider({ Name = "Prediction", Flag = "AimPrediction", Min = 0, Max = 0.3, Default = 0, Increment = 0.01, Suffix = " s" })
aim:AddSlider({ Name = "Max distance", Flag = "AimMaxDist", Min = 50, Max = 2000, Default = 600, Suffix = " st" })
aim:AddToggle({ Name = "Team check", Flag = "AimTeam", Default = false })
aim:AddToggle({ Name = "Wall check", Flag = "AimWall", Default = true })
aim:AddToggle({ Name = "Draw FOV circle", Flag = "AimShowFOV", Default = true })
aim:AddColor({ Name = "FOV color", Flag = "AimFOVColor", Default = Color3.fromRGB(64, 156, 255) })

-- Combat: silent aim
local silent = combat:AddSection("Silent aim")
silent:AddLabel(hasHooks and "Hooks: available" or "Hooks: this executor lacks hookmetamethod / newcclosure / checkcaller / getnamecallmethod")
silent:AddToggle({ Name = "Enabled", Flag = "SilentEnabled", Default = false })
silent:AddToggle({ Name = "Require weapon equipped", Flag = "SilentRequireTool", Default = true })
silent:AddSlider({ Name = "Hit-chance roll window", Flag = "SilentRollWindow", Min = 0.02, Max = 1, Default = 0.05, Increment = 0.01, Suffix = " s" })
silent:AddToggle({ Name = "Redirect Mouse.Hit / Target", Flag = "SilentMouse", Default = true })
silent:AddToggle({ Name = "Redirect Raycast / FindPartOnRay", Flag = "SilentRaycast", Default = true })
silent:AddLabel("Ignore rays below this length or pointing mostly down, so a short downward probe (crouch / ground check) is not mistaken for a shot.")
silent:AddSlider({ Name = "Min ray length to redirect", Flag = "SilentMinRayLength", Min = 0, Max = 60, Default = 15, Suffix = " st" })
silent:AddToggle({ Name = "Ignore downward rays", Flag = "SilentIgnoreDown", Default = true })
silent:AddToggle({ Name = "Redirect camera rays", Flag = "SilentCamRay", Default = false })
silent:AddLabel("Camera-ray redirect is the broadest hook: it can also catch the game's own tap/click targeting (e.g. opening the dealer). Leave it off unless Mouse.Hit / Raycast redirects alone are not enough, and turn it off again before interacting with NPCs.")
silent:AddDropdown({ Name = "Target part", Flag = "SilentPart", Options = PARTS, Default = "Head" })
silent:AddDropdown({ Name = "Priority", Flag = "SilentPriority", Options = PRIORITIES, Default = "Closest to crosshair" })
silent:AddSlider({ Name = "FOV radius", Flag = "SilentFOV", Min = 10, Max = 800, Default = 200, Suffix = " px" })
silent:AddSlider({ Name = "Hit chance", Flag = "SilentHitChance", Min = 1, Max = 100, Default = 100, Suffix = "%" })
silent:AddSlider({ Name = "Prediction", Flag = "SilentPrediction", Min = 0, Max = 0.3, Default = 0, Increment = 0.01, Suffix = " s" })
silent:AddSlider({ Name = "Max distance", Flag = "SilentMaxDist", Min = 50, Max = 2000, Default = 600, Suffix = " st" })
silent:AddToggle({ Name = "Team check", Flag = "SilentTeam", Default = false })
silent:AddToggle({ Name = "Wall check", Flag = "SilentWall", Default = true })
silent:AddToggle({ Name = "Draw FOV circle", Flag = "SilentShowFOV", Default = true })
silent:AddColor({ Name = "FOV color", Flag = "SilentFOVColor", Default = Color3.fromRGB(150, 120, 255) })

-- ESP tab
local esp = espTab:AddSection("Player ESP")
esp:AddToggle({ Name = "Enabled", Flag = "EspEnabled", Default = false })
esp:AddDropdown({ Name = "Box style", Flag = "EspBoxStyle", Options = { "Corner", "Full", "Off" }, Default = "Corner" })
esp:AddToggle({ Name = "Box fill", Flag = "EspFill", Default = true })
esp:AddSlider({ Name = "Max distance", Flag = "EspMaxDist", Min = 100, Max = 3000, Default = 1500, Suffix = " st" })
esp:AddToggle({ Name = "Skeleton", Flag = "EspSkeleton", Default = false })
esp:AddToggle({ Name = "Tracers", Flag = "EspTracer", Default = false })
esp:AddDropdown({ Name = "Tracer origin", Flag = "EspTracerOrigin", Options = { "Bottom", "Center", "Top" }, Default = "Bottom" })
esp:AddToggle({ Name = "Off-screen arrows", Flag = "EspArrows", Default = true })

local info = espTab:AddSection("Info")
info:AddToggle({ Name = "Name", Flag = "EspName", Default = true })
info:AddToggle({ Name = "Weapon", Flag = "EspWeapon", Default = true })
info:AddToggle({ Name = "Health bar", Flag = "EspHealth", Default = true })
info:AddToggle({ Name = "Health text", Flag = "EspHealthText", Default = false })
info:AddToggle({ Name = "Distance", Flag = "EspDistance", Default = true })

local colors = espTab:AddSection("Colors")
colors:AddColor({ Name = "ESP color", Flag = "EspColor", Default = Color3.fromRGB(80, 220, 255) })
colors:AddColor({ Name = "Low health color", Flag = "EspLowColor", Default = Color3.fromRGB(255, 80, 90) })

local bounty = espTab:AddSection("Bounty ESP")
bounty:AddLabel("Bounty source is a guess (Attribute / leaderstat \"Bounty\" or \"Wanted\"). If it never lights up, the real name is still unknown.")
bounty:AddToggle({ Name = "Enabled", Flag = "BountyEnabled", Default = true })
bounty:AddToggle({ Name = "Only show bountied players", Flag = "BountyOnly", Default = false })
bounty:AddSlider({ Name = "Min bounty to flag", Flag = "BountyMin", Min = 0, Max = 10000, Default = 1 })
bounty:AddToggle({ Name = "Pulse glow", Flag = "BountyPulse", Default = true })
bounty:AddColor({ Name = "Bounty color", Flag = "BountyColor", Default = Color3.fromRGB(255, 205, 60) })

-- Safes & registers (logic lives further down, after the overlay exists)
local setPropEsp

local props = espTab:AddSection("Safes & Registers")
props:AddLabel("Shows READY, OPEN or BROKEN per safe / register. Object and state names are unconfirmed guesses; \"?\" means the state could not be read.")
props:AddToggle({ Name = "Enabled", Flag = "PropEnabled", Default = false, Callback = function(on) setPropEsp(on) end })
props:AddToggle({ Name = "Safes", Flag = "PropSafes", Default = true, Callback = function()
	if Library.Flags.PropEnabled then
		setPropEsp(true)
	end
end })
props:AddToggle({ Name = "Registers", Flag = "PropRegisters", Default = true, Callback = function()
	if Library.Flags.PropEnabled then
		setPropEsp(true)
	end
end })
props:AddToggle({ Name = "Hide open / broken", Flag = "PropHideDone", Default = false })
props:AddSlider({ Name = "Max distance", Flag = "PropMaxDist", Min = 50, Max = 2000, Default = 400, Suffix = " st" })

-- Character tab (logic lives further down, after Library.Flags is bound)
local ensureStamina, applyFastPickup

local stamina = characterTab:AddSection("Stamina")
stamina:AddToggle({ Name = "Infinite stamina", Flag = "InfStamina", Default = false, Callback = function(on)
	if on then
		ensureStamina(true)
	end
end })

local pickup = characterTab:AddSection("Pickup")
pickup:AddLabel("Changes the hold time of every ProximityPrompt in the world, not only item pickups. Unconfirmed whether Criminality pickups use prompts.")
pickup:AddToggle({ Name = "Fast pickup", Flag = "FastPickup", Default = false, Callback = function() applyFastPickup() end })
pickup:AddSlider({ Name = "Hold time", Flag = "PickupHold", Min = 0, Max = 1, Default = 0, Increment = 0.05, Suffix = " s", Callback = function()
	if Library.Flags.FastPickup then
		applyFastPickup()
	end
end })

-- QoL for manual farming: shows where the nearest active (READY) safe/register is and how far,
-- so you still walk there and open it yourself — nothing here moves the character.
local nearestSection = characterTab:AddSection("Nearest target")
nearestSection:AddLabel("Reads the Safes & Registers ESP (turn it on in the ESP tab). Shows the closest one that is still READY.")
local nearestLabel = nearestSection:AddLabel("Safes & Registers ESP is off.")

-- Stats tab (read-only counters — nothing here acts for you, it only watches and reports)
local statsSection = statsTab:AddSection("This session")
local statSafes = statsSection:AddLabel("Safes opened: 0")
local statRegisters = statsSection:AddLabel("Registers opened: 0")
local statBounty = statsSection:AddLabel("Bounty gained: needs Bounty ESP on")
local statCash = statsSection:AddLabel("Cash gained: source unknown yet")
statsSection:AddButton({ Name = "Reset counters", Callback = function()
	SessionStats.Safes, SessionStats.Registers = 0, 0
	SessionStats.BountyStart, SessionStats.CashStart = nil, nil
	statSafes:SetText("Safes opened: 0")
	statRegisters:SetText("Registers opened: 0")
end })

-- Visuals tab
local chams = visuals:AddSection("Chams")
chams:AddToggle({ Name = "Enabled", Flag = "ChamsEnabled", Default = false })
chams:AddSlider({ Name = "Fill transparency", Flag = "ChamsFill", Min = 0, Max = 1, Default = 0.6, Increment = 0.05 })
chams:AddColor({ Name = "Fill color", Flag = "ChamsFillColor", Default = Color3.fromRGB(64, 156, 255) })
chams:AddColor({ Name = "Outline color", Flag = "ChamsOutlineColor", Default = Color3.fromRGB(255, 255, 255) })

local radar = visuals:AddSection("Radar")
radar:AddToggle({ Name = "Enabled", Flag = "RadarEnabled", Default = false })
radar:AddSlider({ Name = "Range", Flag = "RadarRange", Min = 100, Max = 3000, Default = 1000, Suffix = " st" })
radar:AddSlider({ Name = "Size", Flag = "RadarSize", Min = 100, Max = 260, Default = 160, Suffix = " px" })

-- Settings tab
local ACCENTS = {
	Blue = Color3.fromRGB(64, 156, 255),
	Cyan = Color3.fromRGB(40, 205, 225),
	Emerald = Color3.fromRGB(60, 210, 130),
	Amber = Color3.fromRGB(255, 170, 50),
	Crimson = Color3.fromRGB(240, 70, 80),
	Violet = Color3.fromRGB(140, 115, 255),
}
local menu = settings:AddSection("Menu")
menu:AddLabel("Tap the W bubble to open or close. Drag it to move. RightShift toggles on PC.")
menu:AddToggle({ Name = "Snow background", Flag = "SnowEnabled", Default = true })
menu:AddSlider({ Name = "Snow amount", Flag = "SnowAmount", Min = 10, Max = 120, Default = 45 })
menu:AddSlider({ Name = "Snow speed", Flag = "SnowSpeed", Min = 40, Max = 250, Default = 100, Suffix = "%" })
menu:AddDropdown({
	Name = "Accent",
	Flag = "MenuAccent",
	Options = { "Blue", "Cyan", "Emerald", "Amber", "Crimson", "Violet" },
	Default = "Blue",
	Callback = function(name) Library:SetAccent(ACCENTS[name]) end,
})
local configSection = settings:AddSection("Config")
configSection:AddLabel(Library:CanSaveConfig() and "Saves every setting to WrenchCrim/default.json in your executor's workspace folder." or "This executor has no writefile / readfile, so configs cannot be saved.")
configSection:AddButton({ Name = "Save config", Callback = function()
	local ok, err = Library:SaveConfig("default")
	Library:Notify(ok and "Config saved" or ("Save failed: " .. tostring(err)), 3, ok and "success" or "danger")
end })
configSection:AddButton({ Name = "Load config", Callback = function()
	local ok, err = Library:LoadConfig("default")
	Library:Notify(ok and "Config loaded" or ("Load failed: " .. tostring(err)), 3, ok and "success" or "danger")
end })
menu:AddButton({ Name = "Unload", Danger = true, Callback = function() Library:Unload() end })

local aimHold = Library:AddHoldButton({ Text = "AIM", Position = UDim2.new(1, -96, 0.5, -34) })

if Game.PlaceId and game.PlaceId ~= Game.PlaceId then
	Library:Notify("PlaceId differs from Game.PlaceId", 5)
end

local F = Library.Flags

----------------------------------------------------------------------
-- Character: infinite stamina
-- Mechanism taken from two public third-party Criminality scripts (khronical/SamuelHookSource and
-- mac2115/Criminality "Asteria"), NOT verified on your current build: the game's shared _G holds
-- S_Check; the 2nd upvalue of S_Check is a function whose 1st upvalue is the stamina function, which
-- returns (current, max). Hooking it to return 100, 100 gives infinite stamina.
-- Every step is checked, and a failed step is reported by name instead of silently doing nothing.
----------------------------------------------------------------------
local STAMINA_CURRENT, STAMINA_MAX = 100, 100 -- the values those scripts return
local hookedStamina = setmetatable({}, { __mode = "k" })
local lastStaminaTry = 0

local function resolveStaminaFunction()
	local getups = (typeof(getupvalues) == "function" and getupvalues) or (debug and debug.getupvalues)
	if typeof(getrenv) ~= "function" or typeof(getups) ~= "function" then
		return nil, "executor lacks getrenv / getupvalues"
	end
	local ok, fn, why = pcall(function()
		local gameG = getrenv()._G
		if type(gameG) ~= "table" then
			return nil, "the game _G is not reachable"
		end
		local sCheck = gameG.S_Check
		if type(sCheck) ~= "function" then
			return nil, "_G.S_Check is not a function (build changed?)"
		end
		local inner = getups(sCheck)[2]
		if type(inner) ~= "function" then
			return nil, "upvalue 2 of S_Check is not a function (build changed?)"
		end
		local stamina = getups(inner)[1]
		if type(stamina) ~= "function" then
			return nil, "upvalue 1 of that function is not the stamina function (build changed?)"
		end
		return stamina
	end)
	if not ok then
		return nil, tostring(fn)
	end
	return fn, why
end

local function hookStamina(fn)
	if hookedStamina[fn] then
		return true
	end
	if typeof(hookfunction) ~= "function" then
		return false, "executor lacks hookfunction"
	end
	local original
	local ok, err = pcall(function()
		-- plain Lua function on purpose: hooking a Lua closure with a C closure fails on some executors
		original = hookfunction(fn, function(...)
			if Library.Alive and F.InfStamina then
				return STAMINA_CURRENT, STAMINA_MAX
			end
			return original(...)
		end)
	end)
	if not ok then
		return false, tostring(err)
	end
	hookedStamina[fn] = true
	return true
end

ensureStamina = function(verbose)
	lastStaminaTry = os.clock()
	local fn, why = resolveStaminaFunction()
	if not fn then
		if verbose then
			Library:Notify("Infinite stamina: " .. tostring(why), 6, "warn")
		end
		return false
	end
	local ok, err = hookStamina(fn)
	if not ok then
		if verbose then
			Library:Notify("Infinite stamina: " .. tostring(err), 6, "warn")
		end
		return false
	end
	if verbose then
		Library:Notify("Infinite stamina hooked", 3, "success")
	end
	return true
end

local function stepStamina()
	-- re-check once a second: a respawn may create a new stamina function that needs hooking too
	if F.InfStamina and os.clock() - lastStaminaTry > 1 then
		ensureStamina(false)
	end
end

----------------------------------------------------------------------
-- Character: fast pickup (ProximityPrompt.HoldDuration)
-- UNCONFIRMED: that Criminality pickups are ProximityPrompts, and that no script resets the hold time.
----------------------------------------------------------------------
local promptOriginal = setmetatable({}, { __mode = "k" })
local promptConn = nil

local function patchPrompt(inst)
	if inst:IsA("ProximityPrompt") then
		if promptOriginal[inst] == nil then
			promptOriginal[inst] = inst.HoldDuration
		end
		inst.HoldDuration = F.PickupHold
	end
end

applyFastPickup = function()
	if promptConn then
		promptConn:Disconnect()
		promptConn = nil
	end
	if F.FastPickup then
		for _, inst in ipairs(workspace:GetDescendants()) do
			patchPrompt(inst)
		end
		promptConn = workspace.DescendantAdded:Connect(patchPrompt)
	else
		for prompt, original in pairs(promptOriginal) do
			if prompt.Parent then
				prompt.HoldDuration = original
			end
		end
		table.clear(promptOriginal)
	end
end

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

local function finite(v)
	return v.X == v.X and v.Y == v.Y and v.Z == v.Z
		and math.abs(v.X) < 1e6 and math.abs(v.Y) < 1e6 and math.abs(v.Z) < 1e6
end

-- Line of sight from the camera. Nearly invisible / non-queryable parts do not block (uncalibrated:
-- Criminality's own bullet rules are unknown, so this is a best guess at "would a shot get through").
local function isVisible(part, char)
	local ignore = { LocalPlayer.Character, char, Camera }
	local origin = Camera.CFrame.Position
	local dir = part.Position - origin
	for _ = 1, 5 do
		rayParams.FilterDescendantsInstances = ignore
		local hit = workspace:Raycast(origin, dir, rayParams)
		if not hit then
			return true
		end
		local inst = hit.Instance
		if inst.Transparency >= 0.95 or not inst.CanQuery then
			table.insert(ignore, inst)
		else
			return false
		end
	end
	return false
end

local PART_FALLBACK = { UpperTorso = "Torso", Torso = "UpperTorso" } -- R15 <-> R6 names

local function resolvePart(char, name)
	return char:FindFirstChild(name)
		or (PART_FALLBACK[name] and char:FindFirstChild(PART_FALLBACK[name]))
		or char:FindFirstChild("HumanoidRootPart")
end

-- cfg: { Part, FOV, Team, Wall, MaxDist, Priority }  ->  part, score  (nil when not a valid target)
local function evaluate(plr, cfg, origin, camPos)
	if plr == LocalPlayer then
		return nil
	end
	local char = plr.Character
	local hum = aliveHumanoid(char)
	if not hum then
		return nil
	end
	if cfg.Team and plr.Team ~= nil and plr.Team == LocalPlayer.Team then
		return nil
	end
	local part = resolvePart(char, cfg.Part)
	if not part then
		return nil
	end
	local pos = part.Position
	if not finite(pos) then
		return nil
	end
	local dist = (pos - camPos).Magnitude
	if dist > cfg.MaxDist then
		return nil
	end
	local screen, onScreen = Camera:WorldToViewportPoint(pos)
	if not onScreen or screen.Z <= 0 then
		return nil
	end
	local d2 = (Vector2.new(screen.X, screen.Y) - origin).Magnitude
	if d2 > cfg.FOV then
		return nil
	end
	if cfg.Wall and not isVisible(part, char) then
		return nil
	end
	local score = d2
	if cfg.Priority == "Closest distance" then
		score = dist
	elseif cfg.Priority == "Lowest health" then
		score = hum.Health
	end
	return part, score
end

local function pickTarget(cfg, origin)
	local camPos = Camera.CFrame.Position
	local bestPart, bestPlr, bestScore
	for _, plr in ipairs(Players:GetPlayers()) do
		local part, score = evaluate(plr, cfg, origin, camPos)
		if part and (not bestScore or score < bestScore) then
			bestPart, bestPlr, bestScore = part, plr, score
		end
	end
	return bestPart, bestPlr
end

local function predicted(part, seconds)
	local v = part.AssemblyLinearVelocity
	if v.X ~= v.X or v.Y ~= v.Y or v.Z ~= v.Z then -- NaN guard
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
		Priority = F[prefix .. "Priority"],
	}
end

-- Written once per frame by the render step; the hooks only READ these. The hooks must not call any
-- Instance method (FindFirstChild, GetPlayers, ...) because that overwrites the executor's saved
-- namecall method and breaks the pass-through call to the original __namecall.
local State = {
	Silent = nil, -- { part, pos }
	Cam = nil,
	CamPos = nil,
	RootPos = nil,
	RollAt = 0,
	RollOk = true,
}

----------------------------------------------------------------------
-- Silent aim hooks
----------------------------------------------------------------------
local function nearLocal(origin)
	if State.CamPos and (State.CamPos - origin).Magnitude <= ORIGIN_RADIUS then
		return true
	end
	return State.RootPos ~= nil and (State.RootPos - origin).Magnitude <= ORIGIN_RADIUS
end

-- Bug fix: the raycast/FindPartOnRay hooks used to redirect ANY ray whose origin was near the
-- player, which also caught short local probes other systems fire from the root every frame
-- (ground checks, step checks — the likely cause of crouch breaking while silent aim was on).
-- A real shot is long and points roughly forward/level; a ground probe is short and points down.
local WORLD_DOWN = Vector3.new(0, -1, 0)
local function passesRayFilter(dir)
	local len = dir.Magnitude
	if len < (F.SilentMinRayLength or 15) then
		return false -- too short to be a shot
	end
	if F.SilentIgnoreDown and len > 0.001 and dir.Unit:Dot(WORLD_DOWN) > 0.6 then
		return false -- points mostly straight down: a ground / crouch probe, not a shot
	end
	return true
end

-- Hit chance is rolled once per short window, not once per call, so one shot cannot half-redirect.
local function rollHit()
	local now = os.clock()
	if now - State.RollAt > 0.25 then
		State.RollAt = now
		State.RollOk = math.random(1, 100) <= (F.SilentHitChance or 100)
	end
	return State.RollOk
end

local hooksInstalled = false
if hasHooks then
	local ok, err = pcall(function()
		local oldIndex
		oldIndex = hookmetamethod(game, "__index", newcclosure(function(self, key)
			local s = State.Silent
			if s and self == Mouse and F.SilentMouse and Library.Alive and not checkcaller() then
				if key == "Hit" or key == "Target" or key == "UnitRay" then
					if rollHit() then
						if key == "Hit" then
							return CFrame.new(s.pos)
						elseif key == "Target" then
							return s.part
						elseif State.CamPos then
							local toTarget = s.pos - State.CamPos
							if toTarget.Magnitude > 0.001 then
								return Ray.new(State.CamPos, toTarget.Unit)
							end
						end
					end
				end
			end
			return oldIndex(self, key)
		end))

		local oldNamecall
		oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
			local method = getnamecallmethod()
			local s = State.Silent
			if s and Library.Alive and not checkcaller() then
				if self == workspace and F.SilentRaycast then
					if method == "Raycast" then
						local args = table.pack(...)
						local origin, dir = args[1], args[2]
						if typeof(origin) == "Vector3" and typeof(dir) == "Vector3" and nearLocal(origin) and passesRayFilter(dir) and rollHit() then
							local toTarget = s.pos - origin
							if toTarget.Magnitude > 0.001 then
								-- length: long enough to actually reach the target
								args[2] = toTarget.Unit * math.max(dir.Magnitude, toTarget.Magnitude + 5)
								return oldNamecall(self, table.unpack(args, 1, args.n))
							end
						end
					elseif method == "FindPartOnRay" or method == "FindPartOnRayWithIgnoreList" or method == "FindPartOnRayWithWhitelist" then
						local args = table.pack(...)
						local ray = args[1]
						if typeof(ray) == "Ray" and nearLocal(ray.Origin) and passesRayFilter(ray.Direction) and rollHit() then
							local toTarget = s.pos - ray.Origin
							if toTarget.Magnitude > 0.001 then
								args[1] = Ray.new(ray.Origin, toTarget.Unit * math.max(ray.Direction.Magnitude, toTarget.Magnitude + 5))
								return oldNamecall(self, table.unpack(args, 1, args.n))
							end
						end
					end
				elseif self == State.Cam and F.SilentCamRay and (method == "ViewportPointToRay" or method == "ScreenPointToRay") then
					local ray = oldNamecall(self, ...)
					if typeof(ray) == "Ray" and rollHit() then
						local toTarget = s.pos - ray.Origin
						if toTarget.Magnitude > 0.001 then
							return Ray.new(ray.Origin, toTarget.Unit * ray.Direction.Magnitude)
						end
					end
					return ray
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
-- Once you know the real location, replace BountyPaths with that single entry.
----------------------------------------------------------------------
local bountyFoundPath = nil -- caches whichever BountyPaths entry actually returns a number, once

local function readPath(plr, p)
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
	return nil
end

local function getBounty(plr)
	if bountyFoundPath then
		return readPath(plr, bountyFoundPath) -- cached path stopped matching (bounty cleared): no re-guessing every frame
	end
	for _, p in ipairs(BountyPaths) do
		local v = readPath(plr, p)
		if v then
			bountyFoundPath = p
			Library:Notify("Bounty source found: " .. p.kind .. " \"" .. p.name .. "\"", 4)
			return v
		end
	end
	return nil
end

local function getCash(plr)
	if cashFoundPath then
		return readPath(plr, cashFoundPath)
	end
	for _, p in ipairs(CashPaths) do
		local v = readPath(plr, p)
		if v then
			cashFoundPath = p
			Library:Notify("Cash source found: " .. p.kind .. " \"" .. p.name .. "\"", 4)
			return v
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

-- One L-shaped corner: a horizontal and a vertical bar inside a small frame.
-- (A UIStroke on a transparent frame draws a full square, not an L.)
local function corner(parent, atRight, atBottom)
	local f = new("Frame", { BackgroundTransparency = 1, BorderSizePixel = 0, Size = UDim2.fromOffset(10, 10) }, parent)
	local h = solidFrame(f, WHITE, 3)
	h.Size = UDim2.new(1, 0, 0, 2)
	h.AnchorPoint = Vector2.new(0, atBottom and 1 or 0)
	h.Position = UDim2.new(0, 0, atBottom and 1 or 0, 0)
	local v = solidFrame(f, WHITE, 3)
	v.Size = UDim2.new(0, 2, 1, 0)
	v.AnchorPoint = Vector2.new(atRight and 1 or 0, 0)
	v.Position = UDim2.new(atRight and 1 or 0, 0, 0, 0)
	return f, h, v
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

-- Generic R15 / R6 skeletons as part-name pairs. Custom Criminality rigs or cosmetic attachments
-- may not match 1:1 — verify in game before trusting it at range.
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

	e.Fill = solidFrame(container, WHITE, 1)
	e.Fill.BackgroundTransparency = 0.88
	e.BountyGlow = outlineFrame(container, 4, nil, 1)
	e.BoxOutline = outlineFrame(container, 3, nil, 2)
	e.Box, e.BoxStroke = outlineFrame(container, 1, WHITE, 2)

	local tlH, tlV, trH, trV, blH, blV, brH, brV
	e.TL, tlH, tlV = corner(container, false, false)
	e.TR, trH, trV = corner(container, true, false)
	e.BL, blH, blV = corner(container, false, true)
	e.BR, brH, brV = corner(container, true, true)
	e.CornerBars = { tlH, tlV, trH, trV, blH, blV, brH, brV }
	for _, bar in ipairs(e.CornerBars) do
		new("UIStroke", { Thickness = 1, Color = BLACK }, bar) -- dark edge so the corners read on bright maps
	end

	e.BountyTag = label(container, 12, true)
	e.BountyTag.AnchorPoint = Vector2.new(0.5, 1)
	e.BountyTag.TextColor3 = Color3.fromRGB(255, 205, 60)

	e.Name = label(container, 13, true)
	e.Name.AnchorPoint = Vector2.new(0.5, 1)
	e.Weapon = label(container, 11)
	e.Weapon.AnchorPoint = Vector2.new(0.5, 0)
	e.Dist = label(container, 11)
	e.Dist.AnchorPoint = Vector2.new(0.5, 0)
	e.HealthText = label(container, 11)
	e.HealthText.AnchorPoint = Vector2.new(0, 0.5)
	e.HealthText.TextXAlignment = Enum.TextXAlignment.Left

	e.HealthBack = solidFrame(container, BLACK, 2)
	e.Health = solidFrame(container, Color3.fromRGB(80, 255, 100), 3)
	e.Health.AnchorPoint = Vector2.new(0, 1)
	e.Tracer = solidFrame(container, WHITE, 1)
	e.Tracer.AnchorPoint = Vector2.new(0.5, 0.5)

	-- off-screen marker: a small bar placed on a ring and rotated radially (no external asset needed)
	e.Arrow = new("Frame", {
		BackgroundColor3 = WHITE,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(20, 7),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Visible = false,
	}, overlay)
	new("UICorner", { CornerRadius = UDim.new(0, 3) }, e.Arrow)
	new("UIStroke", { Thickness = 1, Color = BLACK }, e.Arrow)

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
	BackgroundColor3 = Color3.fromRGB(14, 16, 22),
	BackgroundTransparency = 0.2,
	Visible = false,
}, Library.Gui)
new("UICorner", { CornerRadius = UDim.new(1, 0) }, radarFrame)
local radarStroke = new("UIStroke", { Color = Library.Theme.Accent, Thickness = 1.5 }, radarFrame)
bindAccent(function(color) radarStroke.Color = color end)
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

----------------------------------------------------------------------
-- ESP update
----------------------------------------------------------------------
----------------------------------------------------------------------
-- Safe / register ESP (rules and state names: see PropRules / PropStateKeys, UNCONFIRMED)
----------------------------------------------------------------------
local propLayer = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) }, overlay)
local propEntries = {} -- [instance] = { inst, rule, label, flags, flagsAt }
local propConn = nil
local propSession = 0

local PROP_COLORS = {
	READY = Color3.fromRGB(80, 220, 150),
	OPEN = Color3.fromRGB(255, 200, 60),
	BROKEN = Color3.fromRGB(255, 90, 95),
	["?"] = Color3.fromRGB(150, 156, 170),
}

local function containsAny(lower, list)
	for _, piece in ipairs(list) do
		if string.find(lower, piece, 1, true) then
			return true
		end
	end
	return false
end

local function ruleFor(inst)
	if not (inst:IsA("Model") or inst:IsA("BasePart")) then
		return nil
	end
	local lower = string.lower(inst.Name)
	for _, rule in ipairs(PropRules) do
		if F[rule.Flag] and containsAny(lower, rule.Match) and not containsAny(lower, rule.Exclude) then
			return rule
		end
	end
	return nil
end

local function hasTrackedAncestor(inst)
	local parent = inst.Parent
	while parent and parent ~= workspace do
		if propEntries[parent] then
			return true
		end
		parent = parent.Parent
	end
	return false
end

local function makePropLabel()
	return new("TextLabel", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(180, 30),
		TextSize = 12,
		Font = Enum.Font.GothamBold,
		TextStrokeTransparency = 0,
		Visible = false,
	}, propLayer)
end

local function tryTrack(inst)
	if propEntries[inst] then
		return
	end
	local rule = ruleFor(inst)
	if not rule or hasTrackedAncestor(inst) or Players:GetPlayerFromCharacter(inst) then
		return
	end
	propEntries[inst] = { inst = inst, rule = rule, label = makePropLabel(), flagsAt = 0 }
end

-- Finds the boolean state flags on the object (BoolValue children, boolean Attributes, or the same inside a "Values" child).
local function findFlags(inst)
	local flags = {}
	local function nameIs(lower, keys)
		for _, key in ipairs(keys) do
			if lower == key then
				return true
			end
		end
		return false
	end
	local function check(name, ref)
		local lower = string.lower(name)
		if not flags.broken and nameIs(lower, PropStateKeys.Broken) then
			flags.broken = ref
		elseif not flags.open and nameIs(lower, PropStateKeys.Open) then
			flags.open = ref
		end
	end
	local function scanHolder(holder)
		for attrName, value in pairs(holder:GetAttributes()) do
			if typeof(value) == "boolean" then
				check(attrName, { inst = holder, attr = attrName })
			end
		end
		for _, child in ipairs(holder:GetChildren()) do
			if child:IsA("BoolValue") then
				check(child.Name, { inst = child })
			end
		end
	end
	scanHolder(inst)
	local values = inst:FindFirstChild("Values")
	if values then
		scanHolder(values)
	end
	return flags
end

local function readFlag(ref)
	if not ref or not ref.inst.Parent then
		return nil -- missing or destroyed
	end
	local v
	if ref.attr then
		v = ref.inst:GetAttribute(ref.attr)
	else
		v = ref.inst.Value
	end
	if typeof(v) == "boolean" then
		return v
	end
	return nil
end

local function propState(entry, now)
	local flags = entry.flags
	local stale = not flags
		or (not flags.broken and not flags.open)
		or (flags.broken and readFlag(flags.broken) == nil)
		or (flags.open and readFlag(flags.open) == nil)
	if stale and now - entry.flagsAt > 2 then -- re-look at most every 2 s
		entry.flags = findFlags(entry.inst)
		entry.flagsAt = now
		flags = entry.flags
	end
	if not flags or (not flags.broken and not flags.open) then
		return "?"
	end
	if readFlag(flags.broken) == true then
		return "BROKEN"
	end
	if readFlag(flags.open) == true then
		return "OPEN"
	end
	return "READY"
end

local function propPosition(inst)
	if inst:IsA("Model") then
		return inst:GetPivot().Position
	end
	return inst.Position
end

setPropEsp = function(on)
	propSession = propSession + 1
	local session = propSession
	if propConn then
		propConn:Disconnect()
		propConn = nil
	end
	for inst, entry in pairs(propEntries) do
		entry.label:Destroy()
		propEntries[inst] = nil
	end
	if not on then
		return
	end
	propConn = workspace.DescendantAdded:Connect(tryTrack)
	task.spawn(function() -- existing objects, spread over frames so it never hitches
		local count = 0
		for _, inst in ipairs(workspace:GetDescendants()) do
			if not Library.Alive or session ~= propSession then
				return
			end
			tryTrack(inst)
			count = count + 1
			if count % 400 == 0 then
				task.wait()
			end
		end
		if Library.Alive and session == propSession and not next(propEntries) then
			Library:Notify("Safes & Registers: 0 objects matched the name guesses (\"safe\" / \"register\"). The real object names are still unknown — rename the guesses in PropRules once you have them.", 7, "warn")
		end
	end)
end

local function updateProps()
	if not F.PropEnabled then
		return
	end
	local camPos = State.CamPos
	local now = os.clock()
	for inst, entry in pairs(propEntries) do
		local label = entry.label
		if not inst:IsDescendantOf(workspace) then
			label:Destroy()
			propEntries[inst] = nil
		elseif not F[entry.rule.Flag] then
			label.Visible = false
		else
			local pos = propPosition(inst)
			local dist = (pos - camPos).Magnitude
			local screen, onScreen = Camera:WorldToViewportPoint(pos)
			local state = propState(entry, now)
			local done = state == "OPEN" or state == "BROKEN"

			-- Stats tab counter: count a transition into OPEN/BROKEN exactly once per object.
			if done and entry.lastState ~= "OPEN" and entry.lastState ~= "BROKEN" and entry.lastState ~= nil then
				if entry.rule.Label == "Safe" then
					SessionStats.Safes = SessionStats.Safes + 1
				elseif entry.rule.Label == "Register" then
					SessionStats.Registers = SessionStats.Registers + 1
				end
			end
			entry.lastState = state

			if not finite(pos) or dist > F.PropMaxDist or not onScreen or screen.Z <= 0 or (F.PropHideDone and done) then
				label.Visible = false
			else
				label.Visible = true
				label.Position = UDim2.fromOffset(screen.X, screen.Y)
				label.Text = entry.rule.Label .. "  [" .. state .. "]\n" .. math.floor(dist + 0.5) .. " st"
				label.TextColor3 = PROP_COLORS[state]
			end
		end
	end
end

local function hideEsp(e)
	e.Container.Visible = false
	e.Arrow.Visible = false
end

-- Bug fix: the box used to assume standing height (root + 2.8 up / - 3.2 down). Crouching (or any
-- pose that changes the rig's vertical extent) made the box sit wrong and visibly "jitter" relative
-- to the model as it moved in and out of crouch. GetBoundingBox reads the model's real current
-- extents each frame, so the box tracks crouch/stand correctly; it falls back to the old fixed
-- offsets only if GetBoundingBox is unavailable or returns something degenerate.
local function characterTopBottom(char, root)
	local ok, cf, size = pcall(function() return char:GetBoundingBox() end)
	if ok and size and size.Y > 0.5 then
		local halfY = size.Y / 2
		return cf.Position + Vector3.new(0, halfY, 0), cf.Position - Vector3.new(0, halfY, 0)
	end
	return root.Position + Vector3.new(0, 2.8, 0), root.Position - Vector3.new(0, 3.2, 0)
end

local function updateEsp(plr, e)
	local char = plr.Character
	local hum = aliveHumanoid(char)
	local root = hum and char:FindFirstChild("HumanoidRootPart")

	local bountyValue = F.BountyEnabled and getBounty(plr) or nil
	local hasBounty = bountyValue ~= nil and bountyValue >= F.BountyMin

	if not root or not finite(root.Position) then
		hideEsp(e)
		e.Highlight.Enabled = false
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
		hideEsp(e)
		return
	end

	-- Box extents from the character's real current bounding box (tracks crouch/stand correctly).
	local topWorld, bottomWorld = characterTopBottom(char, root)
	local top = Camera:WorldToViewportPoint(topWorld)
	local bottom = Camera:WorldToViewportPoint(bottomWorld)
	local vp = Camera.ViewportSize
	local inFront = top.Z > 0 and bottom.Z > 0
	local h = math.abs(bottom.Y - top.Y)
	local w = h * 0.55
	local y = math.min(top.Y, bottom.Y)
	local x = top.X - w / 2
	local onScreen = inFront
		and top.X == top.X and y == y
		and (x + w >= 0) and (x <= vp.X)
		and (y + h >= 0) and (y <= vp.Y) -- any overlap with the viewport counts, not just the head point

	local healthFrac = math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
	local color = (healthFrac < 0.3) and F.EspLowColor or F.EspColor
	if hasBounty then
		color = F.BountyColor
	end

	-- off-screen marker on a ring around the screen center, pointing toward the target
	if F.EspArrows and not onScreen then
		local rel = Camera.CFrame:VectorToObjectSpace(root.Position - Camera.CFrame.Position) -- X right, Y up, Z back
		local screenDir = Vector2.new(rel.X, -rel.Y)
		if screenDir.Magnitude < 0.001 then
			screenDir = Vector2.new(0, rel.Z > 0 and 1 or -1) -- dead behind / dead ahead
		end
		screenDir = screenDir.Unit
		local center = vp / 2
		local ringRadius = math.min(vp.X, vp.Y) / 2 - 40
		e.Arrow.Position = UDim2.fromOffset(center.X + screenDir.X * ringRadius, center.Y + screenDir.Y * ringRadius)
		e.Arrow.Rotation = math.deg(math.atan2(screenDir.Y, screenDir.X))
		e.Arrow.BackgroundColor3 = color
		e.Arrow.Visible = true
	else
		e.Arrow.Visible = false
	end

	if not onScreen then
		e.Container.Visible = false
		return
	end
	e.Container.Visible = true

	local style = F.EspBoxStyle
	local showBox = F.EspEnabled and style ~= "Off"
	local full, corners = showBox and style == "Full", showBox and style == "Corner"
	e.Box.Visible, e.BoxOutline.Visible = full, full
	e.TL.Visible, e.TR.Visible, e.BL.Visible, e.BR.Visible = corners, corners, corners, corners

	e.Fill.Visible = F.EspFill and showBox
	if e.Fill.Visible then
		e.Fill.Position, e.Fill.Size = UDim2.fromOffset(x, y), UDim2.fromOffset(w, h)
		e.Fill.BackgroundColor3 = color
	end

	if full then
		local pos, size = UDim2.fromOffset(x, y), UDim2.fromOffset(w, h)
		e.Box.Position, e.Box.Size, e.BoxStroke.Color = pos, size, color
		e.BoxOutline.Position, e.BoxOutline.Size = pos, size
	elseif corners then
		local cs = math.clamp(w * 0.3, 6, 16)
		e.TL.Position, e.TL.Size = UDim2.fromOffset(x, y), UDim2.fromOffset(cs, cs)
		e.TR.Position, e.TR.Size = UDim2.fromOffset(x + w - cs, y), UDim2.fromOffset(cs, cs)
		e.BL.Position, e.BL.Size = UDim2.fromOffset(x, y + h - cs), UDim2.fromOffset(cs, cs)
		e.BR.Position, e.BR.Size = UDim2.fromOffset(x + w - cs, y + h - cs), UDim2.fromOffset(cs, cs)
		for _, bar in ipairs(e.CornerBars) do
			bar.BackgroundColor3 = color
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
		e.BountyTag.Text = "BOUNTY " .. tostring(bountyValue)
		e.BountyTag.Position = UDim2.fromOffset(top.X, y - 32)
	end

	-- above the box: bounty tag (if any), then the name; under the box: weapon, then distance.
	e.BountyTag.Position = UDim2.fromOffset(top.X, y - (F.EspName and 19 or 4))

	e.Name.Visible = F.EspName
	if F.EspName then
		e.Name.Text, e.Name.TextColor3 = plr.DisplayName, WHITE
		e.Name.Position = UDim2.fromOffset(top.X, y - 4)
	end

	local lineY = y + h + 3
	e.Weapon.Visible = F.EspWeapon
	if F.EspWeapon then
		local tool = char:FindFirstChildOfClass("Tool")
		e.Weapon.Text = tool and tool.Name or "Unarmed"
		e.Weapon.TextColor3 = tool and Color3.fromRGB(235, 235, 245) or Color3.fromRGB(150, 156, 170)
		e.Weapon.Position = UDim2.fromOffset(top.X, lineY)
		lineY = lineY + 13
	end

	e.Dist.Visible = F.EspDistance
	if F.EspDistance then
		e.Dist.Text = string.format("%d st", math.floor(dist + 0.5))
		e.Dist.TextColor3 = Color3.fromRGB(170, 178, 195)
		e.Dist.Position = UDim2.fromOffset(top.X, lineY)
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
	if F.EspSkeleton and F.EspEnabled then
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
				local pa = Camera:WorldToViewportPoint(a.Position)
				local pb = Camera:WorldToViewportPoint(b.Position)
				if pa.Z > 0 and pb.Z > 0 then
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

	e.Tracer.Visible = F.EspTracer and F.EspEnabled
	if e.Tracer.Visible then
		local originY = vp.Y
		if F.EspTracerOrigin == "Center" then
			originY = vp.Y / 2
		elseif F.EspTracerOrigin == "Top" then
			originY = 0
		end
		local a, b = Vector2.new(vp.X / 2, originY), Vector2.new(top.X, y + h)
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
-- Stats tab: read-only session counters (manual-farming QoL, no automation)
----------------------------------------------------------------------
local function updateStats()
	statSafes:SetText("Safes opened: " .. SessionStats.Safes)
	statRegisters:SetText("Registers opened: " .. SessionStats.Registers)

	if F.BountyEnabled then
		local myBounty = getBounty(LocalPlayer)
		if myBounty then
			SessionStats.BountyStart = SessionStats.BountyStart or myBounty
			statBounty:SetText(string.format("Bounty gained: %+d (now %d)", myBounty - SessionStats.BountyStart, myBounty))
		else
			statBounty:SetText("Bounty gained: source not found yet")
		end
	else
		statBounty:SetText("Bounty gained: needs Bounty ESP on (ESP tab)")
	end

	local myCash = getCash(LocalPlayer)
	if myCash then
		SessionStats.CashStart = SessionStats.CashStart or myCash
		statCash:SetText(string.format("Cash gained: %+d (now %d)", myCash - SessionStats.CashStart, myCash))
	else
		statCash:SetText("Cash gained: source unknown yet (none of the guessed leaderstat names matched)")
	end

	-- Nearest active (READY) safe / register: a compass readout only — you still walk there and
	-- open it yourself, nothing here moves the character. That is the line between this and autofarm.
	if not F.PropEnabled then
		nearestLabel:SetText("Safes & Registers ESP is off.")
		return
	end
	local camPos = State.CamPos
	if not camPos then
		return
	end
	local bestDist, bestInst, bestRule
	for inst, entry in pairs(propEntries) do
		if F[entry.rule.Flag] and entry.lastState == "READY" and inst:IsDescendantOf(workspace) then
			local dist = (propPosition(inst) - camPos).Magnitude
			if not bestDist or dist < bestDist then
				bestDist, bestInst, bestRule = dist, inst, entry.rule
			end
		end
	end
	if not bestInst then
		nearestLabel:SetText("No READY safe / register tracked right now.")
		return
	end
	local rel = Camera.CFrame:PointToObjectSpace(propPosition(bestInst)) -- X right, Z back
	local bearing = math.deg(math.atan2(rel.X, -rel.Z))
	local dir
	if bearing > -30 and bearing < 30 then
		dir = "ahead"
	elseif bearing >= 30 and bearing < 150 then
		dir = "to your right"
	elseif bearing <= -30 and bearing > -150 then
		dir = "to your left"
	else
		dir = "behind you"
	end
	nearestLabel:SetText(string.format("%s READY — %d st %s", bestRule.Label, math.floor(bestDist + 0.5), dir))
end

----------------------------------------------------------------------
-- Main loop
----------------------------------------------------------------------
local STEP_NAME = "WrenchCrimStep"
local lockedPlayer = nil -- aimbot sticky target

pcall(function() RunService:UnbindFromRenderStep(STEP_NAME) end) -- clear a leftover bind from a previous run

RunService:BindToRenderStep(STEP_NAME, Enum.RenderPriority.Camera.Value + 1, function(dt)
	if not Library.Alive then
		return
	end
	Camera = workspace.CurrentCamera
	if not Camera then
		return
	end

	-- cached for the hooks (they must not query instances themselves)
	State.Cam = Camera
	State.CamPos = Camera.CFrame.Position
	local myChar = LocalPlayer.Character
	local myRoot = myChar and myChar:FindFirstChild("HumanoidRootPart")
	State.RootPos = myRoot and myRoot.Position or nil

	local origin = aimOrigin()
	local holdMode = F.AimMode == "Hold button"
	aimHold:SetVisible(F.AimEnabled and holdMode)

	setCircle(aimCircle, aimStroke, F.AimEnabled and F.AimShowFOV, origin, F.AimFOV, F.AimFOVColor)
	setCircle(silentCircle, silentStroke, F.SilentEnabled and F.SilentShowFOV, origin, F.SilentFOV, F.SilentFOVColor)

	-- aimbot (camera lerp, frame-rate independent)
	local aimActive = F.AimEnabled and (not holdMode or aimHold:IsDown() or aimKey:IsDown())
	if aimActive then
		local cfg = cfgFor("Aim")
		local part, plr
		if F.AimSticky and lockedPlayer then
			local relaxed = cfgFor("Aim")
			relaxed.FOV = relaxed.FOV * 1.5 -- hysteresis: a locked target survives a slightly wider circle
			part = evaluate(lockedPlayer, relaxed, origin, State.CamPos)
			plr = part and lockedPlayer or nil
		end
		if not part then
			part, plr = pickTarget(cfg, origin)
		end
		lockedPlayer = F.AimSticky and plr or nil

		if part then
			local camPos = State.CamPos
			local aimPos = predicted(part, F.AimPrediction)
			local dir = aimPos - camPos
			-- lookAt degenerates when the target is straight above / below the camera
			if dir.Magnitude > 0.001 and math.abs(dir.Unit.Y) < 0.995 then
				local goal = CFrame.lookAt(camPos, aimPos)
				-- Strength: fraction of the remaining angle closed per 1/60 s (frame-rate independent).
				-- Max turn speed: hard cap in degrees per second, so it can never snap.
				local angle = math.acos(math.clamp(Camera.CFrame.LookVector:Dot(dir.Unit), -1, 1))
				if angle > 1e-4 then
					local wanted = angle * (1 - (1 - F.AimStrength / 100) ^ (dt * 60))
					local capped = math.min(wanted, math.rad(F.AimMaxSpeed) * dt)
					Camera.CFrame = Camera.CFrame:Lerp(goal, math.clamp(capped / angle, 0, 1))
				end
			end
		end
	else
		lockedPlayer = nil
	end

	-- silent aim target (cached for the hooks)
	if F.SilentEnabled and hooksInstalled then
		local part = pickTarget(cfgFor("Silent"), origin)
		State.Silent = part and { part = part, pos = predicted(part, F.SilentPrediction) } or nil
	else
		State.Silent = nil
	end

	stepStamina()

	for plr, e in pairs(espEntries) do
		updateEsp(plr, e)
	end
	updateRadar()
	updateProps()
	updateStats()
end)

Library:OnUnload(function()
	RunService:UnbindFromRenderStep(STEP_NAME)
	State.Silent = nil -- hooks stay installed but pass everything through (Library.Alive == false)
	F.FastPickup = false
	applyFastPickup() -- restores the original hold times and disconnects the listener
	setPropEsp(false)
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
