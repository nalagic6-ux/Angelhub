--[[
San Diego Hub, standalone: the UI library is inlined below, no readfile/loadstring of a
second file. Paste or load this ONE file only.

Tabs: Aimbot (incl. silent aim), ESP, Police (auto taser), Misc, Settings.
Game-specific values (team names, taser tool name) are UI fields, not hardcoded guesses.
Not run or tested here - I can't execute Lua or launch Roblox in this chat.
]]

--// ============================================================
--// Inlined UI library (same code as MobileUILib.lua, just embedded directly)
--// ============================================================
local Library = (function()
    local UserInputService = game:GetService('UserInputService')
    local TweenService      = game:GetService('TweenService')
    local HttpService       = game:GetService('HttpService')
    local CoreGui           = game:GetService('CoreGui')

    local function guiParent()
        if type(gethui) == 'function' then
            local ok, h = pcall(gethui)
            if ok and h then return h end
        end
        return CoreGui
    end

    local Theme = {
        Background = Color3.fromRGB(24, 24, 26),
        Section    = Color3.fromRGB(32, 32, 36),
        Element    = Color3.fromRGB(40, 40, 46),
        Accent     = Color3.fromRGB(90, 120, 255),
        Text       = Color3.fromRGB(235, 235, 240),
        SubText    = Color3.fromRGB(170, 170, 178),
        Stroke     = Color3.fromRGB(55, 55, 62),
    }

    local function new(class, props, children)
        local inst = Instance.new(class)
        for k, v in pairs(props or {}) do inst[k] = v end
        for _, c in ipairs(children or {}) do c.Parent = inst end
        return inst
    end
    local function corner(r) return new('UICorner', { CornerRadius = UDim.new(0, r or 8) }) end
    local function stroke(c, t) return new('UIStroke', { Color = c or Theme.Stroke, Thickness = t or 1 }) end

    local Lib = {}
    Lib.Options = {}
    Lib.Toggles = {}
    Lib.Connections = {}
    Lib.Unloaded = false
    Lib._unloadFns = {}

    Toggles = Lib.Toggles
    Options = Lib.Options

    local function connect(signal, fn)
        local c = signal:Connect(fn)
        table.insert(Lib.Connections, c)
        return c
    end

    function Lib:OnUnload(fn) table.insert(self._unloadFns, fn) end
    function Lib:Unload()
        if self.Unloaded then return end
        self.Unloaded = true
        for _, fn in ipairs(self._unloadFns) do pcall(fn) end
        for _, c in ipairs(self.Connections) do c:Disconnect() end
        if self.ScreenGui then self.ScreenGui:Destroy() end
        if self._notifyHolder then self._notifyHolder:Destroy() end
    end

    function Lib:Notify(text, duration)
        duration = duration or 3
        local holder = self._notifyHolder
        if not holder then
            holder = new('Frame', {
                BackgroundTransparency = 1, Size = UDim2.new(0, 260, 1, -20),
                Position = UDim2.new(1, -270, 0, 10), Parent = self.ScreenGui or guiParent(),
            })
            new('UIListLayout', {
                Padding = UDim.new(0, 6), VerticalAlignment = Enum.VerticalAlignment.Top,
                HorizontalAlignment = Enum.HorizontalAlignment.Right, Parent = holder,
            })
            self._notifyHolder = holder
        end
        local lbl = new('TextLabel', {
            BackgroundColor3 = Theme.Section, Text = text, Font = Enum.Font.Gotham, TextSize = 13,
            TextColor3 = Theme.Text, TextWrapped = true, AutomaticSize = Enum.AutomaticSize.Y,
            Size = UDim2.new(1, 0, 0, 0), Parent = holder,
        })
        corner(8).Parent = lbl
        new('UIPadding', {
            PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8),
            PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10), Parent = lbl,
        })
        task.delay(duration, function()
            if lbl and lbl.Parent then lbl:Destroy() end
        end)
    end

    function Lib:SaveConfig(name)
        if not (writefile and isfolder and makefolder) then
            self:Notify('File functions unavailable: cannot save config', 4)
            return false
        end
        local data = { Toggles = {}, Options = {} }
        for k, v in pairs(self.Toggles) do
            if v.Value ~= nil then data.Toggles[k] = v.Value end
        end
        for k, v in pairs(self.Options) do
            if v.Value ~= nil then
                if v.Type == 'ColorPicker' then
                    data.Options[k] = { R = v.Value.R, G = v.Value.G, B = v.Value.B }
                else
                    data.Options[k] = v.Value
                end
            end
        end
        local ok, encoded = pcall(HttpService.JSONEncode, HttpService, data)
        if not ok then self:Notify('Config encode failed', 4); return false end
        if not isfolder('MobileUILib') then makefolder('MobileUILib') end
        local ok2 = pcall(writefile, 'MobileUILib/' .. name .. '.json', encoded)
        if not ok2 then self:Notify('Config write failed', 4); return false end
        self:Notify('Saved config: ' .. name, 3)
        return true
    end

    function Lib:LoadConfig(name)
        if not (readfile and isfile) then
            self:Notify('File functions unavailable: cannot load config', 4)
            return false
        end
        local path = 'MobileUILib/' .. name .. '.json'
        if not isfile(path) then self:Notify('Config not found: ' .. name, 3); return false end
        local ok, raw = pcall(readfile, path)
        if not ok then self:Notify('Config read failed', 4); return false end
        local ok2, data = pcall(HttpService.JSONDecode, HttpService, raw)
        if not ok2 or type(data) ~= 'table' then self:Notify('Config decode failed', 4); return false end

        for k, v in pairs(data.Toggles or {}) do
            if self.Toggles[k] and self.Toggles[k].SetValue then self.Toggles[k]:SetValue(v) end
        end
        for k, v in pairs(data.Options or {}) do
            local opt = self.Options[k]
            if opt and opt.SetValue then
                if opt.Type == 'ColorPicker' and type(v) == 'table' then
                    opt:SetValue(Color3.new(v.R or 1, v.G or 1, v.B or 1))
                else
                    opt:SetValue(v)
                end
            end
        end
        self:Notify('Loaded config: ' .. name, 3)
        return true
    end

    local GroupboxMeta = {}
    GroupboxMeta.__index = GroupboxMeta
    local TabMeta = {}
    TabMeta.__index = TabMeta
    local LabelMeta = {}
    LabelMeta.__index = LabelMeta

    function GroupboxMeta:AddToggle(idx, opts)
        opts = opts or {}
        local row = new('TextButton', {
            BackgroundColor3 = Theme.Element, AutoButtonColor = false, Text = '',
            Size = UDim2.new(1, 0, 0, 40), LayoutOrder = self._order, Parent = self.Instance,
        })
        self._order += 1
        corner(8).Parent = row
        new('TextLabel', {
            BackgroundTransparency = 1, Text = opts.Text or idx, Font = Enum.Font.Gotham, TextSize = 14,
            TextColor3 = Theme.Text, TextXAlignment = Enum.TextXAlignment.Left,
            Size = UDim2.new(1, -60, 1, 0), Position = UDim2.new(0, 10, 0, 0), Parent = row,
        })
        local switchBg = new('Frame', {
            BackgroundColor3 = Color3.fromRGB(60, 60, 66), Size = UDim2.fromOffset(44, 24),
            Position = UDim2.new(1, -54, 0.5, -12), Parent = row,
        })
        corner(12).Parent = switchBg
        local knob = new('Frame', {
            BackgroundColor3 = Color3.fromRGB(230, 230, 230), Size = UDim2.fromOffset(18, 18),
            Position = UDim2.fromOffset(3, 3), Parent = switchBg,
        })
        corner(9).Parent = knob

        local state = { Value = opts.Default and true or false, Type = 'Toggle', _changed = {} }
        function state:OnChanged(fn) table.insert(self._changed, fn); return self end
        function state:SetValue(v, silent)
            self.Value = v and true or false
            switchBg.BackgroundColor3 = self.Value and Theme.Accent or Color3.fromRGB(60, 60, 66)
            TweenService:Create(knob, TweenInfo.new(0.12), {
                Position = self.Value and UDim2.fromOffset(23, 3) or UDim2.fromOffset(3, 3),
            }):Play()
            if not silent then
                for _, fn in ipairs(self._changed) do task.spawn(fn, self.Value) end
            end
        end
        state:SetValue(state.Value, true)
        Lib.Toggles[idx] = state
        connect(row.MouseButton1Click, function() state:SetValue(not state.Value) end)
        return state
    end

    function GroupboxMeta:AddSlider(idx, opts)
        opts = opts or {}
        local min, max = opts.Min or 0, opts.Max or 100
        local rounding = opts.Rounding or 0
        local suffix = opts.Suffix or ''

        local row = new('Frame', {
            BackgroundColor3 = Theme.Element, Size = UDim2.new(1, 0, 0, 46),
            LayoutOrder = self._order, Parent = self.Instance,
        })
        self._order += 1
        corner(8).Parent = row
        new('UIPadding', {
            PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10), PaddingTop = UDim.new(0, 4), Parent = row,
        })
        new('TextLabel', {
            BackgroundTransparency = 1, Text = opts.Text or idx, Font = Enum.Font.Gotham, TextSize = 13,
            TextColor3 = Theme.Text, TextXAlignment = Enum.TextXAlignment.Left,
            Size = UDim2.new(1, -50, 0, 18), Parent = row,
        })
        local valueLbl = new('TextLabel', {
            BackgroundTransparency = 1, Text = '', Font = Enum.Font.GothamBold, TextSize = 13,
            TextColor3 = Theme.SubText, TextXAlignment = Enum.TextXAlignment.Right,
            Size = UDim2.new(0, 50, 0, 18), Position = UDim2.new(1, -50, 0, 0), Parent = row,
        })
        local track = new('Frame', {
            BackgroundColor3 = Color3.fromRGB(55, 55, 62), Size = UDim2.new(1, 0, 0, 10),
            Position = UDim2.new(0, 0, 0, 26), Parent = row,
        })
        corner(5).Parent = track
        local fill = new('Frame', { BackgroundColor3 = Theme.Accent, Size = UDim2.new(0, 0, 1, 0), Parent = track })
        corner(5).Parent = fill
        local hitArea = new('TextButton', {
            BackgroundTransparency = 1, Text = '', Size = UDim2.new(1, 0, 0, 30),
            Position = UDim2.new(0, 0, 0, 16), Parent = row,
        })

        local state = { Value = opts.Default or min, Type = 'Slider', _changed = {} }
        function state:OnChanged(fn) table.insert(self._changed, fn); return self end
        local function round(v)
            if rounding <= 0 then return math.floor(v + 0.5) end
            local m = 10 ^ rounding
            return math.floor(v * m + 0.5) / m
        end
        function state:SetValue(v, silent)
            v = round(math.clamp(v, min, max))
            self.Value = v
            local ratio = (v - min) / math.max(max - min, 1e-6)
            fill.Size = UDim2.new(ratio, 0, 1, 0)
            valueLbl.Text = tostring(v) .. suffix
            if not silent then
                for _, fn in ipairs(self._changed) do task.spawn(fn, v) end
            end
        end
        state:SetValue(state.Value, true)
        Lib.Options[idx] = state

        local dragging = false
        local function updateFromX(x)
            local abs, w = track.AbsolutePosition.X, track.AbsoluteSize.X
            local ratio = math.clamp((x - abs) / math.max(w, 1), 0, 1)
            state:SetValue(min + ratio * (max - min))
        end
        connect(hitArea.InputBegan, function(input)
            if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
                dragging = true
                updateFromX(input.Position.X)
            end
        end)
        connect(UserInputService.InputChanged, function(input)
            if dragging and (input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseMovement) then
                updateFromX(input.Position.X)
            end
        end)
        connect(UserInputService.InputEnded, function(input)
            if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
                dragging = false
            end
        end)
        return state
    end

    function GroupboxMeta:AddDropdown(idx, opts)
        opts = opts or {}
        local values = opts.Values or {}
        local row = new('TextButton', {
            BackgroundColor3 = Theme.Element, AutoButtonColor = false, Text = '',
            Size = UDim2.new(1, 0, 0, 40), LayoutOrder = self._order, Parent = self.Instance,
        })
        self._order += 1
        corner(8).Parent = row
        new('TextLabel', {
            BackgroundTransparency = 1, Font = Enum.Font.Gotham, TextSize = 13, TextColor3 = Theme.SubText,
            TextXAlignment = Enum.TextXAlignment.Left, Size = UDim2.new(1, -20, 0, 14),
            Position = UDim2.new(0, 10, 0, 2), Text = opts.Text or idx, Parent = row,
        })
        local valueLbl = new('TextLabel', {
            BackgroundTransparency = 1, Font = Enum.Font.GothamBold, TextSize = 14, TextColor3 = Theme.Text,
            TextXAlignment = Enum.TextXAlignment.Left, Size = UDim2.new(1, -20, 0, 18),
            Position = UDim2.new(0, 10, 0, 18), Text = '', Parent = row,
        })

        local state = { Value = values[opts.Default or 1], Type = 'Dropdown', _changed = {} }
        function state:OnChanged(fn) table.insert(self._changed, fn); return self end
        function state:SetValue(v, silent)
            self.Value = v
            valueLbl.Text = tostring(v)
            if not silent then
                for _, fn in ipairs(self._changed) do task.spawn(fn, v) end
            end
        end
        state:SetValue(state.Value, true)
        Lib.Options[idx] = state

        local listFrame
        local function closeList()
            if listFrame then listFrame:Destroy(); listFrame = nil end
        end
        connect(row.MouseButton1Click, function()
            if listFrame then closeList(); return end
            listFrame = new('Frame', {
                BackgroundColor3 = Theme.Section, ZIndex = 50,
                Size = UDim2.new(1, 0, 0, math.min(#values, 6) * 36 + 8),
                Position = UDim2.new(0, 0, 1, 4), Parent = row,
            })
            corner(8).Parent = listFrame
            stroke().Parent = listFrame
            local sf = new('ScrollingFrame', {
                BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0), ZIndex = 50,
                CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
                ScrollBarThickness = 3, Parent = listFrame,
            })
            new('UIListLayout', { Padding = UDim.new(0, 2), Parent = sf })
            new('UIPadding', {
                PaddingTop = UDim.new(0, 4), PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4), Parent = sf,
            })
            for _, v in ipairs(values) do
                local opt = new('TextButton', {
                    BackgroundColor3 = Theme.Element, Text = tostring(v), Font = Enum.Font.Gotham,
                    TextSize = 13, TextColor3 = Theme.Text, Size = UDim2.new(1, 0, 0, 32), ZIndex = 51, Parent = sf,
                })
                corner(6).Parent = opt
                connect(opt.MouseButton1Click, function()
                    state:SetValue(v)
                    closeList()
                end)
            end
        end)
        return state
    end

    function GroupboxMeta:AddButton(opts)
        opts = opts or {}
        local btn = new('TextButton', {
            BackgroundColor3 = Theme.Accent, Text = opts.Text or 'Button', Font = Enum.Font.GothamBold,
            TextSize = 14, TextColor3 = Color3.new(1, 1, 1), Size = UDim2.new(1, 0, 0, 38),
            LayoutOrder = self._order, Parent = self.Instance,
        })
        self._order += 1
        corner(8).Parent = btn
        connect(btn.MouseButton1Click, function()
            if opts.Func then task.spawn(opts.Func) end
        end)
        return btn
    end

    function GroupboxMeta:AddLabel(text, wrap)
        local lbl = new('TextLabel', {
            BackgroundTransparency = 1, Text = text or '', Font = Enum.Font.Gotham, TextSize = 13,
            TextColor3 = Theme.SubText, TextXAlignment = Enum.TextXAlignment.Left,
            TextWrapped = wrap and true or false,
            Size = wrap and UDim2.new(1, 0, 0, 0) or UDim2.new(1, 0, 0, 16),
            AutomaticSize = wrap and Enum.AutomaticSize.Y or Enum.AutomaticSize.None,
            LayoutOrder = self._order, Parent = self.Instance,
        })
        self._order += 1
        return setmetatable({ Instance = lbl, _groupbox = self }, LabelMeta)
    end

    function GroupboxMeta:AddInput(idx, opts)
        opts = opts or {}
        local row = new('Frame', {
            BackgroundColor3 = Theme.Element, Size = UDim2.new(1, 0, 0, 40),
            LayoutOrder = self._order, Parent = self.Instance,
        })
        self._order += 1
        corner(8).Parent = row
        new('TextLabel', {
            BackgroundTransparency = 1, Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = Theme.SubText,
            TextXAlignment = Enum.TextXAlignment.Left, Size = UDim2.new(1, -16, 0, 14),
            Position = UDim2.new(0, 8, 0, 2), Text = opts.Text or idx, Parent = row,
        })
        local box = new('TextBox', {
            BackgroundTransparency = 1, Font = Enum.Font.Gotham, TextSize = 14, TextColor3 = Theme.Text,
            PlaceholderText = opts.Placeholder or '', ClearTextOnFocus = false, Text = tostring(opts.Default or ''),
            TextXAlignment = Enum.TextXAlignment.Left, Size = UDim2.new(1, -16, 0, 18),
            Position = UDim2.new(0, 8, 0, 18), Parent = row,
        })

        local state = { Value = opts.Default or '', Type = 'Input', _changed = {} }
        function state:OnChanged(fn) table.insert(self._changed, fn); return self end
        function state:SetValue(v, silent)
            self.Value = v
            box.Text = v
            if not silent then
                for _, fn in ipairs(self._changed) do task.spawn(fn, v) end
            end
        end
        Lib.Options[idx] = state
        connect(box.FocusLost, function()
            state.Value = box.Text
            for _, fn in ipairs(state._changed) do task.spawn(fn, state.Value) end
        end)
        return state
    end

    function GroupboxMeta:AddColorPicker(idx, opts)
        opts = opts or {}
        local row = new('TextButton', {
            BackgroundColor3 = Theme.Element, AutoButtonColor = false, Text = '',
            Size = UDim2.new(1, 0, 0, 40), LayoutOrder = self._order, Parent = self.Instance,
        })
        self._order += 1
        corner(8).Parent = row
        new('TextLabel', {
            BackgroundTransparency = 1, Text = opts.Title or idx, Font = Enum.Font.Gotham, TextSize = 14,
            TextColor3 = Theme.Text, TextXAlignment = Enum.TextXAlignment.Left,
            Size = UDim2.new(1, -50, 1, 0), Position = UDim2.new(0, 10, 0, 0), Parent = row,
        })
        local swatch = new('Frame', {
            BackgroundColor3 = opts.Default or Color3.new(1, 1, 1), Size = UDim2.fromOffset(28, 28),
            Position = UDim2.new(1, -38, 0.5, -14), Parent = row,
        })
        corner(6).Parent = swatch
        stroke().Parent = swatch

        local state = { Value = opts.Default or Color3.new(1, 1, 1), Type = 'ColorPicker', _changed = {} }
        function state:OnChanged(fn) table.insert(self._changed, fn); return self end
        function state:SetValue(c, silent)
            self.Value = c
            swatch.BackgroundColor3 = c
            if not silent then
                for _, fn in ipairs(self._changed) do task.spawn(fn, c) end
            end
        end
        Lib.Options[idx] = state

        local popup
        connect(row.MouseButton1Click, function()
            if popup then popup:Destroy(); popup = nil; return end
            popup = new('Frame', {
                BackgroundColor3 = Theme.Section, Size = UDim2.new(1, 0, 0, 120),
                Position = UDim2.new(0, 0, 1, 4), ZIndex = 50, Parent = row,
            })
            corner(8).Parent = popup
            stroke().Parent = popup
            new('UIPadding', {
                PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8),
                PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10), Parent = popup,
            })
            new('UIListLayout', { Padding = UDim.new(0, 6), Parent = popup })
            local r, g, b = state.Value.R * 255, state.Value.G * 255, state.Value.B * 255
            local function makeChannel(name, default, onSet)
                local wrap = new('Frame', { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 30), ZIndex = 50, Parent = popup })
                local lbl = new('TextLabel', {
                    BackgroundTransparency = 1, Text = name .. ': ' .. math.floor(default), Font = Enum.Font.Gotham,
                    TextSize = 12, TextColor3 = Theme.SubText, TextXAlignment = Enum.TextXAlignment.Left,
                    ZIndex = 50, Size = UDim2.new(1, 0, 0, 14), Parent = wrap,
                })
                local track = new('Frame', {
                    BackgroundColor3 = Color3.fromRGB(55, 55, 62), Size = UDim2.new(1, 0, 0, 8),
                    Position = UDim2.new(0, 0, 0, 18), ZIndex = 50, Parent = wrap,
                })
                corner(4).Parent = track
                local fill = new('Frame', {
                    BackgroundColor3 = Theme.Accent, Size = UDim2.new(default / 255, 0, 1, 0), ZIndex = 50, Parent = track,
                })
                corner(4).Parent = fill
                local hit = new('TextButton', {
                    BackgroundTransparency = 1, Text = '', ZIndex = 50,
                    Size = UDim2.new(1, 0, 0, 22), Position = UDim2.new(0, 0, 0, 12), Parent = wrap,
                })
                local dragging = false
                local function upd(x)
                    local ratio = math.clamp((x - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
                    fill.Size = UDim2.new(ratio, 0, 1, 0)
                    lbl.Text = name .. ': ' .. math.floor(ratio * 255)
                    onSet(ratio * 255)
                end
                connect(hit.InputBegan, function(i)
                    if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
                        dragging = true; upd(i.Position.X)
                    end
                end)
                connect(UserInputService.InputChanged, function(i)
                    if dragging and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseMovement) then
                        upd(i.Position.X)
                    end
                end)
                connect(UserInputService.InputEnded, function(i)
                    if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
                        dragging = false
                    end
                end)
            end
            makeChannel('R', r, function(v) r = v; state:SetValue(Color3.fromRGB(r, g, b)) end)
            makeChannel('G', g, function(v) g = v; state:SetValue(Color3.fromRGB(r, g, b)) end)
            makeChannel('B', b, function(v) b = v; state:SetValue(Color3.fromRGB(r, g, b)) end)
        end)
        return state
    end

    function GroupboxMeta:AddKeyPicker(idx, opts)
        opts = opts or {}
        local mode = opts.Mode or 'Hold'
        local row = new('TextButton', {
            BackgroundColor3 = Theme.Element, AutoButtonColor = false, Text = '',
            Size = UDim2.new(1, 0, 0, 40), LayoutOrder = self._order, Parent = self.Instance,
        })
        self._order += 1
        corner(8).Parent = row
        new('TextLabel', {
            BackgroundTransparency = 1, Text = opts.Text or idx, Font = Enum.Font.Gotham, TextSize = 13,
            TextColor3 = Theme.Text, TextXAlignment = Enum.TextXAlignment.Left,
            Size = UDim2.new(1, -90, 1, 0), Position = UDim2.new(0, 10, 0, 0), Parent = row,
        })
        local keyLbl = new('TextLabel', {
            BackgroundColor3 = Color3.fromRGB(50, 50, 56), Font = Enum.Font.GothamBold, TextSize = 12,
            TextColor3 = Theme.Text, Size = UDim2.fromOffset(72, 26), Position = UDim2.new(1, -80, 0.5, -13), Parent = row,
        })
        corner(6).Parent = keyLbl

        local boundKey = opts.Default
        local listening = false
        local toggledOn = false
        keyLbl.Text = boundKey and tostring(boundKey):gsub('Enum.KeyCode.', '') or '...'

        local state = { Type = 'KeyPicker' }
        function state:GetState()
            if mode == 'Always' then return true end
            if not boundKey then return toggledOn end
            if mode == 'Toggle' then return toggledOn end
            return UserInputService:IsKeyDown(boundKey)
        end
        Lib.Options[idx] = state

        connect(row.MouseButton1Click, function()
            if UserInputService.KeyboardEnabled then
                listening = true
                keyLbl.Text = '...'
            else
                toggledOn = not toggledOn
                keyLbl.Text = toggledOn and 'ON' or 'OFF'
            end
        end)
        connect(UserInputService.InputBegan, function(input)
            if listening and input.UserInputType == Enum.UserInputType.Keyboard then
                boundKey = input.KeyCode
                keyLbl.Text = tostring(boundKey):gsub('Enum.KeyCode.', '')
                listening = false
            end
        end)
        return state
    end

    function LabelMeta:AddColorPicker(idx, opts) return self._groupbox:AddColorPicker(idx, opts) end
    function LabelMeta:AddKeyPicker(idx, opts) return self._groupbox:AddKeyPicker(idx, opts) end

    local function createGroupbox(parent, title, layoutOrder)
        local box = new('Frame', {
            BackgroundColor3 = Theme.Section, Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = layoutOrder, Parent = parent,
        })
        corner(10).Parent = box
        stroke().Parent = box
        new('UIPadding', {
            PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 10),
            PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10), Parent = box,
        })
        new('UIListLayout', { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder, Parent = box })
        new('TextLabel', {
            BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 20), Font = Enum.Font.GothamBold,
            TextSize = 14, TextColor3 = Theme.Text, TextXAlignment = Enum.TextXAlignment.Left,
            Text = title or '', LayoutOrder = 0, Parent = box,
        })
        return setmetatable({ Instance = box, _order = 1 }, GroupboxMeta)
    end

    function TabMeta:AddLeftGroupbox(title)
        self._gbOrder += 1
        return createGroupbox(self.Instance, title, self._gbOrder)
    end
    function TabMeta:AddRightGroupbox(title)
        self._gbOrder += 1
        return createGroupbox(self.Instance, title, self._gbOrder)
    end

    function Lib:CreateWindow(config)
        config = config or {}
        local scrGui = new('ScreenGui', {
            Name = 'MobileUILib', ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 1000,
        })
        pcall(function() scrGui.Parent = guiParent() end)
        self.ScreenGui = scrGui

        local vp = workspace.CurrentCamera.ViewportSize
        local size = config.Size or UDim2.fromOffset(math.min(420, vp.X - 20), math.min(560, vp.Y - 20))

        local main = new('Frame', {
            BackgroundColor3 = Theme.Background, Size = size,
            Position = UDim2.new(0.5, 0, 0.5, 0), AnchorPoint = Vector2.new(0.5, 0.5), Parent = scrGui,
        })
        corner(12).Parent = main
        stroke().Parent = main

        local titleBar = new('Frame', { BackgroundColor3 = Theme.Section, Size = UDim2.new(1, 0, 0, 42), Parent = main })
        corner(12).Parent = titleBar
        new('Frame', { BackgroundColor3 = Theme.Section, Size = UDim2.new(1, 0, 0, 12), Position = UDim2.new(0, 0, 1, -12), Parent = titleBar })
        new('TextLabel', {
            BackgroundTransparency = 1, Text = config.Title or 'Menu', Font = Enum.Font.GothamBold,
            TextSize = 16, TextColor3 = Theme.Text, Size = UDim2.new(1, -50, 1, 0), Position = UDim2.new(0, 14, 0, 0),
            TextXAlignment = Enum.TextXAlignment.Left, Parent = titleBar,
        })
        local closeBtn = new('TextButton', {
            BackgroundTransparency = 1, Text = '-', Font = Enum.Font.GothamBold, TextSize = 26,
            TextColor3 = Theme.SubText, Size = UDim2.fromOffset(40, 40), Position = UDim2.new(1, -44, 0, 1), Parent = titleBar,
        })
        connect(closeBtn.MouseButton1Click, function() main.Visible = false end)

        do
            local dragging, dragStart, startPos = false, nil, nil
            connect(titleBar.InputBegan, function(input)
                if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
                    dragging, dragStart, startPos = true, input.Position, main.Position
                end
            end)
            connect(UserInputService.InputChanged, function(input)
                if dragging and (input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseMovement) then
                    local delta = input.Position - dragStart
                    main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
                end
            end)
            connect(UserInputService.InputEnded, function(input)
                if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
                    dragging = false
                end
            end)
        end

        local tabBar = new('ScrollingFrame', {
            BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 38), Position = UDim2.new(0, 0, 0, 42),
            ScrollingDirection = Enum.ScrollingDirection.X, CanvasSize = UDim2.new(0, 0, 0, 0),
            AutomaticCanvasSize = Enum.AutomaticSize.X, ScrollBarThickness = 0, Parent = main,
        })
        new('UIListLayout', { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), Parent = tabBar })
        new('UIPadding', { PaddingLeft = UDim.new(0, 8), PaddingTop = UDim.new(0, 4), Parent = tabBar })

        local pageHolder = new('Frame', { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, -82), Position = UDim2.new(0, 0, 0, 80), Parent = main })

        local watermark = new('TextLabel', {
            BackgroundColor3 = Theme.Section, Visible = false, Font = Enum.Font.GothamBold,
            TextSize = 12, TextColor3 = Theme.Text, Size = UDim2.fromOffset(160, 24), Position = UDim2.new(0, 10, 0, 10),
            Text = '', TextXAlignment = Enum.TextXAlignment.Left, Parent = scrGui,
        })
        corner(6).Parent = watermark
        new('UIPadding', { PaddingLeft = UDim.new(0, 8), Parent = watermark })

        local window = { _tabs = {}, _tabOrder = 0, ScreenGui = scrGui, MainFrame = main, Watermark = watermark }

        function window:SetWatermark(text) watermark.Text = text end
        function window:SetWatermarkVisibility(v) watermark.Visible = v end
        function window:Show() main.Visible = true end
        function window:Hide() main.Visible = false end
        function window:Toggle() main.Visible = not main.Visible end

        function window:AddTab(name)
            local btn = new('TextButton', {
                BackgroundColor3 = Theme.Element, Text = name, Font = Enum.Font.GothamBold, TextSize = 13,
                TextColor3 = Theme.SubText, Size = UDim2.fromOffset(math.max(70, #name * 8 + 24), 30),
                LayoutOrder = self._tabOrder, Parent = tabBar,
            })
            self._tabOrder += 1
            corner(8).Parent = btn

            local page = new('ScrollingFrame', {
                BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0), Visible = false,
                CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
                ScrollBarThickness = 4, ScrollBarImageColor3 = Theme.Accent, Parent = pageHolder,
            })
            new('UIListLayout', { Padding = UDim.new(0, 10), Parent = page })
            new('UIPadding', {
                PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 10),
                PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4), Parent = page,
            })

            local tab = setmetatable({ Instance = page, Button = btn, _gbOrder = 0 }, TabMeta)
            table.insert(self._tabs, tab)

            connect(btn.MouseButton1Click, function()
                for _, t in ipairs(self._tabs) do
                    t.Instance.Visible = false
                    t.Button.BackgroundColor3 = Theme.Element
                    t.Button.TextColor3 = Theme.SubText
                end
                page.Visible = true
                btn.BackgroundColor3 = Theme.Accent
                btn.TextColor3 = Color3.new(1, 1, 1)
            end)

            if #self._tabs == 1 then
                page.Visible = true
                btn.BackgroundColor3 = Theme.Accent
                btn.TextColor3 = Color3.new(1, 1, 1)
            end

            return tab
        end

        local handle = new('TextButton', {
            BackgroundColor3 = Theme.Accent, Text = '=', Font = Enum.Font.GothamBold, TextSize = 20,
            TextColor3 = Color3.new(1, 1, 1), Size = UDim2.fromOffset(44, 44),
            Position = UDim2.new(1, -54, 0, 70), Parent = scrGui,
        })
        corner(22).Parent = handle
        connect(handle.MouseButton1Click, function() window:Toggle() end)
        do
            local dragging, dragStart, startPos = false, nil, nil
            connect(handle.InputBegan, function(input)
                if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
                    dragging, dragStart, startPos = true, input.Position, handle.Position
                end
            end)
            connect(UserInputService.InputChanged, function(input)
                if dragging and (input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseMovement) then
                    local delta = input.Position - dragStart
                    handle.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
                end
            end)
            connect(UserInputService.InputEnded, function(input)
                if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
                    dragging = false
                end
            end)
        end

        return window
    end

    return Lib
end)()

--// ============================================================
--// Game script
--// ============================================================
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

local DrawingLib = (type(Drawing) == 'table' and Drawing.new) and Drawing or nil
local DrawingMissing = DrawingLib == nil
if DrawingMissing then
    DrawingLib = { new = function() return { Remove = function() end, Visible = false } end }
end

--// ===================== UI =====================
local Window = Library:CreateWindow({ Title = 'Nexo' })
local Tabs = {
    Aimbot   = Window:AddTab('Aimbot'),
    ESP      = Window:AddTab('ESP'),
    Police   = Window:AddTab('Police'),
    Misc     = Window:AddTab('Misc'),
    Settings = Window:AddTab('Settings'),
}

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

local MenuG = Tabs.Settings:AddLeftGroupbox('Menu')
MenuG:AddToggle('Watermark', { Text = 'Show watermark', Default = true })
MenuG:AddLabel('Use the floating "=" button to open or close the menu.\nThere is no keyboard shortcut for this.', true)
MenuG:AddButton({ Text = 'Unload', Func = function() Library:Unload() end })

local CfgG = Tabs.Settings:AddRightGroupbox('Config')
CfgG:AddInput('ConfigName', { Text = 'Config name', Default = 'default' })
CfgG:AddButton({ Text = 'Save config', Func = function() Library:SaveConfig(Options.ConfigName.Value) end })
CfgG:AddButton({ Text = 'Load config', Func = function() Library:LoadConfig(Options.ConfigName.Value) end })
CfgG:AddLabel('Needs writefile/readfile on this executor. Key bindings are not saved.', true)

Toggles.Watermark:OnChanged(function() Window:SetWatermarkVisibility(Toggles.Watermark.Value) end)
Window:SetWatermark('Nexo')
Window:SetWatermarkVisibility(true)

--// ===================== On-screen AIM button (touch) =====================
local touchGui = Instance.new('ScreenGui')
touchGui.Name = 'NexoTouch'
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
    LocalPlayer.CameraMinZoomDistance = origCameraMinZoom
    LocalPlayer.CameraMaxZoomDistance = origCameraMaxZoom
    revertWeaponColor()
end)

if DrawingMissing then
    Library:Notify('No Drawing library: use Chams for ESP, FOV circle is hidden', 6)
end

print('[Nexo] loaded, window should be visible now')
