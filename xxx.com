--[[
    xxx.com : Roblox UI library (single file)  v1.2

    Layout     : header (two-tone title + game name + search), card grid (2 columns), tab bar at the bottom
    Fonts      : headings (title, game name, card titles, tab names, notification titles) use the font chosen in
                 Settings > Heading font (Pixel, Bold, Bubble, Heavy, Comic, Sci-Fi, Wide, Code); body text keeps Gotham
    Game name  : the header shows the running game's name (emoji and [bracketed] tags removed). CreateWindow options: Game = fixed name,
                 ShowGame = false hides it. Window:SetGame(name) changes it later
    Elements   : Toggle (keybind chip + bell + switch), Button, Slider, Dropdown, Keybind, Textbox, Label,
                 ToggleDropdown (several switches + one dropdown in one card),
                 AddHomeCards (welcome, FPS/ping stats and server cards for the Home tab),
                 AddFarmCards (auto farm for the Farm tab: one compact setup card first, then only the cards that belong
                 to this account's role (Main or Alt) and to the selected mode (Kill farm or Winstreak); auto-saves),
                 AddSilentAimCards (Combat tab: ONE card with every silent aim setting + the shared FOV settings),
                 AddAimAssistCards (Combat tab: aim assist, uses the same FOV as silent aim),
                 AddESPCards (Visuals tab: Box, Corner box, Skeleton and Tracer ESP + name, distance, health bar;
                 drawn with the Drawing library exactly like the FOV outline),
                 AddPlayerCards (Player tab: grouped cards - Protection, Movement, Flight, Camera & physics - plus Reset and Rejoin buttons),
                 AddWorldCards (World tab: avatar changer with preview (visual only), Lighting, Teleport / Spectate, Performance)
    Systems    : notifications, UI sounds, accent colour, config save/load, mobile floating button
    PC client  : Library:ShowPCClientPopup / PromptPCClient (themed pop-up), Library:LoadPCClient (runs CONFIG.PCClientUrl),
                 Tab:AddPCClientCards (status card + auto-hide of the game's player list). Mobile only: on a PC nothing shows.
                 The DEMO shows the pop-up before the menu opens.
    Icons      : loaded from https://molto.pages.dev/source.lua (Lucide set). Any Lucide name works for AddTab Icon and
                 for the Icon option of any card ("swords", "sprout", "globe" ...). Short names also work: Home, Dashboard,
                 Combat, Eye, World, Farm, User, Settings, Target, Palette, Flash, Sliders, Keyboard, Volume, Edit, Save,
                 Download, Move, Power, Bell, Search, Menu, Info, Success, Warning, Error, Close, Check
    Cards      : optional Icon left of the title, and a divider line under the header (Divider = false removes it,
                 every card type has it by default)
    Size       : touch devices without a keyboard get a smaller window; the Config tab has a "UI size" setting

    Dropdowns: an open list grows its own card. Only the cards below it in the same column move down;
    the other column keeps its positions. Cards flow into the shorter column, Wide cards start a new row.

    Usage      : keep everything above the "DEMO" marker as the library, delete the demo
                 when you use this as a library (add `return Library` at the end in that case).

    NOT BUILT OR RUN HERE. Written without access to Roblox or an executor.
]]

-- Startup timing: bootMark(name) records wall time and CPU time since the previous mark, bootReport(label) prints them in one
-- line. Wall far above CPU = waiting on the network; CPU high = compute (an obfuscator slows exactly this). Set false to silence.
local BOOT_TIMING = true
local function bootWall() return DateTime.now().UnixTimestampMillis / 1000 end
local Boot = { wall0 = bootWall(), wall = bootWall(), cpu = os.clock(), marks = {} }
local function bootMark(name)
	if not BOOT_TIMING then return end
	local w, c = bootWall(), os.clock()
	table.insert(Boot.marks, string.format("%s %.2fs (cpu %.2fs)", name, w - Boot.wall, c - Boot.cpu))
	Boot.wall, Boot.cpu = w, c
end
local function bootReport(label)
	if not BOOT_TIMING then return end
	print(string.format("[xxx.com] %s after %.2fs | %s", label, bootWall() - Boot.wall0, table.concat(Boot.marks, " | ")))
	Boot.marks = {}
end

if not game:IsLoaded() then game.Loaded:Wait() end
bootMark("game loaded")

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local TextService = game:GetService("TextService")
local HttpService = game:GetService("HttpService")
local Debris = game:GetService("Debris")
local CoreGui = game:GetService("CoreGui")
local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")
local ContentProvider = game:GetService("ContentProvider")
local MarketplaceService = game:GetService("MarketplaceService")
local TeleportService = game:GetService("TeleportService")
local Stats = game:GetService("Stats")

----------------------------------------------------------------------
-- CONFIG: every external value lives here
----------------------------------------------------------------------
local CONFIG = {
	Name = "xxx.com",
	Version = "v1.2",
	DiscordLink = "https://discord.gg/mDDJNfmtW", -- About tab, taken from XXX.COM v1.7
	TikTokLink = "https://www.tiktok.com/@_x17.xi",
	GuiName = "xxxcom_ui",
	RootFolder = "xxx.com",
	ConfigFolder = "xxx.com/configs",

	-- Card grid. A UIStroke is drawn outside its frame, so the page keeps PageInset pixels of room on the
	-- left and right; that is what stops the borders of the outer cards from being cut off.
	CardHeight = 88,
	CardGap = 10,
	PageInset = 3,
	PageTop = 4,
	PageBottom = 14,

	-- Sounds are synthesised in Lua once, written to RootFolder/sounds as .wav files and loaded
	-- through getcustomasset. Without writefile/getcustomasset the FallbackSounds are used instead.
	-- Bump SoundVersion after changing the synth parameters so the files are regenerated.
	SoundVersion = "v2",
	SoundLevels = {
		Click = 0.40, On = 0.55, Off = 0.50, Open = 0.45, Close = 0.40,
		Notify_info = 0.65, Notify_success = 0.65, Notify_warning = 0.60, Notify_error = 0.65,
	},
	FallbackSounds = {
		Click = "rbxasset://sounds/button.wav",
		On = "rbxasset://sounds/switch.wav",
		Off = "rbxasset://sounds/switch.wav",
		Open = "rbxasset://sounds/switch.wav",
		Close = "rbxasset://sounds/switch.wav",
		Notify_info = "rbxasset://sounds/electronicpingshort.wav",
		Notify_success = "rbxasset://sounds/electronicpingshort.wav",
		Notify_warning = "rbxasset://sounds/electronicpingshort.wav",
		Notify_error = "rbxasset://sounds/electronicpingshort.wav",
	},
	SoundVolume = 0.45,

	WindowSize = Vector2.new(640, 392),

	-- Header title: two-tone grey gradients (top colour to bottom colour), no outline and no background. Pure black text
	-- would vanish on the dark window, so the dark side is graphite taken from the window's own gradient.
	TitleBaseTop = Color3.fromRGB(244, 244, 248),
	TitleBaseBottom = Color3.fromRGB(150, 150, 158),
	TitleExtTop = Color3.fromRGB(150, 150, 158),
	TitleExtBottom = Color3.fromRGB(96, 96, 104),
	TitleSize = 20,
	-- Game name next to the title (plain text with a grey gradient)
	GameTop = Color3.fromRGB(205, 205, 212),
	GameBottom = Color3.fromRGB(120, 120, 128),
	GameNameMaxWidth = 170,
	-- Both header texts stay vertically centred (so they line up with the search box and the divider). The smaller
	-- game name would then sit about 2 px higher than the title's baseline, so it is lowered by this many pixels.
	-- Fonts differ slightly: if the game name still looks too high raise this (3), if too low reduce it (1, 0).
	GameBaselineShift = 2,

	-- Farm tab. Aim camera: eye = main's root + FarmAimHeight studs up, then FarmAimBack studs back along the line to the alt.
	-- UNCALIBRATED, depends on the game. Platform tolerance: how far (in Y) from the platform still counts as "on it".
	FarmAimHeight = 1.5,
	FarmAimBack = 0,
	FarmPlatformTolerance = 300,
	FarmAutoSaveEvery = 1.5, -- seconds between auto-save checks

	-- FOV outline shared by Silent aim and Aim assist (Drawing library, see newFovOutline)
	FovThickness = 1.5,          -- px, line thickness of the FOV outline (no slider any more)
	FovColor = Color3.fromRGB(255, 255, 255),
	FovTransparency = 0.5,       -- Drawing semantics: 1 = fully visible, 0 = invisible
	FovSides = 64,               -- NumSides of the circle

	-- PC client (device spoofer): script that is fetched and run when the PC client pop-up is confirmed.
	-- Value copied from the Zenith script's "Fake PC Client" prompt. Its contents were not reviewed here.
	PCClientUrl = "https://raw.githubusercontent.com/yBloodz/Free-scripts/refs/heads/main/MVSD-DEVICE-SPOOFER",
	PCClientPromptOnStart = true, -- DEMO: show the pop-up before the menu opens
	PCClientMobileOnly = true,    -- the PC client is offered on phones and tablets only; false lifts this (testing on a PC)
	-- Auto-hide of the game's own player list (see pcFindPanel). Matched by text: a title label and one column label.
	PCClientPanelTitles = { "PLAYERS" },
	PCClientPanelMarkers = { "USERNAME", "KILLS", "RANK" },
}

----------------------------------------------------------------------
-- Theme (black and grey)
----------------------------------------------------------------------
local T = {
	Card = Color3.fromRGB(46, 46, 51),
	CardHover = Color3.fromRGB(60, 60, 66),
	Stroke = Color3.fromRGB(92, 92, 100),
	Text = Color3.fromRGB(240, 240, 244),
	Sub = Color3.fromRGB(128, 128, 138),
	Chip = Color3.fromRGB(16, 16, 18),
	Off = Color3.fromRGB(74, 74, 80),
	Knob = Color3.fromRGB(236, 236, 240),
	KnobOn = Color3.fromRGB(18, 18, 20),
	Font = Enum.Font.GothamMedium,
	Bold = Enum.Font.GothamBold,
	Regular = Enum.Font.Gotham,
	Display = Enum.Font.GothamBlack, -- default heading font ("Bold"); must match Library.HeadingFont
}

local NOTIF_COLORS = {
	info = Color3.fromRGB(205, 205, 215),
	success = Color3.fromRGB(110, 205, 135),
	warning = Color3.fromRGB(232, 190, 90),
	error = Color3.fromRGB(232, 96, 96),
}
local NOTIF_ICONS = { info = "Info", success = "Success", warning = "Warning", error = "Error" }

local ACCENT_PRESETS = {
	Silver = Color3.fromRGB(235, 235, 240),
	Green = Color3.fromRGB(70, 190, 90),
	Blue = Color3.fromRGB(90, 150, 255),
	Red = Color3.fromRGB(235, 90, 90),
	Purple = Color3.fromRGB(165, 110, 255),
	Amber = Color3.fromRGB(240, 185, 70),
}
local ACCENT_ORDER = { "Silver", "Green", "Blue", "Red", "Purple", "Amber" }

----------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------
local function tween(obj, t, props, style, dir)
	local tw = TweenService:Create(obj, TweenInfo.new(t, style or Enum.EasingStyle.Quint, dir or Enum.EasingDirection.Out), props)
	tw:Play()
	return tw
end

local function new(class, props, children)
	local o = Instance.new(class)
	for k, v in pairs(props or {}) do
		if k ~= "Parent" then o[k] = v end
	end
	if children then
		for _, c in ipairs(children) do c.Parent = o end
	end
	if props and props.Parent then o.Parent = props.Parent end
	return o
end

local function corner(obj, r)
	return new("UICorner", { CornerRadius = UDim.new(0, r), Parent = obj })
end

local function stroke(obj, color, thickness, transparency)
	return new("UIStroke", {
		Color = color, Thickness = thickness or 1, Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = obj,
	})
end

local function padding(obj, l, r, t, b)
	return new("UIPadding", {
		PaddingLeft = UDim.new(0, l or 0), PaddingRight = UDim.new(0, r or 0),
		PaddingTop = UDim.new(0, t or 0), PaddingBottom = UDim.new(0, b or 0), Parent = obj,
	})
end

local function protectGui(gui)
	local ok = pcall(function()
		if gethui then
			gui.Parent = gethui()
		elseif syn and syn.protect_gui then
			syn.protect_gui(gui)
			gui.Parent = CoreGui
		else
			gui.Parent = CoreGui
		end
	end)
	if not ok or not gui.Parent then
		gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	end
end

local KEY_SHORT = {
	LeftShift = "LShift", RightShift = "RShift", LeftControl = "LCtrl", RightControl = "RCtrl",
	LeftAlt = "LAlt", RightAlt = "RAlt", Backspace = "Bksp", Return = "Enter",
}
local function keyText(k)
	if not k then return "-" end
	return KEY_SHORT[k.Name] or k.Name
end

----------------------------------------------------------------------
-- Icons: loaded from the molto icon registry (Lucide set). Needs HttpGet and the executor filesystem functions.
-- The font version of an icon is used when available (crisp, recolourable); otherwise the spritesheet image.
-- If the registry cannot be loaded, icons degrade to a small dot so the layout still works.
----------------------------------------------------------------------
local ICON_URL = "https://molto.pages.dev/source.lua"
local ICON_PROVIDER = "lucide"

local Icons = nil
do
	local ok, res = pcall(function() return loadstring(game:HttpGet(ICON_URL))() end)
	if ok and type(res) == "table" then
		local okSet, errSet = pcall(res.SetProvider, ICON_PROVIDER)
		if okSet then
			Icons = res
		else
			warn("[xxx.com] icon provider failed: " .. tostring(errSet))
		end
	else
		warn("[xxx.com] icon registry failed to load: " .. tostring(res))
	end
end
bootMark("icon registry")

-- Library name -> Lucide name candidates (first one the registry knows wins). Unlisted names are tried as raw Lucide names.
local ICON_ALIAS = {
	Home = { "house", "home" }, Dashboard = { "layout-dashboard", "layout-grid" }, Combat = { "swords", "sword" },
	Eye = { "eye" }, Visual = { "eye" }, World = { "globe", "earth" }, Farm = { "sprout", "wheat" },
	Spin = { "refresh-cw", "rotate-cw" }, Refresh = { "refresh-cw", "rotate-cw" },
	Input = { "terminal" }, Terminal = { "terminal" }, Settings = { "settings" }, Gui = { "settings" },
	Target = { "crosshair", "target" }, Crosshair = { "crosshair", "target" }, Palette = { "palette" },
	Flash = { "zap" }, Sliders = { "sliders-horizontal", "sliders" }, Config = { "sliders-horizontal", "sliders" },
	Keyboard = { "keyboard" }, User = { "user" }, Player = { "user" }, Volume = { "volume-2", "volume" },
	Edit = { "pencil" }, Save = { "save" }, Download = { "download" }, Move = { "move" }, Power = { "power" },
	Search = { "search" }, Bell = { "bell" }, Chevron = { "chevron-down" }, Next = { "chevron-right" }, Menu = { "menu" },
	Info = { "info" }, InfoFill = { "info" }, Success = { "circle-check", "check-circle" },
	Warning = { "triangle-alert", "alert-triangle" }, Error = { "circle-x", "x-circle" },
	Close = { "x" }, Check = { "check" },
	Shuffle = { "shuffle" }, Users = { "users" }, Copy = { "copy" }, EyeOff = { "eye-off" },
	Monitor = { "monitor" }, Loader = { "loader-circle", "loader-2", "loader" },
}

local iconCache = {}
local function resolveIcon(kind)
	local cached = iconCache[kind]
	if cached ~= nil then return cached or nil end
	local found = false
	if Icons then
		for _, name in ipairs(ICON_ALIAS[kind] or { kind }) do
			local ok, asset = pcall(Icons.GetAsset, name)
			if ok and asset then
				found = asset
				break
			end
		end
		if not found then warn("[xxx.com] unknown icon '" .. tostring(kind) .. "'") end
	end
	iconCache[kind] = found
	return found or nil
end

-- Download every font part for the built-in icons up front so drawing an icon later never yields
if Icons then
	local names = {}
	for _, candidates in pairs(ICON_ALIAS) do
		for _, n in ipairs(candidates) do table.insert(names, n) end
	end
	pcall(Icons.PreloadAsync, names)
end
bootMark("icon preload")

local IconObj = {}
IconObj.__index = IconObj

function IconObj:SetColor(c)
	self._color = c
	self._paint.obj[self._paint.prop] = c
end

function IconObj:TweenColor(c, d)
	self._color = c
	tween(self._paint.obj, d, { [self._paint.prop] = c })
end

-- Lucide has no filled variant. Kept so the tab code stays unchanged; selection is shown by colour and the pill.
function IconObj:SetFilled() end

-- Some devices (seen on mobile executors) cannot apply the icon font, so every icon shows its ligature name as plain
-- text ("house", "swords" ...). drawIcon checks the first icons it draws: if a glyph is much wider than the icon box the
-- font did not load, and from then on icons use sprite images instead. Sprites come from the registry's own Url when it
-- has one, otherwise from the Lucide registry the Zenith script used (loaded only when needed). If neither works the
-- icon degrades to a dot, never to text.
local ALT_ICON_URL = "https://raw.githubusercontent.com/deividcomsono/lucide-roblox-direct/refs/heads/main/source.lua"
local fontIcons = nil -- nil = not checked yet, "ok" = font renders glyphs, "bad" = font shows plain text
local altIcons, altState, altWaiters = nil, nil, {} -- altState: nil, "loading", "ready", "failed"

local function withAltIcons(cb)
	if altState == "ready" then return cb(altIcons) end
	if altState == "failed" then return cb(nil) end
	table.insert(altWaiters, cb)
	if altState == "loading" then return end
	altState = "loading"
	task.spawn(function()
		local ok, res = pcall(function() return loadstring(game:HttpGet(ALT_ICON_URL))() end)
		if ok and type(res) == "table" and type(res.GetAsset) == "function" then
			altIcons, altState = res, "ready"
		else
			altState = "failed"
			warn("[xxx.com] fallback icon registry failed to load: " .. tostring(res))
		end
		local waiters = altWaiters
		altWaiters = {}
		for _, w in ipairs(waiters) do pcall(w, altIcons) end
	end)
end

local function altAsset(kind)
	for _, name in ipairs(ICON_ALIAS[kind] or { kind }) do
		local ok, a = pcall(altIcons.GetAsset, name)
		if ok and type(a) == "table" then return a end
	end
	return nil
end

-- kind: a name from ICON_ALIAS or any Lucide name. props are applied to the icon's root Frame (Position, AnchorPoint, Parent ...).
local function drawIcon(kind, size, color, filled, props)
	local root = new("Frame", {
		BackgroundTransparency = 1, BorderSizePixel = 0, Size = UDim2.fromOffset(size, size),
	})
	for key, v in pairs(props or {}) do root[key] = v end
	local icon = setmetatable({ Frame = root, _size = size, _color = color }, IconObj)

	-- swaps the drawn object; the old one is destroyed
	local function setPaint(obj, prop)
		local old = icon._paint
		icon._paint = { obj = obj, prop = prop }
		obj[prop] = icon._color
		if old and old.obj ~= obj then old.obj:Destroy() end
	end
	local function toDot()
		local dot = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(math.max(4, size * 0.3), math.max(4, size * 0.3)),
			BackgroundColor3 = icon._color, BorderSizePixel = 0, Parent = root,
		})
		corner(dot, 99)
		setPaint(dot, "BackgroundColor3")
	end
	-- a: registry asset with Url (or Id) and optional ImageRectOffset / ImageRectSize. Returns false when it has no image.
	local function toSprite(a)
		local image = a.Url
		local id = a.Id or a.id
		if not image and id then image = "rbxassetid://" .. tostring(id) end
		if not image then return false end
		local img = new("ImageLabel", {
			BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Image = image,
			ImageColor3 = icon._color, ScaleType = Enum.ScaleType.Fit, Parent = root,
		})
		local ro = a.ImageRectOffset or a.imageRectOffset
		local rs = a.ImageRectSize or a.imageRectSize
		if ro and rs then
			img.ImageRectOffset = ro
			img.ImageRectSize = rs
		end
		setPaint(img, "ImageColor3")
		return true
	end
	-- the font path is unusable: sprite from the main registry, else from the fallback registry, else a dot
	local function fallback(a)
		if a and toSprite(a) then return end
		toDot() -- replaces the plain-text label at once; a sprite from the fallback registry replaces the dot when it arrives
		withAltIcons(function(reg)
			if not root.Parent or not reg then return end
			local alt = altAsset(kind)
			if alt then toSprite(alt) end
		end)
	end

	local asset = resolveIcon(kind)
	if asset and asset.FontFace and asset.Text and fontIcons ~= "bad" then
		local lbl = new("TextLabel", {
			BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), FontFace = asset.FontFace, Text = asset.Text,
			TextSize = size, TextColor3 = color, TextWrapped = false,
			TextXAlignment = Enum.TextXAlignment.Center, TextYAlignment = Enum.TextYAlignment.Center, Parent = root,
		})
		icon._paint = { obj = lbl, prop = "TextColor3" }
		if fontIcons == nil then
			task.spawn(function()
				pcall(ContentProvider.PreloadAsync, ContentProvider, { lbl })
				for _ = 1, 40 do
					if not lbl.Parent then return end
					if fontIcons == "ok" then return end
					if fontIcons == "bad" then return fallback(asset) end
					local bx = lbl.TextBounds.X
					-- a glyph is about one em wide; a three-letter name or longer is clearly wider when it is plain text
					if bx > 0 and #asset.Text >= 3 then
						if bx > size * 1.25 then
							fontIcons = "bad"
							warn("[xxx.com] icon font did not render (glyph width " .. math.floor(bx) .. " for size " .. size
								.. "), using sprite icons. Registry asset has Url: " .. tostring(asset.Url ~= nil))
							return fallback(asset)
						end
						fontIcons = "ok"
						return
					end
					task.wait(0.25)
				end
			end)
		end
	elseif asset and fontIcons == "bad" and asset.FontFace then
		fallback(asset)
	elseif asset and asset.Url then
		toSprite(asset)
	else
		toDot()
	end
	return icon
end

----------------------------------------------------------------------
-- Sound synthesis: four themes, generated in Lua as 16-bit mono WAV at 44.1 kHz
----------------------------------------------------------------------
local SR = 44100
local TWO_PI = math.pi * 2
local SoundBank = {}
local THEME_ORDER = { "Glass", "Soft", "Mechanical", "Retro" }
local THEME_GAIN = { Glass = 1, Soft = 1, Mechanical = 1, Retro = 0.6 }
local seed = 1337

local function rnd()
	seed = (seed * 16807) % 2147483647
	return seed / 1073741823.5 - 1
end

local function newBuf(dur) return table.create(math.floor(SR * dur), 0) end

local function osc(wave, ph)
	if wave == "square" then
		return math.sin(ph) >= 0 and 1 or -1
	elseif wave == "tri" then
		return (2 / math.pi) * math.asin(math.sin(ph))
	end
	return math.sin(ph)
end

local function addTone(buf, startT, dur, f0, amp, o)
	o = o or {}
	local parts = o.partials or { { 1, 1 } }
	local decay = o.decay or 20
	local f1 = o.sweepTo or f0
	local n = #buf
	local i0 = math.floor(startT * SR)
	local len = math.floor(dur * SR)
	local release = math.floor(0.006 * SR)
	local phase = 0
	for k = 0, len - 1 do
		local i = i0 + k + 1
		if i > n then break end
		local t = k / SR
		local env
		if o.hump then
			env = math.sin(math.pi * k / len) ^ 2
		else
			env = math.exp(-t * decay) * math.min(1, t / 0.003) * math.min(1, (len - k) / release)
		end
		phase += TWO_PI * (f0 + (f1 - f0) * (k / len)) / SR
		local v = 0
		for _, p in ipairs(parts) do v += osc(o.wave, phase * p[1]) * p[2] end
		buf[i] += amp * env * v
	end
end

local function addNoise(buf, startT, dur, amp, decay, lp)
	local n = #buf
	local i0 = math.floor(startT * SR)
	local len = math.floor(dur * SR)
	local y = 0
	for k = 0, len - 1 do
		local i = i0 + k + 1
		if i > n then break end
		y += (rnd() - y) * lp
		buf[i] += amp * math.exp(-(k / SR) * decay) * y
	end
end

local function normalize(buf, peak)
	local m = 0
	for i = 1, #buf do
		local a = math.abs(buf[i])
		if a > m then m = a end
	end
	if m > 0 then
		local g = peak / m
		for i = 1, #buf do buf[i] *= g end
	end
	local fade = math.floor(0.005 * SR)
	local n = #buf
	for i = 0, fade - 1 do
		local idx = n - i
		if idx >= 1 then buf[idx] *= i / fade end
	end
	return buf
end

local function wavBytes(samples)
	local chunks, CH = {}, 2048
	for i = 1, #samples, CH do
		local part = {}
		for j = i, math.min(i + CH - 1, #samples) do
			local v = math.clamp(samples[j], -1, 1)
			part[#part + 1] = string.pack("<i2", math.floor(v * 32767 + 0.5))
		end
		chunks[#chunks + 1] = table.concat(part)
	end
	local data = table.concat(chunks)
	local header = string.pack("<c4I4c4c4I4I2I2I4I4I2I2c4I4",
		"RIFF", 36 + #data, "WAVE", "fmt ", 16, 1, 1, SR, SR * 2, 2, 16, "data", #data)
	return header .. data
end

local SOFT = { { 1, 1 }, { 2, 0.28 }, { 3, 0.07 } }
local BELL = { { 1, 1 }, { 2.01, 0.38 }, { 3.98, 0.14 } }
local WARM = { { 1, 1 }, { 2, 0.14 } }

local THEMES = {}

-- Glass: crystal ticks and bell chimes
THEMES.Glass = {
	Click = function()
		local b = newBuf(0.08)
		addTone(b, 0, 0.08, 1700, 1, { decay = 70, sweepTo = 800, partials = { { 1, 1 }, { 2, 0.2 } } })
		return b
	end,
	On = function()
		local b = newBuf(0.3)
		addTone(b, 0, 0.18, 784, 0.8, { decay = 20, partials = SOFT })
		addTone(b, 0.065, 0.23, 1175, 0.9, { decay = 17, partials = SOFT })
		return b
	end,
	Off = function()
		local b = newBuf(0.3)
		addTone(b, 0, 0.18, 880, 0.8, { decay = 22, partials = SOFT })
		addTone(b, 0.065, 0.23, 587, 0.8, { decay = 18, partials = SOFT })
		return b
	end,
	Open = function()
		local b = newBuf(0.24)
		addTone(b, 0, 0.22, 360, 0.8, { hump = true, sweepTo = 1000, partials = { { 1, 1 }, { 2, 0.18 } } })
		addTone(b, 0, 0.22, 720, 0.25, { hump = true, sweepTo = 2000 })
		return b
	end,
	Close = function()
		local b = newBuf(0.24)
		addTone(b, 0, 0.22, 1000, 0.8, { hump = true, sweepTo = 360, partials = { { 1, 1 }, { 2, 0.18 } } })
		addTone(b, 0, 0.22, 2000, 0.25, { hump = true, sweepTo = 720 })
		return b
	end,
	Notify_info = function()
		local b = newBuf(0.8)
		addTone(b, 0, 0.7, 1047, 0.8, { decay = 7, partials = BELL })
		addTone(b, 0.11, 0.65, 1568, 0.7, { decay = 8, partials = BELL })
		return b
	end,
	Notify_success = function()
		local b = newBuf(0.9)
		addTone(b, 0, 0.7, 1047, 0.7, { decay = 8, partials = BELL })
		addTone(b, 0.08, 0.7, 1319, 0.7, { decay = 8, partials = BELL })
		addTone(b, 0.16, 0.7, 1568, 0.7, { decay = 8, partials = BELL })
		return b
	end,
	Notify_warning = function()
		local b = newBuf(0.5)
		local p = { { 1, 1 }, { 3, 0.25 } }
		addTone(b, 0, 0.2, 740, 0.8, { decay = 16, partials = p })
		addTone(b, 0.15, 0.3, 740, 0.8, { decay = 16, partials = p })
		return b
	end,
	Notify_error = function()
		local b = newBuf(0.7)
		addTone(b, 0, 0.3, 330, 0.9, { decay = 11, partials = SOFT })
		addTone(b, 0.13, 0.5, 247, 0.9, { decay = 8, partials = SOFT })
		return b
	end,
}

-- Soft: warm, low, rounded
THEMES.Soft = {
	Click = function()
		local b = newBuf(0.1)
		addTone(b, 0, 0.1, 520, 1, { decay = 45, sweepTo = 300 })
		return b
	end,
	On = function()
		local b = newBuf(0.4)
		addTone(b, 0, 0.25, 523, 0.8, { decay = 12, partials = WARM })
		addTone(b, 0.08, 0.3, 659, 0.8, { decay = 11, partials = WARM })
		return b
	end,
	Off = function()
		local b = newBuf(0.4)
		addTone(b, 0, 0.25, 659, 0.8, { decay = 12, partials = WARM })
		addTone(b, 0.08, 0.3, 440, 0.8, { decay = 11, partials = WARM })
		return b
	end,
	Open = function()
		local b = newBuf(0.3)
		addTone(b, 0, 0.28, 220, 0.9, { hump = true, sweepTo = 520, partials = WARM })
		return b
	end,
	Close = function()
		local b = newBuf(0.3)
		addTone(b, 0, 0.28, 520, 0.9, { hump = true, sweepTo = 220, partials = WARM })
		return b
	end,
	Notify_info = function()
		local b = newBuf(0.85)
		addTone(b, 0, 0.7, 659, 0.8, { decay = 5, partials = WARM })
		addTone(b, 0.12, 0.7, 880, 0.7, { decay = 5, partials = WARM })
		return b
	end,
	Notify_success = function()
		local b = newBuf(0.9)
		addTone(b, 0, 0.6, 523, 0.7, { decay = 6, partials = WARM })
		addTone(b, 0.1, 0.6, 659, 0.7, { decay = 6, partials = WARM })
		addTone(b, 0.2, 0.6, 784, 0.7, { decay = 6, partials = WARM })
		return b
	end,
	Notify_warning = function()
		local b = newBuf(0.55)
		addTone(b, 0, 0.35, 466, 0.8, { decay = 9, partials = WARM })
		addTone(b, 0.16, 0.35, 466, 0.8, { decay = 9, partials = WARM })
		return b
	end,
	Notify_error = function()
		local b = newBuf(0.75)
		addTone(b, 0, 0.4, 262, 0.9, { decay = 7, partials = WARM })
		addTone(b, 0.14, 0.55, 196, 0.9, { decay = 6, partials = WARM })
		return b
	end,
}

-- Mechanical: keyboard-like clacks and short digital beeps
local function clack(b, t, thump, lp, amp)
	addNoise(b, t, 0.03, 0.8 * amp, 150, lp)
	addTone(b, t, 0.07, thump, amp, { decay = 70 })
end
local function beep(b, t, f)
	addTone(b, t, 0.09, f, 0.8, { wave = "tri", decay = 22, partials = { { 1, 1 }, { 2, 0.2 } } })
end
THEMES.Mechanical = {
	Click = function()
		local b = newBuf(0.07)
		addNoise(b, 0, 0.03, 0.8, 160, 0.35)
		addTone(b, 0, 0.06, 170, 1, { decay = 80 })
		addNoise(b, 0, 0.012, 0.5, 300, 0.85)
		return b
	end,
	On = function()
		local b = newBuf(0.16)
		clack(b, 0, 210, 0.4, 1)
		clack(b, 0.05, 330, 0.8, 0.7)
		return b
	end,
	Off = function()
		local b = newBuf(0.16)
		clack(b, 0, 150, 0.4, 1)
		clack(b, 0.05, 110, 0.6, 0.7)
		return b
	end,
	Open = function()
		local b = newBuf(0.16)
		clack(b, 0, 240, 0.5, 0.8)
		clack(b, 0.06, 320, 0.7, 0.9)
		return b
	end,
	Close = function()
		local b = newBuf(0.16)
		clack(b, 0, 320, 0.7, 0.9)
		clack(b, 0.06, 200, 0.5, 0.8)
		return b
	end,
	Notify_info = function()
		local b = newBuf(0.25)
		beep(b, 0, 880)
		beep(b, 0.1, 1320)
		return b
	end,
	Notify_success = function()
		local b = newBuf(0.35)
		beep(b, 0, 784)
		beep(b, 0.08, 988)
		beep(b, 0.16, 1175)
		return b
	end,
	Notify_warning = function()
		local b = newBuf(0.4)
		beep(b, 0, 660)
		beep(b, 0.12, 660)
		beep(b, 0.24, 660)
		return b
	end,
	Notify_error = function()
		local b = newBuf(0.5)
		addTone(b, 0, 0.4, 220, 0.9, { wave = "tri", decay = 7, partials = { { 1, 1 }, { 2, 0.3 } } })
		addTone(b, 0, 0.4, 110, 0.6, { wave = "tri", decay = 7 })
		return b
	end,
}

-- Retro: square-wave blips
local function blip(b, t, f, d)
	addTone(b, t, d or 0.07, f, 0.8, { wave = "square", decay = 9 })
end
THEMES.Retro = {
	Click = function()
		local b = newBuf(0.06)
		addTone(b, 0, 0.05, 600, 0.8, { wave = "square", decay = 40, sweepTo = 1000 })
		return b
	end,
	On = function()
		local b = newBuf(0.2)
		blip(b, 0, 523)
		blip(b, 0.065, 784)
		return b
	end,
	Off = function()
		local b = newBuf(0.2)
		blip(b, 0, 784)
		blip(b, 0.065, 523)
		return b
	end,
	Open = function()
		local b = newBuf(0.22)
		blip(b, 0, 392, 0.05)
		blip(b, 0.045, 523, 0.05)
		blip(b, 0.09, 659, 0.05)
		blip(b, 0.135, 784, 0.07)
		return b
	end,
	Close = function()
		local b = newBuf(0.22)
		blip(b, 0, 784, 0.05)
		blip(b, 0.045, 659, 0.05)
		blip(b, 0.09, 523, 0.05)
		blip(b, 0.135, 392, 0.07)
		return b
	end,
	Notify_info = function()
		local b = newBuf(0.3)
		blip(b, 0, 784, 0.09)
		blip(b, 0.1, 1047, 0.12)
		return b
	end,
	Notify_success = function()
		local b = newBuf(0.4)
		blip(b, 0, 523, 0.07)
		blip(b, 0.07, 659, 0.07)
		blip(b, 0.14, 784, 0.07)
		blip(b, 0.21, 1047, 0.12)
		return b
	end,
	Notify_warning = function()
		local b = newBuf(0.4)
		blip(b, 0, 330, 0.1)
		blip(b, 0.16, 330, 0.1)
		return b
	end,
	Notify_error = function()
		local b = newBuf(0.4)
		addTone(b, 0, 0.3, 300, 0.8, { wave = "square", decay = 6, sweepTo = 100 })
		return b
	end,
}

local soundLoadId = 0

-- Generates (once) and loads one theme. The old bank keeps playing until the new one is ready.
local function loadSoundTheme(parent, theme)
	local gens = THEMES[theme]
	if not gens or not parent or not parent.Parent then return end
	if not (writefile and isfile and getcustomasset and makefolder and isfolder) then
		warn("[xxx.com] no writefile/getcustomasset, using built-in fallback sounds")
		return
	end
	soundLoadId += 1
	local myId = soundLoadId
	local ok = pcall(function()
		if not isfolder(CONFIG.RootFolder) then makefolder(CONFIG.RootFolder) end
		if not isfolder(CONFIG.RootFolder .. "/sounds") then makefolder(CONFIG.RootFolder .. "/sounds") end
	end)
	if not ok then return end
	local newBank, made = {}, {}
	local function abandon()
		for _, snd in ipairs(made) do snd:Destroy() end
	end
	for name, gen in pairs(gens) do
		if soundLoadId ~= myId or not parent.Parent then return abandon() end
		local path = CONFIG.RootFolder .. "/sounds/" .. theme .. "_" .. name .. "_" .. CONFIG.SoundVersion .. ".wav"
		local okAsset, id = pcall(function()
			if not isfile(path) then
				seed = 1337
				writefile(path, wavBytes(normalize(gen(), 0.85)))
				task.wait()
			end
			return getcustomasset(path)
		end)
		if okAsset and type(id) == "string" and id ~= "" then
			local snd = Instance.new("Sound")
			snd.Name = name
			snd.SoundId = id
			snd.Volume = (CONFIG.SoundLevels[name] or 0.5) * (THEME_GAIN[theme] or 1)
			snd.Parent = parent
			newBank[name] = snd
			table.insert(made, snd)
		else
			warn("[xxx.com] could not prepare sound " .. theme .. "/" .. name)
		end
	end
	pcall(function() ContentProvider:PreloadAsync(made) end)
	if soundLoadId ~= myId or not parent.Parent then return abandon() end
	for _, snd in pairs(SoundBank) do snd:Destroy() end
	table.clear(SoundBank)
	for k, snd in pairs(newBank) do SoundBank[k] = snd end
end

----------------------------------------------------------------------
-- Library state
----------------------------------------------------------------------
local Library = {
	Flags = {},
	Accent = ACCENT_PRESETS.Silver,
	SoundsEnabled = true,
	NotificationsEnabled = true,
	SoundTheme = "Glass",
	HeadingFont = "Bold",
	_accentHooks = {},
	_fontHooks = {},
	_flagApi = {},
	_gui = nil,
	_notifHolder = nil,
	_notifList = {},
	_notifOrder = 0,
	PCClientState = "off", -- "off" | "loading" | "on"
	PCAutoHide = true,      -- hide the game's player list while the PC client is on (mobile only)
	_pcListeners = {},
}
local Window = {}
Window.__index = Window
local Tab = {}
Tab.__index = Tab

local function accentHook(fn)
	table.insert(Library._accentHooks, fn)
	fn(Library.Accent)
end

function Library:SetAccent(color)
	self.Accent = color
	for _, fn in ipairs(self._accentHooks) do pcall(fn, color) end
end

-- Heading fonts the user can pick (Settings > Heading font). The first entry is the name shown in the dropdown, the
-- second an Enum.Font name. Names are looked up safely, so one this Roblox build does not know is simply left out.
local HEADING_FONT_LIST = {
	{ "Pixel", "Arcade" }, { "Bold", "GothamBlack" }, { "Bubble", "FredokaOne" }, { "Heavy", "LuckiestGuy" },
	{ "Comic", "Bangers" }, { "Sci-Fi", "SciFi" }, { "Wide", "Michroma" }, { "Code", "Code" },
}
local HEADING_FONTS, HEADING_FONT_NAMES = {}, {}
for _, entry in ipairs(HEADING_FONT_LIST) do
	local okFont, font = pcall(function() return Enum.Font[entry[2]] end)
	if okFont and font then
		HEADING_FONTS[entry[1]] = font
		table.insert(HEADING_FONT_NAMES, entry[1])
	end
end

local headingLabels = {}
local function regHeading(label)
	table.insert(headingLabels, label)
	return label
end

function Library:SetHeadingFont(name)
	local font = HEADING_FONTS[name]
	if not font then return end
	self.HeadingFont = name
	T.Display = font
	for i = #headingLabels, 1, -1 do
		local l = headingLabels[i]
		if l.Parent then l.Font = font else table.remove(headingLabels, i) end
	end
	for _, fn in ipairs(self._fontHooks) do pcall(fn, font) end
end

function Library:SetSoundTheme(name, preview)
	if not THEMES[name] then return end
	self.SoundTheme = name
	if not self._gui then return end
	task.spawn(function()
		loadSoundTheme(self._gui, name)
		if preview and self.SoundTheme == name then self:PlaySound("Notify_success") end
	end)
end

function Library:PlaySound(kind)
	if not self.SoundsEnabled or not self._gui then return end
	local s
	local tpl = SoundBank[kind]
	if tpl then
		s = tpl:Clone()
	else
		local id = CONFIG.FallbackSounds[kind]
		if not id or id == "" then return end
		s = Instance.new("Sound")
		s.SoundId = id
		s.Volume = CONFIG.SoundVolume
	end
	s.Parent = self._gui
	s:Play()
	Debris:AddItem(s, 5)
end

----------------------------------------------------------------------
-- Notifications
----------------------------------------------------------------------
function Library:Notify(o)
	o = o or {}
	local holder = self._notifHolder
	if not holder then return end
	if not self.NotificationsEnabled and not o.Force then return end

	local width = 320
	local ntype = NOTIF_COLORS[o.Type] and o.Type or "info"
	local color = NOTIF_COLORS[ntype]
	local duration = o.Duration or 4
	local content = o.Content or ""
	local textH = content ~= "" and TextService:GetTextSize(content, 13, T.Regular, Vector2.new(width - 72, 1000)).Y or 0
	local height = content ~= "" and math.max(62, 34 + textH + 16) or 56

	self._notifOrder += 1
	local wrapper = new("Frame", {
		BackgroundTransparency = 1, Size = UDim2.fromOffset(width, height),
		LayoutOrder = self._notifOrder, Parent = holder,
	})
	-- CanvasGroup so the progress bar is clipped by the rounded corners
	local card = new("CanvasGroup", {
		Position = UDim2.fromOffset(60, 0), Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(1, 1, 1),
		GroupTransparency = 1, Parent = wrapper,
	})
	corner(card, 14)
	stroke(card, T.Stroke, 1, 0.5)
	new("UIGradient", {
		Color = ColorSequence.new(Color3.fromRGB(48, 48, 54), Color3.fromRGB(24, 24, 27)), Rotation = 90, Parent = card,
	})

	local badge = new("Frame", {
		Position = UDim2.fromOffset(14, 14), Size = UDim2.fromOffset(32, 32),
		BackgroundColor3 = color, BackgroundTransparency = 0.82, Parent = card,
	})
	corner(badge, 10)
	drawIcon(NOTIF_ICONS[ntype], 18, color, false, {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Parent = badge,
	})
	regHeading(new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(58, 13), Size = UDim2.new(1, -72, 0, 18),
		Font = T.Display, TextSize = 14, TextColor3 = T.Text, TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, Text = o.Title or CONFIG.Name, Parent = card,
	}))
	if content ~= "" then
		new("TextLabel", {
			BackgroundTransparency = 1, Position = UDim2.fromOffset(58, 33), Size = UDim2.new(1, -72, 0, textH),
			Font = T.Regular, TextSize = 13, TextColor3 = Color3.fromRGB(176, 176, 184), TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
			Text = content, Parent = card,
		})
	end
	local bar = new("Frame", {
		Position = UDim2.new(0, 0, 1, -2), Size = UDim2.new(1, 0, 0, 2), BackgroundColor3 = color,
		BackgroundTransparency = 0.25, BorderSizePixel = 0, Parent = card,
	})
	local hit = new("TextButton", { Text = "", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = card })

	local dismissed = false
	local function dismiss()
		if dismissed then return end
		dismissed = true
		for i, fn in ipairs(self._notifList) do
			if fn == dismiss then table.remove(self._notifList, i) break end
		end
		tween(card, 0.3, { Position = UDim2.fromOffset(60, 0), GroupTransparency = 1 }, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
		task.delay(0.3, function()
			if not wrapper.Parent then return end
			tween(wrapper, 0.22, { Size = UDim2.fromOffset(width, 0) })
			task.delay(0.22, function() wrapper:Destroy() end)
		end)
	end
	hit.MouseButton1Click:Connect(dismiss)

	table.insert(self._notifList, dismiss)
	if #self._notifList > 5 then self._notifList[1]() end

	tween(card, 0.45, { Position = UDim2.fromOffset(0, 0), GroupTransparency = 0 })
	local progress = tween(bar, duration, { Size = UDim2.new(0, 0, 0, 2) }, Enum.EasingStyle.Linear)
	progress.Completed:Connect(function(state)
		if state == Enum.PlaybackState.Completed then dismiss() end
	end)
	hit.MouseEnter:Connect(function() if not dismissed then progress:Pause() end end)
	hit.MouseLeave:Connect(function() if not dismissed then progress:Play() end end)
	self:PlaySound("Notify_" .. ntype)
end

----------------------------------------------------------------------
-- PC client (device spoofer). Ported from the Zenith script's "Fake PC Client" prompt.
--   Library:LoadPCClient()         fetch and run CONFIG.PCClientUrl once per session -> ok, err
--   Library:ShowPCClientPopup(o)   themed pop-up, returns at once. o.Callback(accepted, ok, err) runs once when it ends.
--                                  Optional: o.Title, o.Text, o.Hint
--   Library:PromptPCClient(o)      same pop-up, but yields until it ends -> accepted, ok, err
--   Tab:AddPCClientCards(o)        status card that opens the pop-up (defined next to AddLabel)
--   Library.PCClientState          "off" | "loading" | "on"
-- Needs HttpGet and loadstring from the executor. The remote script is third-party code and was not reviewed here.
-- UNVERIFIED: the pop-up wording says the game will treat the device as a PC. That is taken from the script's name
-- ("Fake PC Client" / "DEVICE-SPOOFER"), not from reading it. Change PC_BODY or pass o.Text if it does something else.
----------------------------------------------------------------------
-- Availability: the PC client is for phones and tablets only. On a real PC the loader refuses, the pop-up never opens and
-- the Settings card is not created. CONFIG.PCClientMobileOnly = false lifts this (for testing on a PC).
local function pcAllowed()
	if CONFIG.PCClientMobileOnly == false then return true end
	local okP, plat = pcall(function() return UserInputService:GetPlatform() end)
	if okP and (plat == Enum.Platform.Android or plat == Enum.Platform.IOS) then return true end
	return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
end

function Library:IsPCClientAvailable() return pcAllowed() end

-- Auto-hide: a game that sees a PC client puts up its own PLAYERS panel, which covers a phone screen. On a PC that panel is
-- closed with the Tab key, so the same key is sent here (VirtualInputManager, with the executor's keypress as a fallback).
-- The panel is found by text, never by a fixed path, and Tab is sent only while the panel is really on screen, so the toggle
-- can never open a panel that is already closed. If two Tab presses in a row do not close it, the panel is hidden directly
-- (Visible = false) and kept hidden; turning auto-hide off, or unloading the UI, undoes that direct hide.
-- UNVERIFIED in game: the Tab press needs VirtualInputManager (or keypress) to work on your mobile executor, and the panel is
-- matched by a title label from CONFIG.PCClientPanelTitles plus one column label from CONFIG.PCClientPanelMarkers.
local PCHider = { token = 0, running = false, label = nil, root = nil, conn = nil, restore = false, force = false, tries = 0 }

local function pcNorm(s) return (tostring(s):upper():gsub("%s+", "")) end
local function pcSet(list)
	local t = {}
	for _, v in ipairs(list or {}) do t[pcNorm(v)] = true end
	return t
end

local function pcHasMarker(root, markers)
	for _, d in ipairs(root:GetDescendants()) do
		if (d:IsA("TextLabel") or d:IsA("TextButton")) and markers[pcNorm(d.Text)] then return true end
	end
	return false
end

-- Returns the title label and the panel root (used only for the direct hide). The root is the largest ancestor that is not
-- a full-screen container (both sides at least 90% of the screen).
local function pcFindPanel(playerGui)
	local titles, markers = pcSet(CONFIG.PCClientPanelTitles), pcSet(CONFIG.PCClientPanelMarkers)
	local cam = workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
	for _, d in ipairs(playerGui:GetDescendants()) do
		if (d:IsA("TextLabel") or d:IsA("TextButton")) and titles[pcNorm(d.Text)]
			and not (Library._gui and d:IsDescendantOf(Library._gui)) then
			local anc, found = d.Parent, nil
			while anc and anc:IsA("GuiObject") do
				if pcHasMarker(anc, markers) then
					found = anc
					break
				end
				anc = anc.Parent
			end
			if found then
				local root, p = found, found.Parent
				while p and p:IsA("GuiObject") do
					local sz = p.AbsoluteSize
					if sz.X >= vp.X * 0.9 and sz.Y >= vp.Y * 0.9 then break end
					root, p = p, p.Parent
				end
				return d, root
			end
		end
	end
	return nil, nil
end

-- True while the object is drawn on screen: every GuiObject above it visible, its ScreenGui enabled, not faded out
-- (label or CanvasGroup) and inside the viewport.
local function pcShown(obj)
	if obj:IsA("TextLabel") or obj:IsA("TextButton") then
		if obj.TextTransparency >= 0.95 then return false end
	end
	local cur, gui = obj, false
	while cur do
		if cur:IsA("GuiObject") then
			if not cur.Visible then return false end
			if cur:IsA("CanvasGroup") and cur.GroupTransparency >= 0.95 then return false end
		elseif cur:IsA("LayerCollector") then
			if not cur.Enabled then return false end
			gui = true
			break
		end
		cur = cur.Parent
	end
	if not gui then return false end
	local cam = workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
	local pos, sz = obj.AbsolutePosition, obj.AbsoluteSize
	return sz.X > 0 and sz.Y > 0 and pos.X < vp.X and pos.Y < vp.Y and pos.X + sz.X > 0 and pos.Y + sz.Y > 0
end

-- One Tab press. Returns ok, method.
local function pcPressTab()
	local okV = pcall(function()
		local vim = game:GetService("VirtualInputManager")
		vim:SendKeyEvent(true, Enum.KeyCode.Tab, false, game)
		task.wait(0.05)
		vim:SendKeyEvent(false, Enum.KeyCode.Tab, false, game)
	end)
	if okV then return true, "VirtualInputManager" end
	if type(keypress) == "function" and type(keyrelease) == "function" then
		local okK = pcall(function()
			keypress(0x09) -- VK_TAB
			task.wait(0.05)
			keyrelease(0x09)
		end)
		if okK then return true, "keypress" end
	end
	return false, nil
end

-- Manual toggle (the "Toggle player list" button): sends Tab once. Returns ok, method.
function Library:TogglePCPlayerList()
	if not pcAllowed() then return false, nil end
	return pcPressTab()
end

local function pcRelease()
	if PCHider.conn then
		PCHider.conn:Disconnect()
		PCHider.conn = nil
	end
	local root = PCHider.root
	PCHider.root = nil
	if root and root.Parent and PCHider.restore then root.Visible = true end
	PCHider.restore = false
end

-- direct hide (fallback when Tab does nothing)
local function pcHide(root)
	pcRelease()
	PCHider.root = root
	PCHider.restore = root.Visible
	root.Visible = false
	PCHider.conn = root:GetPropertyChangedSignal("Visible"):Connect(function()
		if root.Visible and PCHider.root == root then root.Visible = false end
	end)
end

local function pcHiderSync()
	local want = Library.PCAutoHide and Library.PCClientState == "on" and pcAllowed()
	if not want then
		PCHider.token += 1
		PCHider.running = false
		PCHider.force = false
		PCHider.tries = 0
		pcRelease()
		return
	end
	if PCHider.running then return end
	PCHider.running = true
	local my = PCHider.token
	task.spawn(function()
		while PCHider.token == my do
			local label = PCHider.label
			if not (label and label.Parent) then
				PCHider.label, PCHider.root = nil, nil
				local lp = Players.LocalPlayer
				local pg = lp and lp:FindFirstChildOfClass("PlayerGui")
				if pg then PCHider.label, PCHider.root = pcFindPanel(pg) end
				label = PCHider.label
			end
			if label then
				if pcShown(label) then
					if PCHider.force then
						if PCHider.root then pcHide(PCHider.root) end
					elseif PCHider.tries >= 2 then
						PCHider.force = true
						warn("[xxx.com] Tab did not close the player list, hiding it directly instead")
					elseif not UserInputService:GetFocusedTextBox() then
						PCHider.tries += 1
						pcPressTab()
					end
				else
					PCHider.tries = 0 -- closed (or not there): the next time it shows up, Tab is tried again
				end
			end
			task.wait(PCHider.tries > 0 and 1.2 or 1.5)
		end
	end)
end

function Library:SetPCAutoHide(v)
	self.PCAutoHide = v == true
	pcHiderSync()
end

do
	local okEnv, active = pcall(function() return getgenv and getgenv().__xxxcom_pcclient == true end)
	if okEnv and active and pcAllowed() then Library.PCClientState = "on" end
end

local function pcSetState(state)
	Library.PCClientState = state
	for _, fn in ipairs(Library._pcListeners) do pcall(fn, state) end
	pcHiderSync()
end
pcHiderSync() -- the client may already be on from an earlier run of this script

function Library:LoadPCClient()
	if not pcAllowed() then return false, "the PC client is only available on mobile devices" end
	if self.PCClientState == "on" then return true end
	if self.PCClientState == "loading" then return false, "already loading" end
	local url = CONFIG.PCClientUrl
	if type(url) ~= "string" or url == "" then return false, "CONFIG.PCClientUrl is not set" end
	if type(loadstring) ~= "function" then return false, "this executor has no loadstring" end

	pcSetState("loading")
	local ok, err = pcall(function()
		local source = game:HttpGet(url)
		if type(source) ~= "string" or source == "" then error("empty response from the PC client URL", 0) end
		local runner, compileErr = loadstring(source)
		if type(runner) ~= "function" then error("PC client script did not compile: " .. tostring(compileErr), 0) end
		runner()
	end)
	if ok then
		pcall(function() if getgenv then getgenv().__xxxcom_pcclient = true end end)
		pcSetState("on")
		return true
	end
	pcSetState("off")
	return false, tostring(err)
end

local PC_POPUP_W = 380
local PC_BODY = "Makes the game treat this device as a PC client. Enable it now, or skip and turn it on later."
local PC_HINT = "Optional. Choose Not now to skip it."

-- dark text on a light accent, white text on a dark one
local function textOnColor(c)
	return (c.R * 0.299 + c.G * 0.587 + c.B * 0.114) > 0.55 and T.KnobOn or Color3.new(1, 1, 1)
end

local function shortError(err)
	local s = (tostring(err or "unknown error"):gsub("[\r\n].*$", ""))
	s = (s:gsub("^%s+", ""))
	if #s > 84 then s = s:sub(1, 81) .. "..." end
	return s
end

function Library:ShowPCClientPopup(o)
	o = o or {}
	local lib = self
	local gui = self._gui

	local settled = false
	local function settle(...)
		if settled then return end
		settled = true
		if o.Callback then task.spawn(o.Callback, ...) end
	end

	if not gui then
		settle(false)
		return nil
	end
	if not pcAllowed() then
		settle(false)
		return nil
	end
	if self.PCClientState == "on" then
		settle(true, true)
		return nil
	end
	if self._pcPopup then return self._pcPopup end

	local W = PC_POPUP_W
	local innerW = W - 56
	local bodyText = o.Text or PC_BODY
	local bodyH = math.ceil(TextService:GetTextSize(bodyText, 13, T.Regular, Vector2.new(innerW, 1000)).Y)
	local BADGE_Y = 26
	local TITLE_Y = BADGE_Y + 64 + 16
	local BODY_Y = TITLE_Y + 22 + 8
	local STATUS_Y = BODY_Y + bodyH + 16
	local BTN_Y = STATUS_Y + 34 + 16
	local H = BTN_Y + 42 + 24

	local conns, hooks = {}, {}
	local function onAccent(fn)
		table.insert(lib._accentHooks, fn)
		table.insert(hooks, fn)
		fn(lib.Accent)
	end

	-- scrim: swallows clicks so nothing behind the pop-up can be pressed
	local scrim = new("TextButton", {
		Name = "PCClientPopup", Text = "", AutoButtonColor = false, BorderSizePixel = 0,
		BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1),
		ZIndex = 50, Parent = gui,
	})
	local card = new("CanvasGroup", {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(W, H),
		BackgroundTransparency = 1, GroupTransparency = 1, Active = true, Parent = scrim,
	})
	corner(card, 20)
	local scale = new("UIScale", { Scale = 1, Parent = card })

	-- same surface as the main window: graphite gradient, hairline border, top sheen
	local bg = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(1, 1, 1), Parent = card })
	corner(bg, 20)
	stroke(bg, T.Stroke, 1, 0.4)
	new("UIGradient", {
		Color = ColorSequence.new(Color3.fromRGB(64, 64, 70), Color3.fromRGB(11, 11, 13)), Rotation = 90, Parent = bg,
	})
	local sheen = new("Frame", {
		Position = UDim2.fromOffset(28, 0), Size = UDim2.new(1, -56, 0, 1), BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0, Parent = bg,
	})
	new("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.5, 0.35), NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = sheen,
	})

	-- badge with a pulse ring that runs while the client loads
	local center = UDim2.fromOffset(W / 2, BADGE_Y + 32)
	local ring = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = center, Size = UDim2.fromOffset(64, 64),
		BackgroundTransparency = 1, Parent = card,
	})
	new("UICorner", { CornerRadius = UDim.new(0.5, 0), Parent = ring })
	local ringStroke = stroke(ring, T.Text, 2, 1)
	local badge = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = center, Size = UDim2.fromOffset(64, 64),
		BackgroundColor3 = Color3.new(1, 1, 1), Parent = card,
	})
	corner(badge, 20)
	new("UIGradient", {
		Color = ColorSequence.new(Color3.fromRGB(62, 62, 68), Color3.fromRGB(28, 28, 32)), Rotation = 90, Parent = badge,
	})
	local badgeStroke = stroke(badge, T.Stroke, 1.5, 0.15)
	drawIcon("Monitor", 30, T.Text, false, {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Parent = badge,
	})

	regHeading(new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(28, TITLE_Y), Size = UDim2.fromOffset(innerW, 22),
		Font = T.Display, TextSize = 18, TextColor3 = T.Text, Text = o.Title or "Fake PC Client", Parent = card,
	}))
	new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(28, BODY_Y), Size = UDim2.fromOffset(innerW, bodyH),
		Font = T.Regular, TextSize = 13, TextColor3 = Color3.fromRGB(176, 176, 184), TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center, TextYAlignment = Enum.TextYAlignment.Top, Text = bodyText,
		Parent = card,
	})

	-- status strip: hint, loading, success or error
	local status = new("Frame", {
		Position = UDim2.fromOffset(28, STATUS_Y), Size = UDim2.fromOffset(innerW, 34),
		BackgroundColor3 = Color3.fromRGB(20, 20, 23), BackgroundTransparency = 0.25, Parent = card,
	})
	corner(status, 10)
	stroke(status, T.Stroke, 1, 0.65)
	local function statusIcon(kind, color)
		return drawIcon(kind, 16, color, false, {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(20, 17), Visible = false, Parent = status,
		})
	end
	local icons = {
		ask = statusIcon("Info", T.Sub),
		loading = statusIcon("Loader", T.Text),
		ok = statusIcon("Success", NOTIF_COLORS.success),
		fail = statusIcon("Error", NOTIF_COLORS.error),
	}
	local statusText = new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(38, 0), Size = UDim2.new(1, -50, 1, 0),
		Font = T.Font, TextSize = 12, TextColor3 = T.Sub, TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, Text = "", Parent = status,
	})

	-- buttons
	local btnW = (innerW - 12) / 2
	local function makeButton(x, primary)
		local b = new("TextButton", {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(x + btnW / 2, BTN_Y + 21),
			Size = UDim2.fromOffset(btnW, 42), AutoButtonColor = false, BorderSizePixel = 0, Font = T.Bold,
			TextSize = 14, Text = "", Parent = card,
		})
		corner(b, 12)
		stroke(b, T.Stroke, 1, primary and 1 or 0.5)
		local press = new("UIScale", { Parent = b })
		local btn = { Inst = b, Enabled = true }
		local function rest() return primary and lib.Accent or Color3.fromRGB(34, 34, 38) end
		function btn.Paint()
			b.BackgroundColor3 = rest()
			b.TextColor3 = primary and textOnColor(lib.Accent) or T.Text
			b.BackgroundTransparency = btn.Enabled and 0 or 0.5
			b.TextTransparency = btn.Enabled and 0 or 0.45
		end
		function btn.SetEnabled(v)
			btn.Enabled = v
			btn.Paint()
		end
		b.MouseEnter:Connect(function()
			if btn.Enabled then
				tween(b, 0.15, { BackgroundColor3 = primary and lib.Accent:Lerp(Color3.new(1, 1, 1), 0.18) or Color3.fromRGB(48, 48, 54) })
			end
		end)
		b.MouseLeave:Connect(function()
			tween(press, 0.12, { Scale = 1 })
			if btn.Enabled then tween(b, 0.15, { BackgroundColor3 = rest() }) end
		end)
		b.MouseButton1Down:Connect(function()
			if btn.Enabled then tween(press, 0.1, { Scale = 0.96 }) end
		end)
		b.MouseButton1Up:Connect(function() tween(press, 0.12, { Scale = 1 }) end)
		b.MouseButton1Click:Connect(function()
			if btn.Enabled and btn.OnClick then
				lib:PlaySound("Click")
				btn.OnClick()
			end
		end)
		btn.Paint()
		return btn
	end
	local declineBtn = makeButton(28, false)
	local acceptBtn = makeButton(28 + btnW + 12, true)

	onAccent(function(c)
		badgeStroke.Color = c
		ringStroke.Color = c
		sheen.BackgroundColor3 = c
		acceptBtn.Paint()
	end)

	-- animation helpers
	local spinConn
	local pulse = {}
	local function setSpin(on)
		if spinConn then
			spinConn:Disconnect()
			spinConn = nil
		end
		icons.loading.Frame.Rotation = 0
		if on then
			spinConn = RunService.Heartbeat:Connect(function(dt)
				icons.loading.Frame.Rotation = (icons.loading.Frame.Rotation + dt * 360) % 360
			end)
		end
	end
	local function setPulse(on)
		for _, tw in ipairs(pulse) do tw:Cancel() end
		table.clear(pulse)
		ring.Size = UDim2.fromOffset(64, 64)
		ringStroke.Transparency = 1
		if not on then return end
		ringStroke.Transparency = 0.35
		local info = TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, -1)
		pulse[1] = TweenService:Create(ring, info, { Size = UDim2.fromOffset(104, 104) })
		pulse[2] = TweenService:Create(ringStroke, info, { Transparency = 1 })
		for _, tw in ipairs(pulse) do tw:Play() end
	end

	local view, lastErr = "ask", nil
	local function setView(v, msg)
		view = v
		for k, ic in pairs(icons) do ic.Frame.Visible = (k == v) end
		setSpin(v == "loading")
		setPulse(v == "loading")
		if v == "ask" then
			statusText.Text = o.Hint or PC_HINT
			statusText.TextColor3 = T.Sub
			acceptBtn.Inst.Text, declineBtn.Inst.Text = "Enable", "Not now"
			acceptBtn.SetEnabled(true)
			declineBtn.SetEnabled(true)
		elseif v == "loading" then
			statusText.Text = "Loading PC client..."
			statusText.TextColor3 = T.Text
			acceptBtn.Inst.Text, declineBtn.Inst.Text = "Loading...", "Hide"
			acceptBtn.SetEnabled(false)
			declineBtn.SetEnabled(true) -- a stuck download can always be dismissed; it keeps running in the background
		elseif v == "ok" then
			statusText.Text = "PC client is active"
			statusText.TextColor3 = NOTIF_COLORS.success
			acceptBtn.Inst.Text = "Done"
			acceptBtn.SetEnabled(false)
			declineBtn.SetEnabled(false)
		else
			statusText.Text = "Failed: " .. shortError(msg)
			statusText.TextColor3 = NOTIF_COLORS.error
			acceptBtn.Inst.Text, declineBtn.Inst.Text = "Retry", "Close"
			acceptBtn.SetEnabled(true)
			declineBtn.SetEnabled(true)
		end
	end

	-- scale to the viewport (phones included)
	local function baseScale()
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		return math.clamp(math.min(vp.X * 0.92 / W, vp.Y * 0.9 / H), 0.45, 1)
	end
	local base = baseScale()

	local closed = false
	local handle = {}
	local function close(instant)
		if closed then return end
		closed = true
		settle(false) -- no-op when a result was already reported
		if lib._pcPopup == handle then lib._pcPopup = nil end
		setSpin(false)
		setPulse(false)
		for _, c in ipairs(conns) do c:Disconnect() end
		table.clear(conns)
		for _, fn in ipairs(hooks) do
			for i = #lib._accentHooks, 1, -1 do
				if lib._accentHooks[i] == fn then table.remove(lib._accentHooks, i) end
			end
		end
		if instant then
			scrim:Destroy()
			return
		end
		tween(scrim, 0.2, { BackgroundTransparency = 1 })
		tween(card, 0.2, { GroupTransparency = 1 })
		tween(scale, 0.2, { Scale = base * 0.92 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		task.delay(0.25, function() scrim:Destroy() end)
	end
	handle.Close = close

	declineBtn.OnClick = function()
		if view == "fail" then settle(true, false, lastErr) end
		close()
	end
	acceptBtn.OnClick = function()
		if view ~= "ask" and view ~= "fail" then return end
		setView("loading")
		task.spawn(function()
			local ok, err = lib:LoadPCClient()
			if closed then return end
			if ok then
				setView("ok")
				lib:PlaySound("Notify_success")
				settle(true, true)
				task.delay(1.1, close)
			else
				lastErr = err
				setView("fail", err)
				lib:PlaySound("Notify_error")
			end
		end)
	end

	-- click outside the card = Not now (only before anything has been started)
	scrim.MouseButton1Click:Connect(function()
		if view == "ask" and declineBtn.OnClick then declineBtn.OnClick() end
	end)
	-- Enter = Enable / Retry
	table.insert(conns, UserInputService.InputBegan:Connect(function(input, gp)
		if gp or UserInputService:GetFocusedTextBox() then return end
		if input.UserInputType ~= Enum.UserInputType.Keyboard then return end
		if input.KeyCode == Enum.KeyCode.Return and acceptBtn.Enabled then acceptBtn.OnClick() end
	end))
	if workspace.CurrentCamera then
		table.insert(conns, workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			if closed then return end
			base = baseScale()
			scale.Scale = base
		end))
	end

	lib._pcPopup = handle
	setView("ask")
	scale.Scale = base * 0.9
	lib:PlaySound("Open")
	tween(scrim, 0.25, { BackgroundTransparency = 0.45 })
	tween(card, 0.3, { GroupTransparency = 0 })
	tween(scale, 0.45, { Scale = base }, Enum.EasingStyle.Back)
	return handle
end

-- Yields until the pop-up ends. Returns accepted, ok, err (accepted = false when the user skipped it).
function Library:PromptPCClient(o)
	o = o or {}
	local result, waiting = nil, nil
	local opts = table.clone(o)
	opts.Callback = function(...)
		result = table.pack(...)
		if o.Callback then pcall(o.Callback, ...) end
		if waiting then task.spawn(waiting) end
	end
	if self._pcPopup then return false end -- one pop-up at a time; this call would never get its callback
	if not self:ShowPCClientPopup(opts) and not result then return false end
	if not result then
		waiting = coroutine.running()
		coroutine.yield()
	end
	return table.unpack(result, 1, result.n)
end

-- Called from Window:Destroy: closes the pop-up and drops the status listeners of the cards that are going away.
function Library:_closePCUi()
	local p = self._pcPopup
	if p then p.Close(true) end
	self._pcListeners = {}
	PCHider.token += 1 -- stop the auto-hide loop and show the game's player list again
	PCHider.running = false
	pcRelease()
end

----------------------------------------------------------------------
-- Config save / load (needs executor filesystem functions)
----------------------------------------------------------------------
local function safeName(n)
	return (tostring(n or "default"):gsub("[^%w_%-]", "_"))
end

function Library:SaveConfig(name)
	if not (writefile and makefolder and isfolder) then return false, "executor has no filesystem functions" end
	local data = {}
	for flag, api in pairs(self._flagApi) do
		local ok, v = pcall(api.get)
		if ok and v ~= nil then data[flag] = v end
	end
	local ok, err = pcall(function()
		if not isfolder(CONFIG.RootFolder) then makefolder(CONFIG.RootFolder) end
		if not isfolder(CONFIG.ConfigFolder) then makefolder(CONFIG.ConfigFolder) end
		writefile(CONFIG.ConfigFolder .. "/" .. safeName(name) .. ".json", HttpService:JSONEncode(data))
	end)
	return ok, err
end

function Library:LoadConfig(name)
	if not (readfile and isfile) then return false, "executor has no filesystem functions" end
	local path = CONFIG.ConfigFolder .. "/" .. safeName(name) .. ".json"
	if not isfile(path) then return false, "config not found" end
	local ok, data = pcall(function() return HttpService:JSONDecode(readfile(path)) end)
	if not ok or type(data) ~= "table" then return false, "config file is not valid JSON" end
	for flag, v in pairs(data) do
		local api = self._flagApi[flag]
		if api then pcall(api.set, v) end
	end
	return true
end

----------------------------------------------------------------------
-- Window
----------------------------------------------------------------------
function Window:_bind(signal, fn)
	local c = signal:Connect(fn)
	table.insert(self._conns, c)
	return c
end

-- Registers a function that runs once when the window is destroyed (before connections are dropped).
-- Used by feature modules (AddFarmCards) to release input, destroy parts and unbind render steps.
function Window:_onCleanup(fn)
	table.insert(self._cleanups, fn)
end

function Window:_cancelListen()
	if self._listening then
		self._listening.cancel()
		self._listening = nil
	end
end

function Window:_closePopup()
	local p = self._popup
	if p then
		self._popup = nil
		p.close()
	end
end

-- True for emoji and for the invisible characters that glue emoji together (variation selectors, joiners, keycaps).
local function isEmojiCodepoint(cp)
	return (cp >= 0x1F000 and cp <= 0x1FAFF) or (cp >= 0x2300 and cp <= 0x23FF) or (cp >= 0x2600 and cp <= 0x27BF)
		or (cp >= 0x2B00 and cp <= 0x2BFF) or (cp >= 0xFE00 and cp <= 0xFE0F) or (cp >= 0xE0020 and cp <= 0xE007F)
		or cp == 0x200D or cp == 0x20E3
end

local function stripEmoji(s)
	local ok, out = pcall(function()
		local parts = {}
		for _, cp in utf8.codes(s) do
			if not isEmojiCodepoint(cp) then parts[#parts + 1] = utf8.char(cp) end
		end
		return table.concat(parts)
	end)
	return ok and out or s
end

local function tidyName(s)
	s = s:gsub("%s+", " ")
	s = s:gsub("^[%s%-%|:~]+", ""):gsub("[%s%-%|:~]+$", "")
	return s
end

-- Game name without emoji and without bracketed tags: "[(stadium emoji)] Alkedion PvP" becomes "Alkedion PvP".
local function cleanGameName(name)
	local original = tostring(name or "")
	local s = stripEmoji(original)
	local prev
	repeat
		prev = s
		s = s:gsub("%b[]", ""):gsub("%b()", ""):gsub("%b{}", ""):gsub("%b<>", "")
	until s == prev
	s = tidyName(s)
	if s == "" then
		-- the whole name was a tag: keep its words and drop only the bracket characters
		s = tidyName((stripEmoji(original):gsub("[%[%](){}<>]", "")))
	end
	return s ~= "" and s or "Unknown game"
end

-- Name of the place that is running. Resolved in the background so the window never waits on the network.
local function fetchGameName(callback)
	task.spawn(function()
		local name
		local ok, info = pcall(function() return MarketplaceService:GetProductInfo(game.PlaceId) end)
		if ok and type(info) == "table" and type(info.Name) == "string" and info.Name ~= "" then
			name = info.Name
		elseif type(game.Name) == "string" and game.Name ~= "" and game.Name ~= "Game" then
			name = game.Name
		else
			name = "Unknown game"
		end
		callback(cleanGameName(name))
	end)
end

function Library:CreateWindow(o)
	o = o or {}
	local W, H = CONFIG.WindowSize.X, CONFIG.WindowSize.Y

	pcall(function()
		local genv = getgenv and getgenv()
		if genv and genv.__xxxcom_window then genv.__xxxcom_window:Destroy() end
	end)

	local win = setmetatable({
		Visible = false, _conns = {}, _cleanups = {}, _binds = {}, _tabs = {}, _active = nil, _listening = nil, _popup = nil,
		_toggleKey = o.ToggleKey or Enum.KeyCode.RightShift, _destroyed = false,
	}, Window)

	local gui = new("ScreenGui", {
		Name = CONFIG.GuiName, ResetOnSpawn = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 1000, IgnoreGuiInset = true,
	})
	protectGui(gui)
	win._gui = gui
	Library._gui = gui
	pcall(function() if getgenv then getgenv().__xxxcom_window = win end end)
	task.spawn(loadSoundTheme, gui, Library.SoundTheme)

	-- notification holder (bottom right, outside the window so it works while the menu is closed)
	local holder = new("Frame", {
		AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -18, 1, -18), Size = UDim2.new(0, 300, 1, -36),
		BackgroundTransparency = 1, Parent = gui,
	})
	new("UIListLayout", {
		SortOrder = Enum.SortOrder.LayoutOrder, VerticalAlignment = Enum.VerticalAlignment.Bottom,
		HorizontalAlignment = Enum.HorizontalAlignment.Right, Padding = UDim.new(0, 8), Parent = holder,
	})
	Library._notifHolder = holder

	-- draggable holder (1x1 px) -> main window scaled by UIScale
	local drag = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(1, 1),
		BackgroundTransparency = 1, Parent = gui,
	})
	local main = new("CanvasGroup", {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(W, H),
		BackgroundTransparency = 1, GroupTransparency = 1, Visible = false, Parent = drag,
	})
	corner(main, 20)
	local uiScale = new("UIScale", { Scale = 1, Parent = main })
	win._main, win._scale, win._drag = main, uiScale, drag

	-- Desktop: fit the viewport. Touch devices without a keyboard get a smaller window so the game stays visible.
	-- win._userScale is the "UI size" setting on top of that.
	local function baseScale()
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
			return math.clamp(math.min(vp.X * 0.78 / W, vp.Y * 0.70 / H), 0.35, 0.85)
		end
		return math.clamp(math.min(vp.X / (W + 40), vp.Y / (H + 40)), 0.5, 1)
	end
	win._userScale = 1
	function win:_updateScale(animate)
		self._baseScale = baseScale() * self._userScale
		if self.Visible then
			if animate then tween(uiScale, 0.2, { Scale = self._baseScale }) else uiScale.Scale = self._baseScale end
		end
	end
	win._baseScale = baseScale()
	uiScale.Scale = win._baseScale
	if workspace.CurrentCamera then
		win:_bind(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"), function() win:_updateScale(false) end)
	end

	local bg = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(1, 1, 1), Parent = main })
	corner(bg, 20)
	stroke(bg, T.Stroke, 1, 0.4)
	new("UIGradient", {
		Color = ColorSequence.new(Color3.fromRGB(64, 64, 70), Color3.fromRGB(11, 11, 13)),
		Rotation = 90, Parent = bg,
	})
	local sheen = new("Frame", {
		Position = UDim2.fromOffset(28, 0), Size = UDim2.new(1, -56, 0, 1), BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0, Parent = bg,
	})
	new("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.5, 0.6), NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = sheen,
	})

	-- header
	local header = new("Frame", { Size = UDim2.new(1, 0, 0, 56), BackgroundTransparency = 1, Parent = main })
	-- title (two-tone) and game name; the box stops before the search field. Plain text only: no outline, no
	-- background. The colours are grey gradients from CONFIG.
	local titleBox = new("Frame", {
		Position = UDim2.fromOffset(16, 0), Size = UDim2.new(1, -(16 + 200 + 16 + 12), 1, 0), BackgroundTransparency = 1,
		ClipsDescendants = true, Parent = header,
	})
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal, VerticalAlignment = Enum.VerticalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 12), Parent = titleBox,
	})
	local titleText = o.Name or CONFIG.Name
	local titleBase, titleExt = titleText:match("^(.-)(%..*)$")
	if not titleBase or titleBase == "" then titleBase, titleExt = titleText, "" end
	local titleWrap = new("Frame", {
		AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 24), BackgroundTransparency = 1,
		LayoutOrder = 1, Parent = titleBox,
	})
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal, VerticalAlignment = Enum.VerticalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder, Parent = titleWrap,
	})
	local function titlePart(text, topColor, bottomColor, order)
		local lbl = new("TextLabel", {
			AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 24), BackgroundTransparency = 1,
			Font = T.Display, TextSize = CONFIG.TitleSize, TextColor3 = Color3.new(1, 1, 1), Text = text,
			LayoutOrder = order, Parent = titleWrap,
		})
		new("UIGradient", { Color = ColorSequence.new(topColor, bottomColor), Rotation = 90, Parent = lbl })
		return regHeading(lbl)
	end
	titlePart(titleBase, CONFIG.TitleBaseTop, CONFIG.TitleBaseBottom, 1)
	if titleExt ~= "" then titlePart(titleExt, CONFIG.TitleExtTop, CONFIG.TitleExtBottom, 2) end

	-- game name: thin divider line + grey gradient text
	local gameBox = new("Frame", {
		AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 24), BackgroundTransparency = 1,
		LayoutOrder = 2, Visible = o.ShowGame ~= false, Parent = titleBox,
	})
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal, VerticalAlignment = Enum.VerticalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 10), Parent = gameBox,
	})
	new("Frame", {
		Size = UDim2.fromOffset(1, 14), BackgroundColor3 = T.Stroke, BackgroundTransparency = 0.3,
		BorderSizePixel = 0, LayoutOrder = 1, Parent = gameBox,
	})
	local GAME_TEXT_SIZE = 14
	local gameText = ""
	local gameLabel = regHeading(new("TextLabel", {
		Size = UDim2.fromOffset(40, 24), BackgroundTransparency = 1, Font = T.Display, TextSize = GAME_TEXT_SIZE,
		TextColor3 = Color3.new(1, 1, 1), TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
		Text = "", LayoutOrder = 2, Parent = gameBox,
	}))
	-- centred text moves down by half of the top padding, so double the wanted shift
	padding(gameLabel, 0, 0, CONFIG.GameBaselineShift * 2, 0)
	new("UIGradient", { Color = ColorSequence.new(CONFIG.GameTop, CONFIG.GameBottom), Rotation = 90, Parent = gameLabel })
	-- The label is as wide as its text (up to CONFIG.GameNameMaxWidth); measured again whenever the heading font changes.
	local function fitGame()
		local okSize, sz = pcall(TextService.GetTextSize, TextService, gameText, GAME_TEXT_SIZE, T.Display, Vector2.new(1000, 24))
		local w = okSize and math.ceil(sz.X) + 2 or CONFIG.GameNameMaxWidth
		gameLabel.Size = UDim2.fromOffset(math.min(w, CONFIG.GameNameMaxWidth), 24)
	end
	table.insert(Library._fontHooks, fitGame)
	function win:SetGame(name)
		name = tostring(name or "")
		if name == "" then name = "Unknown game" end
		gameText = name
		gameLabel.Text = name
		fitGame()
	end
	if o.Game and o.Game ~= "" then
		win:SetGame(o.Game)
	else
		win:SetGame("Loading...")
		fetchGameName(function(name)
			if not win._destroyed then win:SetGame(name) end
		end)
	end

	local searchFrame = new("Frame", {
		AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -16, 0.5, 0), Size = UDim2.fromOffset(200, 34),
		BackgroundColor3 = Color3.fromRGB(34, 34, 38), Parent = header,
	})
	corner(searchFrame, 12)
	local searchStroke = stroke(searchFrame, T.Stroke, 1, 0.5)
	drawIcon("Search", 16, T.Sub, false, { Position = UDim2.fromOffset(12, 9), Parent = searchFrame })
	local searchBox = new("TextBox", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(38, 0), Size = UDim2.new(1, -46, 1, 0),
		Font = T.Font, TextSize = 13, TextColor3 = T.Text, PlaceholderText = "Search", PlaceholderColor3 = T.Sub,
		TextXAlignment = Enum.TextXAlignment.Left, ClearTextOnFocus = false, Text = "", Parent = searchFrame,
	})
	searchBox.Focused:Connect(function() tween(searchStroke, 0.2, { Transparency = 0.05 }) end)
	searchBox.FocusLost:Connect(function() tween(searchStroke, 0.2, { Transparency = 0.5 }) end)

	-- pages + bottom tab bar
	win._pages = new("Frame", {
		Position = UDim2.fromOffset(16 - CONFIG.PageInset, 56), Size = UDim2.new(1, -(32 - CONFIG.PageInset * 2), 1, -56 - 52),
		BackgroundTransparency = 1, ClipsDescendants = true, Parent = main,
	})
	win._empty = new("TextLabel", {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(240, 24),
		BackgroundTransparency = 1, Font = T.Font, TextSize = 14, TextColor3 = T.Sub, Text = "No results",
		Visible = false, ZIndex = 5, Parent = win._pages,
	})
	-- the bar has no fill of its own, so it shows the same gradient as the window
	local tabBarFrame = new("Frame", {
		Position = UDim2.new(0, 0, 1, -52), Size = UDim2.new(1, 0, 0, 52),
		BackgroundTransparency = 1, BorderSizePixel = 0, Parent = main,
	})
	new("Frame", {
		Position = UDim2.fromOffset(0, 55), Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = T.Stroke,
		BackgroundTransparency = 0.7, BorderSizePixel = 0, Parent = main,
	})
	new("Frame", {
		Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = T.Stroke, BackgroundTransparency = 0.6,
		BorderSizePixel = 0, Parent = tabBarFrame,
	})
	win._tabBar = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Parent = tabBarFrame })
	padding(win._tabBar, 16, 16, 0, 0)
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal, VerticalAlignment = Enum.VerticalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6), Parent = win._tabBar,
	})

	-- dragging
	local function makeDraggable(handle, target, onTap, clamp)
		local dragging, moved, dragStart, startPos = false, false, nil, nil
		handle.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging, moved = true, false
				dragStart, startPos = input.Position, target.Position
				local c
				c = input.Changed:Connect(function()
					if input.UserInputState == Enum.UserInputState.End then
						dragging = false
						if c then c:Disconnect() end
						if not moved and onTap then onTap() end
					end
				end)
			end
		end)
		win:_bind(UserInputService.InputChanged, function(input)
			if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
				local d = input.Position - dragStart
				if d.Magnitude > 6 then moved = true end
				if moved then
					local p = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
					target.Position = clamp and clamp(p) or p
				end
			end
		end)
	end
	makeDraggable(header, drag, nil, function(p)
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		return UDim2.new(p.X.Scale, math.clamp(p.X.Offset, -vp.X / 2, vp.X / 2), p.Y.Scale, math.clamp(p.Y.Offset, -vp.Y / 2, vp.Y / 2))
	end)

	-- floating button for devices without a keyboard
	local wantFloating = o.FloatingButton
	if wantFloating == nil then wantFloating = UserInputService.TouchEnabled end
	if wantFloating then
		local fb = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 36, 0.5, 0), Size = UDim2.fromOffset(44, 44),
			BackgroundColor3 = Color3.fromRGB(24, 24, 27), Parent = gui,
		})
		corner(fb, 22)
		local fbStroke = stroke(fb, T.Stroke, 1.5, 0.2)
		drawIcon("Menu", 20, T.Text, false, {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Parent = fb,
		})
		accentHook(function(c) fbStroke.Color = c end)
		local fbHit = new("TextButton", { Text = "", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = fb })
		makeDraggable(fbHit, fb, function() win:SetVisible(not win.Visible) end)
	end

	-- search. Cards hidden by a feature module (it.gated, see Tab:_syncItem) stay hidden whatever the search says.
	function win:_applySearch(q)
		q = q:lower()
		local first
		for _, tab in ipairs(self._tabs) do
			local any = false
			for _, it in ipairs(tab._items) do
				it.searchOk = q == "" or it.key:find(q, 1, true) ~= nil
				tab:_syncItem(it)
				if it.visible then any = true end
			end
			tab._hasMatch = any
			tab:_reflow(false)
			if any and not first then first = tab end
		end
		self._empty.Visible = q ~= "" and not first
		if q ~= "" and self._active and not self._active._hasMatch and first then self:SelectTab(first) end
	end
	searchBox:GetPropertyChangedSignal("Text"):Connect(function() win:_applySearch(searchBox.Text) end)

	-- global key handling: key rebinding, bound toggles, menu key
	win:_bind(UserInputService.InputBegan, function(input, gp)
		if win._listening and input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode ~= Enum.KeyCode.Unknown then
			local l = win._listening
			win._listening = nil
			if input.KeyCode == Enum.KeyCode.Escape then l.apply(nil) else l.apply(input.KeyCode) end
			return
		end
		if gp or UserInputService:GetFocusedTextBox() then return end
		if input.UserInputType ~= Enum.UserInputType.Keyboard then return end
		if win._toggleKey and input.KeyCode == win._toggleKey then
			win:SetVisible(not win.Visible)
			return
		end
		for _, b in ipairs(win._binds) do
			local k = b.key.Get()
			if k and k == input.KeyCode then task.spawn(b.fire) end
		end
	end)

	-- smooth mouse-wheel scrolling; touch and drag keep the engine's own scrolling
	local function mouseOver(frame)
		local m = UserInputService:GetMouseLocation()
		local p, sz = frame.AbsolutePosition, frame.AbsoluteSize
		return m.X >= p.X and m.X <= p.X + sz.X and m.Y >= p.Y and m.Y <= p.Y + sz.Y
	end
	win:_bind(UserInputService.InputChanged, function(input)
		if input.UserInputType ~= Enum.UserInputType.MouseWheel or not win.Visible then return end
		local tab = win._active
		if not tab or not mouseOver(win._pages) then return end
		local sc = tab._scroll
		sc.target = (sc.active and sc.target or sc.current) - input.Position.Z * 84
		sc.active = true
	end)
	win:_bind(UserInputService.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
			local tab = win._active
			if tab then tab._scroll.active = false end
		end
	end)
	win:_bind(RunService.RenderStepped, function(dt)
		local tab = win._active
		if not tab then return end
		local page, sc = tab.Page, tab._scroll
		if not sc.active then
			sc.current = page.CanvasPosition.Y
			return
		end
		local maxY = math.max(0, page.AbsoluteCanvasSize.Y - page.AbsoluteWindowSize.Y)
		sc.target = math.clamp(sc.target, 0, maxY)
		sc.current += (sc.target - sc.current) * (1 - math.exp(-dt * 13))
		if math.abs(sc.target - sc.current) < 0.5 then
			sc.current = sc.target
			sc.active = false
		end
		page.CanvasPosition = Vector2.new(0, sc.current)
	end)

	return win
end

function Window:SetVisible(v)
	if self._destroyed or v == self.Visible then return end
	self:_closePopup()
	self.Visible = v
	local main, scale = self._main, self._scale
	Library:PlaySound(v and "Open" or "Close")
	if v then
		main.Visible = true
		main.GroupTransparency = 1
		scale.Scale = self._baseScale * 0.9
		tween(main, 0.3, { GroupTransparency = 0 })
		tween(scale, 0.45, { Scale = self._baseScale }, Enum.EasingStyle.Back)
	else
		tween(main, 0.2, { GroupTransparency = 1 })
		tween(scale, 0.2, { Scale = self._baseScale * 0.92 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		task.delay(0.22, function()
			if not self._destroyed and not self.Visible then main.Visible = false end
		end)
	end
end

-- mult multiplies the automatic window scale (0.5 to 1.3)
function Window:SetUIScale(mult)
	self._userScale = math.clamp(tonumber(mult) or 1, 0.5, 1.3)
	self:_updateScale(true)
end

function Window:Open() self:SetVisible(true) end

function Window:Center()
	tween(self._drag, 0.4, { Position = UDim2.fromScale(0.5, 0.5) })
end

function Window:Destroy()
	if self._destroyed then return end
	self._destroyed = true
	self:_closePopup()
	Library:_closePCUi()
	-- feature modules release their own resources first (held keys, parts, render steps), newest first
	for i = #self._cleanups, 1, -1 do pcall(self._cleanups[i]) end
	table.clear(self._cleanups)
	for _, c in ipairs(self._conns) do c:Disconnect() end
	table.clear(self._conns)
	Library._accentHooks = {}
	Library._fontHooks = {}
	table.clear(headingLabels)
	Library._flagApi = {}
	Library._notifHolder = nil
	Library._notifList = {}
	Library._gui = nil
	table.clear(SoundBank)
	self._gui:Destroy()
	pcall(function() if getgenv and getgenv().__xxxcom_window == self then getgenv().__xxxcom_window = nil end end)
end

----------------------------------------------------------------------
-- Tabs
----------------------------------------------------------------------
function Window:AddTab(o)
	o = o or {}
	local name = o.Name or "Tab"
	local tab = setmetatable({ Window = self, Name = name, _items = {}, _hasMatch = true, _scroll = { target = 0, current = 0, active = false } }, Tab)

	-- The canvas height is set by Tab:_reflow, cards are positioned by hand (no list layout)
	local page = new("ScrollingFrame", {
		Name = name, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0,
		ScrollBarThickness = 0, ScrollBarImageTransparency = 1, CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.None, ScrollingDirection = Enum.ScrollingDirection.Y,
		Visible = false, Parent = self._pages,
	})
	tab.Page = page

	-- tab button at the bottom: icon only, expands with its name when selected
	local function measureExpanded()
		return 38 + TextService:GetTextSize(name, 14, T.Display, Vector2.new(1000, 100)).X + 16
	end
	local expanded = measureExpanded()
	local btn = new("TextButton", {
		Text = "", AutoButtonColor = false, BackgroundColor3 = Color3.fromRGB(64, 64, 70), BackgroundTransparency = 1,
		Size = UDim2.fromOffset(38, 38), LayoutOrder = #self._tabs + 1, ClipsDescendants = true, Parent = self._tabBar,
	})
	corner(btn, 12)
	local icon = drawIcon(o.Icon or "Home", 20, T.Sub, false, {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(19, 19), Parent = btn,
	})
	local label = new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(38, 0), Size = UDim2.new(1, -38, 1, 0),
		Font = T.Display, TextSize = 14, TextColor3 = T.Text, TextXAlignment = Enum.TextXAlignment.Left,
		TextTransparency = 1, Text = name, Parent = btn,
	})
	regHeading(label)
	local selected = false
	table.insert(Library._fontHooks, function()
		expanded = measureExpanded()
		if selected then tween(btn, 0.2, { Size = UDim2.fromOffset(expanded, 38) }) end
	end)
	btn.MouseEnter:Connect(function()
		if not selected then icon:TweenColor(T.Text, 0.15) end
	end)
	btn.MouseLeave:Connect(function()
		if not selected then icon:TweenColor(T.Sub, 0.15) end
	end)
	btn.MouseButton1Click:Connect(function()
		Library:PlaySound("Click")
		self:SelectTab(tab)
	end)
	function tab:_setSelected(v, instant)
		selected = v
		icon:SetFilled(v)
		local d = instant and 0 or 0.3
		tween(btn, d, { Size = UDim2.fromOffset(v and expanded or 38, 38), BackgroundTransparency = v and 0.15 or 1 })
		tween(label, d, { TextTransparency = v and 0 or 1 })
		icon:TweenColor(v and T.Text or T.Sub, d)
	end

	table.insert(self._tabs, tab)
	if not self._active then self:SelectTab(tab, true) end
	return tab
end

function Window:SelectTab(tab, instant)
	if self._active == tab then return end
	self:_closePopup()
	local old = self._active
	if old then
		old.Page.Visible = false
		old:_setSelected(false, instant)
	end
	self._active = tab
	tab:_setSelected(true, instant)
	tab.Page.Visible = true
	if not instant then
		tab.Page.Position = UDim2.fromOffset(0, 16)
		tween(tab.Page, 0.35, { Position = UDim2.fromOffset(0, 0) })
	end
end

----------------------------------------------------------------------
-- Cards and shared effects
----------------------------------------------------------------------
local CARD_STROKE_T = 0.4 -- resting transparency of every card border (lower = more visible)

local function ripple(win, card, input)
	local scale = win._scale.Scale
	local inset = GuiService:GetGuiInset()
	local x = (input.Position.X + inset.X - card.AbsolutePosition.X) / scale
	local y = (input.Position.Y + inset.Y - card.AbsolutePosition.Y) / scale
	local r = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(0, 0),
		BackgroundColor3 = Color3.new(1, 1, 1), BackgroundTransparency = 0.88, ZIndex = 0, Parent = card,
	})
	corner(r, 999)
	local size = math.max(card.AbsoluteSize.X, card.AbsoluteSize.Y) * 2.4 / scale
	tween(r, 0.55, { Size = UDim2.fromOffset(size, size), BackgroundTransparency = 1 })
	Debris:AddItem(r, 0.6)
end

local function attachFx(win, card, hit)
	local cardStroke = card:FindFirstChildOfClass("UIStroke")
	hit.MouseEnter:Connect(function()
		tween(card, 0.2, { BackgroundColor3 = T.CardHover })
		if cardStroke then tween(cardStroke, 0.2, { Transparency = 0.2 }) end
	end)
	hit.MouseLeave:Connect(function()
		tween(card, 0.2, { BackgroundColor3 = T.Card })
		if cardStroke then tween(cardStroke, 0.2, { Transparency = CARD_STROKE_T }) end
	end)
	hit.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			ripple(win, card, input)
		end
	end)
end

-- Width available to text inside a card, used to size Label cards before they exist
local function cardInnerWidth(wide)
	local avail = CONFIG.WindowSize.X - 32
	local colW = wide and avail or (avail - CONFIG.CardGap) / 2
	return math.floor(colW - 28)
end

-- Two-column flow: every card goes into the shorter column (left on a tie), so there are no gaps under shorter
-- cards. A Wide card takes a whole row and starts below both columns. An open dropdown card grows (item.openH)
-- and pushes down only the cards below it in its own column; no card ever changes column.
-- Cards with it.visible == false are skipped (see Tab:_syncItem).
function Tab:_reflow(animate)
	local gap, inset = CONFIG.CardGap, CONFIG.PageInset
	local bottom = CONFIG.PageTop

	-- col: 0 left, 1 right, 2 full width
	local function place(it, col, y, h, vh)
		bottom = math.max(bottom, y + vh)
		local pos, size
		if col == 2 then
			pos = UDim2.fromOffset(inset, y)
			size = UDim2.new(1, -inset * 2, 0, vh)
		elseif col == 0 then
			pos = UDim2.fromOffset(inset, y)
			size = UDim2.new(0.5, -(inset + gap / 2), 0, vh)
		else
			pos = UDim2.new(0.5, gap / 2, 0, y)
			size = UDim2.new(0.5, -(inset + gap / 2), 0, vh)
		end
		if it._tw then
			it._tw:Cancel()
			it._tw = nil
		end
		if animate then
			it._tw = tween(it.frame, 0.28, { Position = pos, Size = size })
		else
			it.frame.Position = pos
			it.frame.Size = size
		end
	end

	-- Columns are decided from the CLOSED heights only (yLc / yRc), so a card never changes column when a dropdown
	-- opens. The real positions (yLa / yRa) add the extra height of open cards above, in the same column only.
	local yLc, yRc = CONFIG.PageTop, CONFIG.PageTop
	local yLa, yRa = CONFIG.PageTop, CONFIG.PageTop
	for _, it in ipairs(self._items) do
		if it.visible then
			local h = it.height
			local vh = math.max(h, it.openH or 0)
			if it.wide then
				local yc, ya = math.max(yLc, yRc), math.max(yLa, yRa)
				place(it, 2, ya, h, vh)
				yLc, yRc = yc + h + gap, yc + h + gap
				yLa, yRa = ya + vh + gap, ya + vh + gap
			elseif it.side == "left" or (it.side ~= "right" and yLc <= yRc) then
				place(it, 0, yLa, h, vh)
				yLc += h + gap
				yLa += vh + gap
			else
				place(it, 1, yRa, h, vh)
				yRc += h + gap
				yRa += vh + gap
			end
		end
	end
	self.Page.CanvasSize = UDim2.fromOffset(0, bottom + CONFIG.PageBottom)
end

-- Lays the tab out once, on the next resumption, however many cards were added before it. Used while cards are created.
function Tab:_queueReflow()
	if self._reflowQueued then return end
	self._reflowQueued = true
	task.defer(function()
		self._reflowQueued = false
		if not self.Window._destroyed then self:_reflow(false) end
	end)
end

-- A card is shown only when the search matches it (it.searchOk, nil counts as a match) AND no feature module has
-- hidden it (it.gated). Every writer of it.visible goes through here, so search can never undo a gate.
-- Call Tab:_reflow afterwards.
function Tab:_syncItem(it)
	it.visible = it.searchOk ~= false and not it.gated
	it.frame.Visible = it.visible
end

local CARD_DIV = 46 -- y of the divider line under the header of a standard card

-- icon: optional icon name drawn left of the title. divY: y of a divider line under the header (nil = none).
local function makeCard(tab, est, title, desc, wide, tall, icon, divY)
	local card = new("Frame", {
		Size = UDim2.new(0.5, -(CONFIG.PageInset + CONFIG.CardGap / 2), 0, est),
		BackgroundColor3 = T.Card, BackgroundTransparency = 0.12, ClipsDescendants = true,
	})
	corner(card, 14)
	stroke(card, T.Stroke, 1, CARD_STROKE_T)
	new("UIGradient", {
		Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(165, 165, 172)), Rotation = 90, Parent = card,
	})
	local tx = icon and 38 or 14
	if icon then
		drawIcon(icon, 16, Color3.fromRGB(176, 176, 184), false, { Position = UDim2.fromOffset(14, 11), Parent = card })
	end
	regHeading(new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(tx, 10), Size = UDim2.new(1, -(tx + 14), 0, 18),
		Font = T.Display, TextSize = 14, TextColor3 = T.Text, TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, Text = title or "", Parent = card,
	}))
	if desc and desc ~= "" then
		new("TextLabel", {
			BackgroundTransparency = 1, Position = UDim2.fromOffset(tx, 29), Size = UDim2.new(1, -(tx + 14), 0, 14),
			Font = T.Regular, TextSize = 11, TextColor3 = T.Sub, TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd, Text = desc, Parent = card,
		})
	end
	if divY then
		new("Frame", {
			Position = UDim2.fromOffset(14, divY), Size = UDim2.new(1, -28, 0, 1), BorderSizePixel = 0,
			BackgroundColor3 = T.Stroke, BackgroundTransparency = 0.65, Parent = card,
		})
	end
	local item = {
		frame = card, key = ((title or "") .. " " .. (desc or "")):lower(),
		visible = true, wide = wide == true, tall = tall == true and wide ~= true, height = est,
	}
	table.insert(tab._items, item)
	card.Parent = tab.Page
	tab:_queueReflow() -- one layout pass per tab instead of one per card (was quadratic while the tabs are built)
	attachFx(tab.Window, card, card)
	return card, item
end

local function makeKeyChip(win, parent, pos, anchor, initial, onChange)
	local key = initial
	local chip = new("TextButton", {
		Text = keyText(key), Font = T.Bold, TextSize = 11, TextColor3 = T.Text, AutoButtonColor = false,
		BackgroundColor3 = T.Chip, Size = UDim2.fromOffset(0, 22), AutomaticSize = Enum.AutomaticSize.X,
		Position = pos, AnchorPoint = anchor, Parent = parent,
	})
	corner(chip, 7)
	stroke(chip, T.Stroke, 1, 0.5)
	padding(chip, 9, 9, 0, 0)
	local api = {}
	function api.Get() return key end
	function api.Set(k, silent)
		key = k
		chip.Text = keyText(k)
		if onChange and not silent then onChange(k) end
	end
	chip.MouseButton1Click:Connect(function()
		win:_cancelListen()
		chip.Text = "..."
		win._listening = {
			cancel = function() chip.Text = keyText(key) end,
			apply = function(k) api.Set(k) end,
		}
		Library:PlaySound("Click")
	end)
	return api
end

local function registerFlag(flag, api)
	if flag then Library._flagApi[flag] = api end
end

----------------------------------------------------------------------
-- Elements
----------------------------------------------------------------------
-- o.Simple = true hides the key chip and the bell (useful for settings switches)
function Tab:AddToggle(o)
	local win = self.Window
	local card = makeCard(self, CONFIG.CardHeight, o.Title, o.Description, o.Wide, nil, o.Icon, o.Divider ~= false and CARD_DIV or nil)
	local state = o.Default == true
	local simple = o.Simple == true
	local notifyOn = o.Notify == true

	local track = new("TextButton", {
		Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -14, 0, 56),
		Size = UDim2.fromOffset(46, 24), BackgroundColor3 = T.Off, Parent = card,
	})
	corner(track, 12)
	local knob = new("Frame", {
		AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 3, 0.5, 0), Size = UDim2.fromOffset(18, 18),
		BackgroundColor3 = T.Knob, Parent = track,
	})
	corner(knob, 9)

	local bell, bellIcon
	if not simple then
		bell = new("TextButton", {
			Text = "", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -14 - 46 - 8, 0, 56), Size = UDim2.fromOffset(24, 24), Parent = card,
		})
		bellIcon = drawIcon("Bell", 18, T.Sub, false, {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Parent = bell,
		})
	end

	local function render(animate)
		local d = animate and 0.22 or 0
		tween(track, d, { BackgroundColor3 = state and Library.Accent or T.Off })
		local cardStroke = card:FindFirstChildOfClass("UIStroke")
		if cardStroke then tween(cardStroke, d, { Color = state and Library.Accent or T.Stroke }) end
		tween(knob, d, {
			Position = state and UDim2.new(0, 25, 0.5, 0) or UDim2.new(0, 3, 0.5, 0),
			BackgroundColor3 = state and T.KnobOn or T.Knob,
		}, Enum.EasingStyle.Back)
	end
	local function renderBell()
		if bellIcon then bellIcon:TweenColor(notifyOn and Library.Accent or T.Sub, 0.2) end
	end
	accentHook(function() render(false) renderBell() end)

	-- mode: nil = full, "silent" = no callback, "config" = callback without sound or notification
	local function set(v, mode)
		state = v and true or false
		render(true)
		if o.Flag then Library.Flags[o.Flag] = state end
		if mode == "silent" then return end
		if mode ~= "config" then
			Library:PlaySound(state and "On" or "Off")
			if notifyOn then
				Library:Notify({
					Title = o.Title, Content = state and "Enabled" or "Disabled",
					Type = state and "success" or "info", Duration = 2,
				})
			end
		end
		if o.Callback then task.spawn(o.Callback, state) end
	end

	local keyApi
	if not simple then
		keyApi = makeKeyChip(win, card, UDim2.new(0, 14, 0, 57), Vector2.new(0, 0), o.Keybind, nil)
		table.insert(win._binds, { key = keyApi, fire = function() set(not state) end })
		bell.MouseButton1Click:Connect(function()
			notifyOn = not notifyOn
			renderBell()
			Library:PlaySound("Click")
		end)
	end
	track.MouseButton1Click:Connect(function() set(not state) end)

	if o.Flag then
		Library.Flags[o.Flag] = state
		registerFlag(o.Flag, { get = function() return state end, set = function(v) set(v == true, "config") end })
		if keyApi then
			registerFlag(o.Flag .. "::key", {
				get = function() local k = keyApi.Get() return k and k.Name or false end,
				set = function(v)
					if type(v) == "string" then
						local ok, kc = pcall(function() return Enum.KeyCode[v] end)
						if ok then keyApi.Set(kc, true) end
					else
						keyApi.Set(nil, true)
					end
				end,
			})
		end
	end

	return {
		Set = function(_, v) set(v) end,
		Get = function() return state end,
		SetKey = function(_, k) if keyApi then keyApi.Set(k, true) end end,
	}
end

function Tab:AddButton(o)
	local win = self.Window
	-- same look as a Label card: icon + title, divider line, description as body text under the line
	local desc = o.Description or ""
	local hasDiv = o.Divider ~= false
	local th = desc ~= "" and TextService:GetTextSize(desc, 12, T.Regular, Vector2.new(cardInnerWidth(o.Wide) - 20, 2000)).Y or 0
	local bodyY = hasDiv and 38 or 32
	local card, item = makeCard(self, desc ~= "" and math.max(72, bodyY + th + 14) or CONFIG.CardHeight, o.Title, nil, o.Wide, nil, o.Icon, hasDiv and 31 or nil)
	item.key = ((o.Title or "") .. " " .. desc):lower() -- search still matches the description
	item.side = o.Side -- optional "left" or "right": pins the card to a column
	if desc ~= "" then
		new("TextLabel", {
			BackgroundTransparency = 1, Position = UDim2.fromOffset(14, bodyY), Size = UDim2.new(1, -48, 0, th),
			Font = T.Regular, TextSize = 12, TextColor3 = T.Sub, TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = desc, Parent = card,
		})
	end
	drawIcon("Next", 16, T.Sub, false, {
		AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -14, 0, desc ~= "" and (bodyY + th / 2) or 66), Parent = card,
	})
	local hit = new("TextButton", { Text = "", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = card })
	attachFx(win, card, hit)
	hit.MouseButton1Click:Connect(function()
		Library:PlaySound("Click")
		if o.Callback then task.spawn(o.Callback) end
	end)
	return { Instance = card }
end

function Tab:AddSlider(o)
	local win = self.Window
	local min, max = o.Min or 0, o.Max or 100
	local inc = o.Increment or 1
	local decimals = 0
	local s = tostring(inc)
	local dot = s:find("%.")
	if dot then decimals = #s - dot end
	local value = math.clamp(o.Default or min, min, max)

	local card = makeCard(self, CONFIG.CardHeight, o.Title, o.Description, o.Wide, nil, o.Icon, o.Divider ~= false and CARD_DIV or nil)
	local valueLabel = new("TextLabel", {
		BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -14, 0, 10),
		Size = UDim2.fromOffset(90, 18), Font = T.Bold, TextSize = 13, TextColor3 = T.Text,
		TextXAlignment = Enum.TextXAlignment.Right, Parent = card,
	})
	local track = new("Frame", {
		Position = UDim2.new(0, 14, 0, 63), Size = UDim2.new(1, -28, 0, 6), BackgroundColor3 = T.Off, Parent = card,
	})
	corner(track, 3)
	local fill = new("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Library.Accent, Parent = track })
	corner(fill, 3)
	local knob = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(1, 0.5), Size = UDim2.fromOffset(14, 14),
		BackgroundColor3 = T.Knob, Parent = fill,
	})
	corner(knob, 7)
	accentHook(function(c) fill.BackgroundColor3 = c end)

	local function render(animate)
		local a = (max == min) and 0 or (value - min) / (max - min)
		tween(fill, animate and 0.08 or 0, { Size = UDim2.fromScale(a, 1) }, Enum.EasingStyle.Linear)
		valueLabel.Text = string.format("%." .. decimals .. "f", value) .. (o.Suffix or "")
	end
	local function set(v, mode)
		v = math.clamp(v, min, max)
		v = min + math.floor((v - min) / inc + 0.5) * inc
		v = math.clamp(v, min, max)
		local p = 10 ^ decimals
		v = math.floor(v * p + 0.5) / p
		if v == value then return end
		value = v
		render(true)
		if o.Flag then Library.Flags[o.Flag] = value end
		if mode ~= "silent" and o.Callback then task.spawn(o.Callback, value) end
	end
	render(false)

	local hit = new("TextButton", {
		Text = "", BackgroundTransparency = 1, Position = UDim2.fromOffset(8, 51), Size = UDim2.new(1, -16, 0, 30), Parent = card,
	})
	local dragging = false
	local function fromX(x)
		local a = math.clamp((x - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
		set(min + (max - min) * a)
	end
	hit.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			tween(knob, 0.15, { Size = UDim2.fromOffset(18, 18) })
			fromX(input.Position.X)
		end
	end)
	win:_bind(UserInputService.InputChanged, function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			fromX(input.Position.X)
		end
	end)
	win:_bind(UserInputService.InputEnded, function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
			dragging = false
			tween(knob, 0.15, { Size = UDim2.fromOffset(14, 14) })
		end
	end)

	if o.Flag then
		Library.Flags[o.Flag] = value
		registerFlag(o.Flag, { get = function() return value end, set = function(v) if type(v) == "number" then set(v, nil) end end })
	end
	return { Set = function(_, v) set(v) end, Get = function() return value end }
end

function Tab:AddDropdown(o)
	local options = o.Options or {}
	local value = o.Default
	local open = false
	local COLLAPSED = CONFIG.CardHeight
	local card, item = makeCard(self, COLLAPSED, o.Title, o.Description, o.Wide, nil, o.Icon, o.Divider ~= false and CARD_DIV or nil)
	item.side = o.Side -- optional "left" or "right": pins the card to a column

	local box = new("TextButton", {
		Text = "", AutoButtonColor = false, Position = UDim2.fromOffset(14, 51), Size = UDim2.new(1, -28, 0, 30),
		BackgroundColor3 = T.Chip, Parent = card,
	})
	corner(box, 9)
	stroke(box, T.Stroke, 1, 0.5)
	local valueLabel = new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -40, 1, 0),
		Font = T.Font, TextSize = 12, TextColor3 = T.Text, TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, Parent = box,
	})
	local arrow = drawIcon("Chevron", 16, T.Sub, false, {
		AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -8, 0.5, 0), Parent = box,
	})
	local list = new("ScrollingFrame", {
		Position = UDim2.fromOffset(14, 87), Size = UDim2.new(1, -28, 0, 0), BackgroundTransparency = 1,
		BorderSizePixel = 0, ScrollBarThickness = 0, ScrollBarImageColor3 = T.Stroke, CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y, Parent = card,
	})
	new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder, Parent = list })

	local buttons = {}
	local function listHeight() return math.min(#options, 5) * 28 end
	local function refreshVisual()
		valueLabel.Text = value ~= nil and tostring(value) or "Select..."
		for name, b in pairs(buttons) do
			b.TextColor3 = (name == tostring(value)) and Library.Accent or T.Sub
		end
	end
	local function setOpen(v)
		open = v
		item.openH = v and (87 + listHeight() + 10) or nil
		card.ZIndex = v and 10 or 1
		self:_reflow(true)
		tween(list, 0.28, { Size = UDim2.new(1, -28, 0, v and listHeight() or 0) })
		tween(arrow.Frame, 0.25, { Rotation = v and 180 or 0 })
	end
	local function set(v, mode)
		value = v
		refreshVisual()
		if o.Flag then Library.Flags[o.Flag] = value end
		if mode ~= "silent" then
			if mode ~= "config" then Library:PlaySound("Click") end
			if o.Callback then task.spawn(o.Callback, value) end
		end
	end
	local function build()
		for _, b in pairs(buttons) do b:Destroy() end
		buttons = {}
		for i, name in ipairs(options) do
			local b = new("TextButton", {
				Text = tostring(name), Font = T.Font, TextSize = 12, TextColor3 = T.Sub, AutoButtonColor = false,
				TextXAlignment = Enum.TextXAlignment.Left, BackgroundColor3 = T.CardHover, BackgroundTransparency = 1,
				Size = UDim2.new(1, -4, 0, 26), LayoutOrder = i, Parent = list,
			})
			corner(b, 7)
			padding(b, 10, 0, 0, 0)
			b.MouseEnter:Connect(function() tween(b, 0.15, { BackgroundTransparency = 0.4 }) end)
			b.MouseLeave:Connect(function() tween(b, 0.15, { BackgroundTransparency = 1 }) end)
			b.MouseButton1Click:Connect(function()
				set(name)
				setOpen(false)
			end)
			buttons[tostring(name)] = b
		end
		refreshVisual()
	end
	accentHook(function() refreshVisual() end)
	build()
	box.MouseButton1Click:Connect(function()
		Library:PlaySound("Click")
		setOpen(not open)
	end)

	if o.Flag then
		Library.Flags[o.Flag] = value
		registerFlag(o.Flag, {
			get = function() return value end,
			set = function(v) for _, n in ipairs(options) do if tostring(n) == tostring(v) then set(n, "config") return end end end,
		})
	end
	return {
		Set = function(_, v) set(v) end,
		Get = function() return value end,
		Refresh = function(_, newOptions)
			options = newOptions
			build()
			if open then setOpen(true) end
		end,
	}
end

-- One portrait card: one or more switch rows on top, then a label with a full-width dropdown under them.
-- By default it is a Tall card: it stands on the left and the next two cards stack beside it.
-- When the list opens, the card grows; only the cards below it in the same column move down.
-- o.Title / o.Description  card heading (Description optional)
-- o.Toggles  = { { Title, Description, Default, Flag, Callback }, ... }   (o.Toggle = {...} still works for one switch)
-- o.Dropdown = { Title, Description, Options, Default, Flag, Callback }
-- Tall = false gives a plain half-width card, Wide = true a full-width one.
function Tab:AddToggleDropdown(o)
	local toggles = o.Toggles or { o.Toggle or {} }
	local dd = o.Dropdown or {}
	local top = (o.Description and o.Description ~= "") and 50 or 38
	local ROW = 42                                   -- one switch row incl. divider
	local afterRows = top + #toggles * ROW
	local r2 = afterRows + 6                         -- top of the dropdown label
	local boxY = r2 + 34                             -- top of the dropdown box
	local COLLAPSED = boxY + 30 + 10
	local LIST_Y = boxY + 36
	local card, item = makeCard(self, COLLAPSED, o.Title, o.Description, o.Wide == true, o.Tall ~= false, o.Icon, o.Divider ~= false and top - 4 or nil)
	item.side = o.Side -- optional "left" or "right": pins the card to a column

	local function rowText(y, title, desc, rightPad)
		new("TextLabel", {
			BackgroundTransparency = 1, Position = UDim2.fromOffset(14, y), Size = UDim2.new(1, -(14 + rightPad), 0, 16),
			Font = T.Font, TextSize = 13, TextColor3 = T.Text, TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd, Text = title or "", Parent = card,
		})
		if desc and desc ~= "" then
			new("TextLabel", {
				BackgroundTransparency = 1, Position = UDim2.fromOffset(14, y + 17),
				Size = UDim2.new(1, -(14 + rightPad), 0, 14), Font = T.Regular, TextSize = 11, TextColor3 = T.Sub,
				TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd, Text = desc,
				Parent = card,
			})
		end
	end

	local toggleApis = {}
	local function buildToggle(tg, s)
		local c = s + ROW - 24
		local hasDesc = tg.Description and tg.Description ~= ""
		rowText(hasDesc and c - 16 or c - 8, tg.Title, tg.Description, 14 + 46 + 12)
		new("Frame", {
			Position = UDim2.fromOffset(14, s + ROW - 3), Size = UDim2.new(1, -28, 0, 1), BorderSizePixel = 0,
			BackgroundColor3 = T.Stroke, BackgroundTransparency = 0.65, Parent = card,
		})
		local state = tg.Default == true
		local track = new("TextButton", {
			Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -14, 0, c),
			Size = UDim2.fromOffset(46, 24), BackgroundColor3 = T.Off, Parent = card,
		})
		corner(track, 12)
		local knob = new("Frame", {
			AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 3, 0.5, 0), Size = UDim2.fromOffset(18, 18),
			BackgroundColor3 = T.Knob, Parent = track,
		})
		corner(knob, 9)
		local function render(animate)
			local d = animate and 0.22 or 0
			tween(track, d, { BackgroundColor3 = state and Library.Accent or T.Off })
			tween(knob, d, {
				Position = state and UDim2.new(0, 25, 0.5, 0) or UDim2.new(0, 3, 0.5, 0),
				BackgroundColor3 = state and T.KnobOn or T.Knob,
			}, Enum.EasingStyle.Back)
		end
		accentHook(function() render(false) end)
		-- mode: nil = full, "silent" = no callback, "config" = callback without sound
		local function set(v, mode)
			state = v and true or false
			render(true)
			if tg.Flag then Library.Flags[tg.Flag] = state end
			if mode == "silent" then return end
			if mode ~= "config" then Library:PlaySound(state and "On" or "Off") end
			if tg.Callback then task.spawn(tg.Callback, state) end
		end
		track.MouseButton1Click:Connect(function() set(not state) end)
		if tg.Flag then
			Library.Flags[tg.Flag] = state
			registerFlag(tg.Flag, { get = function() return state end, set = function(v) set(v == true, "config") end })
		end
		return { Set = function(_, v) set(v) end, Get = function() return state end }
	end
	for i, tg in ipairs(toggles) do
		toggleApis[i] = buildToggle(tg, top + (i - 1) * ROW)
	end

	-- dropdown: label, then a full-width box, then the list
	rowText(r2, dd.Title, dd.Description, 14)
	local options = dd.Options or {}
	local value = dd.Default
	local open = false
	local box = new("TextButton", {
		Text = "", AutoButtonColor = false, Position = UDim2.fromOffset(14, boxY), Size = UDim2.new(1, -28, 0, 30),
		BackgroundColor3 = T.Chip, Parent = card,
	})
	corner(box, 9)
	stroke(box, T.Stroke, 1, 0.5)
	local valueLabel = new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -40, 1, 0),
		Font = T.Font, TextSize = 12, TextColor3 = T.Text, TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, Parent = box,
	})
	local arrow = drawIcon("Chevron", 16, T.Sub, false, {
		AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -8, 0.5, 0), Parent = box,
	})
	local list = new("ScrollingFrame", {
		Position = UDim2.fromOffset(14, LIST_Y), Size = UDim2.new(1, -28, 0, 0), BackgroundTransparency = 1,
		BorderSizePixel = 0, ScrollBarThickness = 0, ScrollBarImageColor3 = T.Stroke, CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y, Parent = card,
	})
	new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder, Parent = list })

	local buttons = {}
	local function listHeight() return math.min(#options, 5) * 28 end
	local function refreshVisual()
		valueLabel.Text = value ~= nil and tostring(value) or "Select..."
		for name, b in pairs(buttons) do
			b.TextColor3 = (name == tostring(value)) and Library.Accent or T.Sub
		end
	end
	local function setOpen(v)
		open = v
		-- the card grows; only the cards below it in this column move down (see Tab:_reflow)
		item.openH = v and (LIST_Y + listHeight() + 10) or nil
		card.ZIndex = v and 10 or 1
		self:_reflow(true)
		tween(list, 0.28, { Size = UDim2.new(1, -28, 0, v and listHeight() or 0) })
		tween(arrow.Frame, 0.25, { Rotation = v and 180 or 0 })
	end
	local function setValue(v, mode)
		value = v
		refreshVisual()
		if dd.Flag then Library.Flags[dd.Flag] = value end
		if mode ~= "silent" then
			if mode ~= "config" then Library:PlaySound("Click") end
			if dd.Callback then task.spawn(dd.Callback, value) end
		end
	end
	local function build()
		for _, b in pairs(buttons) do b:Destroy() end
		buttons = {}
		for i, name in ipairs(options) do
			local b = new("TextButton", {
				Text = tostring(name), Font = T.Font, TextSize = 12, TextColor3 = T.Sub, AutoButtonColor = false,
				TextXAlignment = Enum.TextXAlignment.Left, BackgroundColor3 = T.CardHover, BackgroundTransparency = 1,
				Size = UDim2.new(1, -4, 0, 26), LayoutOrder = i, Parent = list,
			})
			corner(b, 7)
			padding(b, 10, 0, 0, 0)
			b.MouseEnter:Connect(function() tween(b, 0.15, { BackgroundTransparency = 0.4 }) end)
			b.MouseLeave:Connect(function() tween(b, 0.15, { BackgroundTransparency = 1 }) end)
			b.MouseButton1Click:Connect(function()
				setValue(name)
				setOpen(false)
			end)
			buttons[tostring(name)] = b
		end
		refreshVisual()
	end
	accentHook(function() refreshVisual() end)
	build()
	box.MouseButton1Click:Connect(function()
		Library:PlaySound("Click")
		setOpen(not open)
	end)

	if dd.Flag then
		Library.Flags[dd.Flag] = value
		registerFlag(dd.Flag, {
			get = function() return value end,
			set = function(v) for _, n in ipairs(options) do if tostring(n) == tostring(v) then setValue(n, "config") return end end end,
		})
	end
	return {
		Toggle = toggleApis[1],
		Toggles = toggleApis,
		Dropdown = {
			Set = function(_, v) setValue(v) end,
			Get = function() return value end,
			Refresh = function(_, newOptions)
				options = newOptions
				build()
				if open then setOpen(true) end
			end,
		},
	}
end

function Tab:AddKeybind(o)
	local win = self.Window
	local card = makeCard(self, CONFIG.CardHeight, o.Title, o.Description, o.Wide, nil, o.Icon, o.Divider ~= false and CARD_DIV or nil)
	local keyApi = makeKeyChip(win, card, UDim2.new(1, -14, 0, 57), Vector2.new(1, 0), o.Default, function(k)
		if o.OnChange then task.spawn(o.OnChange, k) end
	end)
	table.insert(win._binds, {
		key = keyApi,
		fire = function() if o.Callback then o.Callback() end end,
	})
	if o.Flag then
		registerFlag(o.Flag, {
			get = function() local k = keyApi.Get() return k and k.Name or false end,
			set = function(v)
				if type(v) == "string" then
					local ok, kc = pcall(function() return Enum.KeyCode[v] end)
					if ok then keyApi.Set(kc) end
				else
					keyApi.Set(nil)
				end
			end,
		})
	end
	return { Get = keyApi.Get, Set = function(_, k) keyApi.Set(k, true) end }
end

function Tab:AddTextbox(o)
	local card = makeCard(self, CONFIG.CardHeight, o.Title, o.Description, o.Wide, nil, o.Icon, o.Divider ~= false and CARD_DIV or nil)
	local frame = new("Frame", {
		Position = UDim2.fromOffset(14, 51), Size = UDim2.new(1, -28, 0, 30), BackgroundColor3 = T.Chip, Parent = card,
	})
	corner(frame, 9)
	local st = stroke(frame, T.Stroke, 1, 0.5)
	local box = new("TextBox", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -20, 1, 0),
		Font = T.Font, TextSize = 12, TextColor3 = T.Text, PlaceholderText = o.Placeholder or "",
		PlaceholderColor3 = T.Sub, TextXAlignment = Enum.TextXAlignment.Left, ClearTextOnFocus = false,
		Text = o.Default or "", Parent = frame,
	})
	box.Focused:Connect(function() tween(st, 0.2, { Transparency = 0.05 }) end)
	box.FocusLost:Connect(function(enter)
		tween(st, 0.2, { Transparency = 0.5 })
		if o.Flag then Library.Flags[o.Flag] = box.Text end
		if enter and o.Callback then task.spawn(o.Callback, box.Text) end
	end)
	if o.Flag then
		Library.Flags[o.Flag] = box.Text
		registerFlag(o.Flag, { get = function() return box.Text end, set = function(v) box.Text = tostring(v) end })
	end
	return { Get = function() return box.Text end, Set = function(_, v) box.Text = tostring(v) end }
end

function Tab:AddLabel(o)
	local text = o.Text or ""
	local th = TextService:GetTextSize(text, 12, T.Regular, Vector2.new(cardInnerWidth(o.Wide), 2000)).Y
	local hasDiv = o.Divider ~= false
	local bodyY = hasDiv and 38 or 32
	local card = makeCard(self, bodyY + th + 12, o.Title, nil, o.Wide, nil, o.Icon, hasDiv and 31 or nil)
	local body = new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(14, bodyY), Size = UDim2.new(1, -28, 0, th),
		Font = T.Regular, TextSize = 12, TextColor3 = T.Sub, TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = text, Parent = card,
	})
	return { Set = function(_, v) body.Text = tostring(v) end }
end

----------------------------------------------------------------------
-- PC client card (Settings): status chip (OFF / ... / ON) and a click opens the PC client pop-up.
-- The chip follows Library.PCClientState, so it also updates when the pop-up loads the client.
----------------------------------------------------------------------
function Tab:AddPCClientCards(o)
	o = o or {}
	if not pcAllowed() then return nil end -- mobile only: nothing is added on a PC
	local STATE_TEXT = {
		off = "Not active. Press to open the PC client pop-up.",
		loading = "Loading the PC client...",
		on = "Active for this session.",
	}
	local th = TextService:GetTextSize(STATE_TEXT.off, 12, T.Regular, Vector2.new(cardInnerWidth(o.Wide), 2000)).Y
	local bodyY = 38
	local card, item = makeCard(self, bodyY + th + 12, o.Title or "Fake PC Client", nil, o.Wide, nil, "Monitor", 31)
	item.key = "fake pc client device spoofer pc"
	item.side = o.Side
	local body = new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(14, bodyY), Size = UDim2.new(1, -28, 0, th),
		Font = T.Regular, TextSize = 12, TextColor3 = T.Sub, TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
		Text = STATE_TEXT.off, Parent = card,
	})
	local chip = new("TextLabel", {
		AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 8), Size = UDim2.fromOffset(0, 20),
		AutomaticSize = Enum.AutomaticSize.X, BackgroundColor3 = T.Chip, Font = T.Bold, TextSize = 10,
		TextColor3 = T.Sub, Text = "OFF", Parent = card,
	})
	corner(chip, 7)
	stroke(chip, T.Stroke, 1, 0.5)
	padding(chip, 8, 8, 0, 0)

	local function refresh(state)
		body.Text = STATE_TEXT[state] or STATE_TEXT.off
		chip.Text = state == "on" and "ON" or (state == "loading" and "..." or "OFF")
		chip.TextColor3 = state == "on" and NOTIF_COLORS.success or (state == "loading" and T.Text or T.Sub)
	end
	table.insert(Library._pcListeners, refresh)
	refresh(Library.PCClientState)

	local hit = new("TextButton", { Text = "", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = card })
	attachFx(self.Window, card, hit)
	hit.MouseButton1Click:Connect(function()
		Library:PlaySound("Click")
		local state = Library.PCClientState
		if state == "on" then
			Library:Notify({ Title = "Fake PC Client", Content = "Already active for this session.", Type = "info", Force = true })
		elseif state == "loading" then
			Library:Notify({ Title = "Fake PC Client", Content = "Still loading, one moment.", Type = "info", Force = true })
		else
			Library:ShowPCClientPopup()
		end
	end)
	self:AddToggle({
		Title = "Auto-hide player list", Description = "Close the PLAYERS panel the PC client brings up", Icon = "EyeOff",
		Simple = true, Default = Library.PCAutoHide, Flag = "pc_autohide",
		Callback = function(v) Library:SetPCAutoHide(v) end,
	})
	self:AddButton({
		Title = "Toggle player list", Description = "Sends the Tab key to the game once", Icon = "Eye",
		Callback = function()
			local ok, via = Library:TogglePCPlayerList()
			Library:Notify({
				Title = "Player list", Type = ok and "info" or "error", Force = true,
				Content = ok and ("Tab sent via " .. via) or "Could not send Tab: no VirtualInputManager or keypress",
			})
		end,
	})
	return { Instance = card }
end

----------------------------------------------------------------------
-- Home cards, ported from the XXX.COM script: welcome card (avatar, name, privacy chips), live FPS / ping
-- stats, and the server card (game info, Rejoin / Hop / Lowest / Job ID). Three Wide cards.
-- o.Version = text of the green version chip (default CONFIG.Version).
-- Flags: home_hide_name, home_hide_avatar (saved with the config).
----------------------------------------------------------------------
local HOME_GREEN = Color3.fromRGB(74, 222, 128)
local HOME_RED = Color3.fromRGB(239, 84, 84)
local HOME_LIME = Color3.fromRGB(163, 230, 53)
local HOME_BARS = 32

local function fmtTime(s)
	s = math.floor(s)
	if s < 60 then return s .. "s" end
	if s < 3600 then return string.format("%dm %ds", math.floor(s / 60), s % 60) end
	return string.format("%dh %dm", math.floor(s / 3600), math.floor((s % 3600) / 60))
end

function Tab:AddHomeCards(o)
	o = o or {}
	local win = self.Window
	local player = Players.LocalPlayer
	local startTime = os.time()
	local hideName, hideAvatar = false, false
	local touchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	local AVW = touchOnly and 110 or 170 -- avatar width; the text column leaves room for it

	local function note(title, content, ntype)
		Library:Notify({ Title = title, Content = content, Type = ntype or "info", Force = true })
	end

	------------------------------------------------------------ welcome card
	local welcome, wItem = makeCard(self, 116, "", nil, true, nil, nil, nil)
	wItem.key = "welcome back name avatar version"

	local avatar = new("ImageLabel", {
		AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 0), Size = UDim2.new(0, AVW, 1, 0),
		BackgroundTransparency = 1, Image = "", ScaleType = Enum.ScaleType.Crop, Parent = welcome,
	})
	new("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.4, 0.15), NumberSequenceKeypoint.new(1, 0),
		}),
		Parent = avatar,
	})
	task.spawn(function()
		local ok, img = pcall(Players.GetUserThumbnailAsync, Players, player.UserId, Enum.ThumbnailType.AvatarBust, Enum.ThumbnailSize.Size420x420)
		if not ok then
			ok, img = pcall(Players.GetUserThumbnailAsync, Players, player.UserId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size420x420)
		end
		if ok and type(img) == "string" and avatar.Parent then avatar.Image = img end
	end)

	new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(16, 12), Size = UDim2.new(1, -(AVW + 28), 0, 14),
		Font = T.Regular, TextSize = 10, TextColor3 = T.Sub, TextXAlignment = Enum.TextXAlignment.Left,
		Text = "WELCOME BACK", Parent = welcome,
	})
	local nameLabel = regHeading(new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(16, 26), Size = UDim2.new(1, -(AVW + 28), 0, 28),
		Font = T.Display, TextSize = 22, TextColor3 = T.Text, TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, Parent = welcome,
	}))
	local handleLabel = new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(16, 54), Size = UDim2.new(1, -(AVW + 28), 0, 16),
		Font = T.Regular, TextSize = 12, TextColor3 = T.Sub, TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, Parent = welcome,
	})
	local chips = new("Frame", {
		Position = UDim2.fromOffset(16, 80), Size = UDim2.new(1, -32, 0, 26), BackgroundTransparency = 1, Parent = welcome,
	})
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder,
		VerticalAlignment = Enum.VerticalAlignment.Center, Parent = chips,
	})

	local function refreshIdentity()
		nameLabel.Text = hideName and "••••••" or player.DisplayName
		handleLabel.Text = hideName and "@••••••" or ("@" .. player.Name)
		avatar.Visible = not hideAvatar
	end

	local function makeChip(order, iconKind, text, color)
		local b = new("TextButton", {
			Text = "", AutoButtonColor = false, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 26),
			BackgroundColor3 = T.Chip, LayoutOrder = order, Parent = chips,
		})
		corner(b, 8)
		stroke(b, T.Stroke, 1, 0.5)
		new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder,
			VerticalAlignment = Enum.VerticalAlignment.Center, Parent = b,
		})
		padding(b, 8, 10, 0, 0)
		local icon = drawIcon(iconKind, 14, color, false, { LayoutOrder = 1, Parent = b })
		local txt = new("TextLabel", {
			BackgroundTransparency = 1, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 26),
			Font = T.Font, TextSize = 12, TextColor3 = color, Text = text, LayoutOrder = 2, Parent = b,
		})
		return b, icon, txt
	end

	makeChip(1, "Success", o.Version or CONFIG.Version, HOME_LIME)

	local function privacyChip(order, iconKind, text, flag, get, set)
		local b, icon, txt = makeChip(order, iconKind, text, T.Sub)
		local function render(animate)
			local on = get()
			local d = animate and 0.15 or 0
			tween(b, d, { BackgroundColor3 = on and T.CardHover or T.Chip })
			tween(txt, d, { TextColor3 = on and T.Text or T.Sub })
			icon:TweenColor(on and T.Text or T.Sub, d)
			refreshIdentity()
		end
		local function apply(v, animate)
			set(v and true or false)
			Library.Flags[flag] = get()
			render(animate)
		end
		b.MouseButton1Click:Connect(function()
			Library:PlaySound("Click")
			apply(not get(), true)
		end)
		Library.Flags[flag] = get()
		registerFlag(flag, { get = get, set = function(v) apply(v == true, false) end })
		render(false)
	end
	privacyChip(2, "EyeOff", "Name", "home_hide_name", function() return hideName end, function(v) hideName = v end)
	privacyChip(3, "User", "Avatar", "home_hide_avatar", function() return hideAvatar end, function(v) hideAvatar = v end)

	------------------------------------------------------------ stats card
	local stats, sItem = makeCard(self, 158, "", nil, true, nil, nil, nil)
	sItem.key = "fps ping players session stats"

	local function statColumn(xScale, xOff, title, unit, color, floorMax)
		local col = new("Frame", {
			Position = UDim2.new(xScale, xOff, 0, 12), Size = UDim2.new(0.5, -20, 0, 94), BackgroundTransparency = 1,
			Parent = stats,
		})
		new("TextLabel", {
			BackgroundTransparency = 1, Size = UDim2.new(0.3, 0, 0, 14), Font = T.Font, TextSize = 11, TextColor3 = T.Sub,
			TextXAlignment = Enum.TextXAlignment.Left, Text = title, Parent = col,
		})
		local range = new("TextLabel", {
			BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 14), Font = T.Regular, TextSize = 11, TextColor3 = T.Sub,
			TextXAlignment = Enum.TextXAlignment.Right, Parent = col,
		})
		local big = new("TextLabel", {
			RichText = true, BackgroundTransparency = 1, Font = T.Bold, TextSize = 22, TextColor3 = T.Text,
			Position = UDim2.fromOffset(0, 16), Size = UDim2.new(1, 0, 0, 28), TextXAlignment = Enum.TextXAlignment.Left,
			Parent = col,
		})
		local area = new("Frame", {
			Position = UDim2.fromOffset(0, 48), Size = UDim2.new(1, 0, 0, 46), BackgroundTransparency = 1, Parent = col,
		})
		local bars = {}
		for i = 1, HOME_BARS do
			bars[i] = new("Frame", {
				AnchorPoint = Vector2.new(0, 1), Position = UDim2.new((i - 1) / HOME_BARS, 1, 1, 0),
				Size = UDim2.new(1 / HOME_BARS, -2, 0, 0), BackgroundColor3 = color, BackgroundTransparency = 0.6,
				BorderSizePixel = 0, Visible = false, Parent = area,
			})
		end
		return function(hist)
			local n = #hist
			local lo, hi, sum = math.huge, 0, 0
			for _, v in ipairs(hist) do
				if v < lo then lo = v end
				if v > hi then hi = v end
				sum += v
			end
			if n == 0 then lo = 0 end
			local cur = hist[n] or 0
			range.Text = string.format("min %d   avg %d   max %d", math.floor(lo + 0.5), math.floor((n > 0 and sum / n or 0) + 0.5), math.floor(hi + 0.5))
			big.Text = string.format('%d<font size="12" color="rgb(128,128,138)"> %s</font>', math.floor(cur + 0.5), unit)
			local top = math.max(hi, floorMax)
			for i = 1, HOME_BARS do
				local j = n - HOME_BARS + i
				local b = bars[i]
				if j >= 1 then
					b.Visible = true
					b.Size = UDim2.new(1 / HOME_BARS, -2, math.clamp(hist[j] / top, 0.06, 1), 0)
					b.BackgroundTransparency = (i == HOME_BARS) and 0 or (0.7 - 0.45 * (i / HOME_BARS))
				else
					b.Visible = false
				end
			end
		end
	end

	local drawFps = statColumn(0, 14, "FPS", "fps", HOME_GREEN, 60)
	local drawPing = statColumn(0.5, 6, "Ping", "ms", HOME_RED, 100)

	new("Frame", {
		Position = UDim2.new(0, 14, 0, 108), Size = UDim2.new(1, -28, 0, 1), BorderSizePixel = 0,
		BackgroundColor3 = T.Stroke, BackgroundTransparency = 0.65, Parent = stats,
	})
	local function statBlock(xScale, xOff, caption)
		local v = new("TextLabel", {
			BackgroundTransparency = 1, Font = T.Bold, TextSize = 17, TextColor3 = T.Text,
			Position = UDim2.new(xScale, xOff, 0, 114), Size = UDim2.new(0.5, -20, 0, 20),
			TextXAlignment = Enum.TextXAlignment.Left, Parent = stats,
		})
		new("TextLabel", {
			BackgroundTransparency = 1, Font = T.Regular, TextSize = 11, TextColor3 = T.Sub, Text = caption,
			Position = UDim2.new(xScale, xOff, 0, 135), Size = UDim2.new(0.5, -20, 0, 14),
			TextXAlignment = Enum.TextXAlignment.Left, Parent = stats,
		})
		return v
	end
	local playersLabel = statBlock(0, 14, "Players")
	local sessionLabel = statBlock(0.5, 6, "Session")

	------------------------------------------------------------ server card
	local srv, srvItem = makeCard(self, 170, "", nil, true, nil, nil, nil)
	srvItem.key = "server game rejoin hop lowest job id place players"

	local thumb = new("ImageLabel", {
		Position = UDim2.fromOffset(14, 14), Size = UDim2.fromOffset(44, 44), BackgroundColor3 = T.Chip,
		Image = "", ScaleType = Enum.ScaleType.Crop, BorderSizePixel = 0, Parent = srv,
	})
	corner(thumb, 9)
	local gameName = regHeading(new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(68, 14), Size = UDim2.new(1, -82, 0, 20),
		Font = T.Display, TextSize = 14, TextColor3 = T.Text, TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, Text = "Loading...", Parent = srv,
	}))
	local gameSub = new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(68, 36), Size = UDim2.new(1, -82, 0, 16),
		Font = T.Regular, TextSize = 12, TextColor3 = T.Sub, TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, Parent = srv,
	})
	local creatorName = "unknown"
	local function refreshSub()
		gameSub.Text = string.format("by %s · %d/%d players", creatorName, #Players:GetPlayers(), Players.MaxPlayers)
	end
	refreshSub()

	task.spawn(function()
		local ok, info = pcall(MarketplaceService.GetProductInfo, MarketplaceService, game.PlaceId)
		if not srv.Parent then return end
		if ok and type(info) == "table" then
			gameName.Text = info.Name or game.Name
			if type(info.Creator) == "table" and info.Creator.Name then creatorName = info.Creator.Name end
			if type(info.IconImageAssetId) == "number" and info.IconImageAssetId > 0 then
				thumb.Image = "rbxassetid://" .. info.IconImageAssetId
			end
		else
			gameName.Text = (game.Name ~= "" and game.Name) or "Unknown place"
		end
		refreshSub()
	end)

	local btnHolder = new("Frame", {
		Position = UDim2.fromOffset(14, 68), Size = UDim2.new(1, -28, 0, 56), BackgroundTransparency = 1, Parent = srv,
	})
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = btnHolder,
	})

	local function serverButton(order, iconKind, text, callback)
		local b = new("TextButton", {
			Text = "", AutoButtonColor = false, Size = UDim2.new(0.25, -6, 1, 0), BackgroundColor3 = T.Chip,
			LayoutOrder = order, Parent = btnHolder,
		})
		corner(b, 10)
		stroke(b, T.Stroke, 1, 0.5)
		drawIcon(iconKind, 18, T.Text, false, {
			AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 9), Parent = b,
		})
		local txt = new("TextLabel", {
			BackgroundTransparency = 1, Position = UDim2.new(0, 0, 0, 33), Size = UDim2.new(1, 0, 0, 16),
			Font = T.Font, TextSize = 12, TextColor3 = T.Text, Text = text, Parent = b,
		})
		local press = new("UIScale", { Scale = 1, Parent = b })
		b.MouseEnter:Connect(function() tween(b, 0.15, { BackgroundColor3 = T.CardHover }) end)
		b.MouseLeave:Connect(function()
			tween(b, 0.25, { BackgroundColor3 = T.Chip })
			tween(press, 0.2, { Scale = 1 })
		end)
		b.MouseButton1Down:Connect(function() tween(press, 0.08, { Scale = 0.97 }) end)
		b.MouseButton1Up:Connect(function() tween(press, 0.25, { Scale = 1 }, Enum.EasingStyle.Back) end)
		b.MouseButton1Click:Connect(function()
			Library:PlaySound("Click")
			callback()
		end)
		return function(newText) txt.Text = newText end
	end

	local function fetchServers(order)
		local url = string.format("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=%s&limit=100&excludeFullGames=true", game.PlaceId, order)
		local body
		local okGet, res = pcall(function() return game:HttpGet(url) end)
		if okGet and type(res) == "string" then
			body = res
		else
			local req = (type(request) == "function" and request) or (type(http_request) == "function" and http_request) or (syn and syn.request)
			if req then
				local ok2, r = pcall(req, { Url = url, Method = "GET" })
				if ok2 and type(r) == "table" and type(r.Body) == "string" then body = r.Body end
			end
		end
		if not body then return nil, "HTTP request unavailable in this executor" end
		local okJ, data = pcall(HttpService.JSONDecode, HttpService, body)
		if not okJ or type(data) ~= "table" or type(data.data) ~= "table" then
			return nil, "Bad server list response (rate limited?)"
		end
		return data.data
	end

	local jumpBusy = false
	local function serverJump(order, setLabel, baseText)
		if jumpBusy then return end
		jumpBusy = true
		setLabel("Searching...")
		task.spawn(function()
			local list, err = fetchServers(order)
			local pick
			if list then
				local pool = {}
				for _, s in ipairs(list) do
					if type(s) == "table" and s.id ~= game.JobId and (s.playing or 0) < (s.maxPlayers or 0) then
						pool[#pool + 1] = s
					end
				end
				if #pool > 0 then
					pick = (order == "Asc") and pool[1] or pool[math.random(1, #pool)]
				end
			end
			if pick then
				note("Server hop", string.format("Joining a server (%d/%d players)", pick.playing or 0, pick.maxPlayers or 0), "success")
				local ok, e = pcall(TeleportService.TeleportToPlaceInstance, TeleportService, game.PlaceId, pick.id, player)
				if not ok then note("Teleport failed", tostring(e), "error") end
			else
				note("No server found", err or "No joinable server in the list", "warning")
			end
			task.wait(1.5)
			setLabel(baseText)
			jumpBusy = false
		end)
	end

	serverButton(1, "Refresh", "Rejoin", function()
		note("Rejoin", "Teleporting back into this place", "info")
		local ok, e
		if #Players:GetPlayers() <= 1 then
			ok, e = pcall(TeleportService.Teleport, TeleportService, game.PlaceId, player)
		else
			ok, e = pcall(TeleportService.TeleportToPlaceInstance, TeleportService, game.PlaceId, game.JobId, player)
		end
		if not ok then note("Rejoin failed", tostring(e), "error") end
	end)

	local setHopLabel
	setHopLabel = serverButton(2, "Shuffle", "Hop", function() serverJump("Desc", setHopLabel, "Hop") end)
	local setLowestLabel
	setLowestLabel = serverButton(3, "Users", "Lowest", function() serverJump("Asc", setLowestLabel, "Lowest") end)

	local setCopyLabel
	setCopyLabel = serverButton(4, "Copy", "Job ID", function()
		local copyFn = (type(setclipboard) == "function" and setclipboard) or (type(toclipboard) == "function" and toclipboard)
			or (syn and syn.write_clipboard)
		if game.JobId == "" then
			note("No Job ID", "This session has no server Job ID (Studio?)", "warning")
		elseif copyFn and pcall(copyFn, game.JobId) then
			note("Copied", "Job ID copied to clipboard", "success")
			setCopyLabel("Copied")
			task.delay(1.2, function() setCopyLabel("Job ID") end)
		else
			note("Clipboard unavailable", "This executor has no clipboard function", "error")
		end
	end)

	local jobShort = "—"
	if game.JobId ~= "" then
		jobShort = (#game.JobId > 14) and (game.JobId:sub(1, 8) .. "..." .. game.JobId:sub(-4)) or game.JobId
	end
	new("TextLabel", {
		BackgroundTransparency = 1, Font = T.Regular, TextSize = 11, TextColor3 = T.Sub,
		Text = string.format("Job %s  ·  Place %d", jobShort, game.PlaceId),
		Position = UDim2.fromOffset(14, 138), Size = UDim2.new(1, -28, 0, 16), TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, Parent = srv,
	})

	------------------------------------------------------------ live data
	local fpsHist, pingHist = {}, {}
	local frames, acc, slow = 0, 0, 0

	local function push(hist, v)
		hist[#hist + 1] = v
		if #hist > HOME_BARS then table.remove(hist, 1) end
	end

	local function readPing()
		local ok, v = pcall(function() return Stats.Network.ServerStatsItem["Data Ping"]:GetValue() end)
		if ok and type(v) == "number" then return v end
		local ok2, p = pcall(function() return player:GetNetworkPing() * 1000 end)
		return (ok2 and type(p) == "number") and p or 0
	end

	local function drawAll()
		drawFps(fpsHist)
		drawPing(pingHist)
		playersLabel.Text = string.format("%d/%d", #Players:GetPlayers(), Players.MaxPlayers)
		sessionLabel.Text = fmtTime(os.time() - startTime)
	end

	win:_bind(RunService.RenderStepped, function(dt)
		frames += 1
		acc += dt
		if acc < 0.5 then return end
		push(fpsHist, frames / acc)
		push(pingHist, readPing())
		frames, acc = 0, 0
		slow += 1
		if not (win.Visible and win._active == self) then return end
		drawAll()
		if slow % 4 == 0 then refreshSub() end
	end)
	drawAll()

	return { Welcome = welcome, Stats = stats, Server = srv }
end

----------------------------------------------------------------------
-- Farm cards (Farm tab). Two phases:
--
--   1) SETUP (nothing else exists yet): ONE compact card. Pick this account's role (Main or Alt), type the usernames
--      (an alt types the main and optionally the other alts; a main types its alts) and press Confirm. The status line
--      on the card validates every name and says exactly what is wrong. Until the setup is confirmed the farm is
--      completely inert: no loop acts, no teleport, no input, no leave-list check.
--   2) READY: the setup card collapses into a "Setup complete" card (two-click "Change setup") and only the cards that
--      belong to this account's role AND to the selected mode are shown (see the when() predicates below):
--        Always        : Auto farm, Mode, Farm status, safety cards, Auto-save
--        Kill farm     : Sky platform (+ Platform height, Go to platform, Leave platform), Auto TP / Alt distance (alt)
--        Winstreak     : Auto go to pad (+ Go mode, Tween time), Match distance, Save / Clear pad, Alt: match action (alt)
--        Main, both    : Main: auto shoot (main only, off by default), Equip slot, and while auto shoot is on:
--                        Shoot interval, Aim camera
--
--   Kill farm : main and alt both go to a private sky platform, the alt stands in front of the main, the main shoots.
--               The alt NEVER fights between the platform and the main: it goes to the platform alone only while the
--               main is not on it yet, and sticks to the main once the main is there (one decision per frame).
--   Winstreak : lobby / match logic (a match = far from the lobby position), walks or tweens back to a saved pad,
--               the alt sticks to the main (Auto TP match action) or resets (Auto Reset).
--   Aim camera: OFF by default. While on (and only while shooting at the alt) the camera is switched to Scriptable and
--               pointed at the alt; the previous camera type is restored the moment the condition ends or on unload.
--
-- Auto-save: every "farm_*" flag (except the running switches farm_on / farm_auto_tp) plus the saved pad is written to
-- RootFolder/configs/autofarm_<username>.json about CONFIG.FarmAutoSaveEvery seconds after a change, and restored the next
-- time this tab is built. One file per account, because several accounts can share one executor workspace. The pad is only
-- restored in the same PlaceId. Needs writefile / readfile / isfile / makefolder / isfolder; without them it is a no-op.
--
-- Needs (all feature-detected): VirtualInputManager or mouse1click for clicks, VirtualInputManager or
-- keypress / keyrelease for the equip key and the sprint key, VirtualUser for anti-AFK. Without them the matching part
-- does nothing.
-- Flags (saved with the config): farm_role, farm_confirmed, farm_main, farm_alts, farm_on, farm_mode, farm_platform,
-- farm_platform_y, farm_alt_dist, farm_aim, farm_shoot_ms, farm_slot, farm_auto_shoot, farm_alt_action, farm_auto_tp,
-- farm_auto_go, farm_go_mode, farm_tween, farm_match_dist, farm_safety, farm_safe_radius, farm_leave, farm_blacklist,
-- farm_autosave. Loading a config with farm_confirmed = true re-runs the validation for THIS account; if it does not
-- pass (for example the config was saved on another account) the setup stays open and says why.
-- Returns { Farm = F, Toggle = autoFarmToggle }. F is the live state table (F.cfg, F.status, F.role(), F.setOn(v) ...).
----------------------------------------------------------------------
function Tab:AddFarmCards(o)
	o = o or {}
	local win = self.Window
	local tab = self
	local player = Players.LocalPlayer
	local ME = string.lower(player.Name)
	local CAMERA_STEP = "xxxcom_farm_camera"
	local KILL, WS = "Kill farm", "Winstreak"
	local PLATFORM_TOL = CONFIG.FarmPlatformTolerance

	local okVIM, VIM = pcall(game.GetService, game, "VirtualInputManager")
	if not okVIM then VIM = nil end
	local okVU, VU = pcall(game.GetService, game, "VirtualUser")
	if not okVU then VU = nil end

	local function note(title, content, ntype)
		Library:Notify({ Title = title, Content = content, Type = ntype or "info", Force = true })
	end

	local F = {
		-- the confirmed setup; nil while the setup phase is open. Snapshot taken at confirm time:
		-- { role = "main"|"alt", main = lowercase username, mainName, alts = { [lowercase] = true }, altList, sig }
		cfg = nil,
		on = false,
		mode = KILL,
		-- kill farm
		usePlatform = true, platformY = 50000, altDist = 4, home = nil,
		-- aiming and shooting (main)
		aimCamera = false, shootMs = 150, equipSlot = "None",
		-- winstreak
		autoShoot = false, altAction = "Auto TP", autoGo = false, goMode = "Walk",
		tweenTime = 0.3, matchDist = 100, pad = nil,
		ws = { lobbyPos = nil, inMatch = false, resetAt = 0, tweening = false },
		-- alt: permanent follow, independent of Auto farm
		autoTP = false, tpState = nil,
		-- safety
		safety = true, safeRadius = 150, leaveOn = false,
		-- auto-save
		autosave = true,
		-- runtime
		paused = false, inMatch = false, status = "Off",
	}
	-- the unconfirmed choice made in the setup card
	local draft = { role = nil }

	------------------------------------------------------------ names
	local boxes = {}

	-- "a, b;c" -> list in typed order, set of lowercase names (duplicates dropped)
	local function parseNames(text)
		local list, set = {}, {}
		for name in string.gmatch(tostring(text or ""), "[^,;%s]+") do
			local key = string.lower(name)
			if not set[key] then
				set[key] = true
				list[#list + 1] = name
			end
		end
		return list, set
	end
	local function validName(n)
		return #n >= 3 and #n <= 20 and string.match(n, "^[%w_]+$") ~= nil
	end

	-- the leave-list is the only list read live (it is a runtime setting, not part of the setup)
	local blackCache = { text = nil, set = {} }
	local function blackSet()
		local text = boxes.black and boxes.black.Get() or ""
		if blackCache.text ~= text then
			local _, set = parseNames(text)
			blackCache = { text = text, set = set }
		end
		return blackCache.set
	end

	------------------------------------------------------------ roles come from the confirmed setup only
	function F.role()
		return F.cfg and F.cfg.role or nil
	end

	local function isFarmAccount(plr)
		local cfg = F.cfg
		if not cfg then return false end
		local n = string.lower(plr.Name)
		return n == cfg.main or cfg.alts[n] == true
	end

	local function liveCharacter(plr)
		local ch = plr.Character
		if not ch then return end
		local hum = ch:FindFirstChildOfClass("Humanoid")
		if not hum or hum.Health <= 0 then return end
		local root = ch:FindFirstChild("HumanoidRootPart")
		if not root then return end
		return ch, hum, root
	end

	local function findMain()
		local cfg = F.cfg
		if not cfg then return nil end
		for _, p in ipairs(Players:GetPlayers()) do
			if string.lower(p.Name) == cfg.main then return p end
		end
		return nil
	end

	local altCache, altAt = nil, 0
	local function findAltPart()
		local cfg = F.cfg
		if not cfg then return nil end
		local now = os.clock()
		if altCache and altCache.Parent and now - altAt < 0.5 then return altCache end
		altAt, altCache = now, nil
		for _, p in ipairs(Players:GetPlayers()) do
			if p ~= player and cfg.alts[string.lower(p.Name)] then
				local ch, _, root = liveCharacter(p)
				if ch then
					altCache = ch:FindFirstChild("Head") or root
					break
				end
			end
		end
		return altCache
	end

	function F.strangerNear(pos, radius)
		for _, p in ipairs(Players:GetPlayers()) do
			if p ~= player and not isFarmAccount(p) then
				local ch, _, root = liveCharacter(p)
				if ch and (root.Position - pos).Magnitude <= radius then return true end
			end
		end
		return false
	end

	------------------------------------------------------------ sky platform
	-- The platform is a client-side part, so EVERY farm account builds its own copy at the same spot. It is created
	-- lazily and stays while the farm is stopped (so nobody drops 50000 studs when Auto farm is switched off); it is
	-- removed only when it is no longer wanted (Sky platform off, Winstreak mode, unload), after returning the player.
	local platform
	local function ensurePlatform()
		if platform and platform.Parent then
			if platform.Position.Y ~= F.platformY then platform.Position = Vector3.new(0, F.platformY, 0) end
			return platform
		end
		platform = new("Part", {
			Name = "xxxcom_farm_platform", Size = Vector3.new(500, 2, 500), Anchored = true, CanCollide = true,
			Transparency = 0.5, Position = Vector3.new(0, F.platformY, 0), Parent = workspace,
		})
		return platform
	end
	local function dropPlatform()
		if platform then
			platform:Destroy()
			platform = nil
		end
	end
	local function onPlatformHeight(root)
		return math.abs(root.Position.Y - F.platformY) <= PLATFORM_TOL
	end
	local function toPlatform(root)
		local p = ensurePlatform()
		-- remember where we came from (only when we really come from somewhere else)
		if not onPlatformHeight(root) then F.home = root.CFrame end
		root.AssemblyLinearVelocity = Vector3.zero
		root.CFrame = p.CFrame * CFrame.new(0, p.Size.Y / 2 + 4, 0)
	end
	-- Automatic version: at most one teleport per second, so a server that rubber-bands us cannot cause a teleport storm.
	local lastPlat = 0
	local function goToPlatform(root)
		if onPlatformHeight(root) then
			ensurePlatform()
			return
		end
		if os.clock() - lastPlat < 1 then return end
		lastPlat = os.clock()
		toPlatform(root)
	end
	function F.goNow()
		if not F.cfg then return false end
		local ch, _, root = liveCharacter(player)
		if not ch then return false end
		toPlatform(root)
		return true
	end
	-- Back to where we were before the first teleport. Returns true when the player was moved.
	function F.leavePlatform()
		local ch, _, root = liveCharacter(player)
		if not ch or not F.home or not onPlatformHeight(root) then return false end
		root.AssemblyLinearVelocity = Vector3.zero
		root.CFrame = F.home
		F.home = nil
		return true
	end
	function F.refreshPlatform()
		if F.usePlatform and F.mode == KILL then return end
		F.leavePlatform()
		dropPlatform()
	end

	------------------------------------------------------------ input (virtual clicks and keys)
	-- Click position is the screen centre, which is where the aim camera points at the alt.
	-- UNCALIBRATED: whether VirtualInputManager clicks land correctly depends on the executor and the GUI inset.
	local function shoot()
		local cam = workspace.CurrentCamera
		local c = cam and (cam.ViewportSize / 2) or Vector2.new(500, 500)
		if VIM then
			local down = pcall(VIM.SendMouseButtonEvent, VIM, c.X, c.Y, 0, true, game, 0)
			task.wait(0.03)
			if down then pcall(VIM.SendMouseButtonEvent, VIM, c.X, c.Y, 0, false, game, 0) end
		elseif type(mouse1click) == "function" then
			pcall(mouse1click)
		end
	end

	local SLOT_KEYS = {
		["1"] = Enum.KeyCode.One, ["2"] = Enum.KeyCode.Two, ["3"] = Enum.KeyCode.Three,
		["4"] = Enum.KeyCode.Four, ["5"] = Enum.KeyCode.Five,
	}
	local function pressSlot(slot)
		local kc = SLOT_KEYS[slot]
		if not kc then return end
		if VIM then
			local down = pcall(VIM.SendKeyEvent, VIM, true, kc, false, game)
			task.wait(0.05)
			if down then pcall(VIM.SendKeyEvent, VIM, false, kc, false, game) end
		elseif type(keypress) == "function" and type(keyrelease) == "function" then
			-- the digit keys have the same value as their Windows virtual-key codes (49 to 53)
			local down = pcall(keypress, kc.Value)
			task.wait(0.05)
			if down then pcall(keyrelease, kc.Value) end
		end
	end

	-- Only presses the slot when no tool is held (pressing it again would unequip the tool).
	local lastEquip = 0
	local function equip(ch)
		if F.equipSlot == "None" or os.clock() - lastEquip < 1.5 then return end
		lastEquip = os.clock()
		if not ch:FindFirstChildOfClass("Tool") then pressSlot(F.equipSlot) end
	end

	local sprintOn = false
	local function setSprint(on)
		if on == sprintOn or not VIM then return end
		if pcall(VIM.SendKeyEvent, VIM, on, Enum.KeyCode.LeftShift, false, game) then sprintOn = on end
	end

	------------------------------------------------------------ alt: ONE decision per frame (platform or main)
	local function stickToMain(root, mroot)
		local look = mroot.CFrame.LookVector
		look = Vector3.new(look.X, 0, look.Z)
		look = look.Magnitude > 0.01 and look.Unit or Vector3.new(0, 0, -1)
		local pos = mroot.Position + look * F.altDist
		-- only move when we drifted; a teleport every frame just makes both clients jitter
		if (root.Position - pos).Magnitude > 0.35 then
			root.AssemblyLinearVelocity = Vector3.zero
			root.CFrame = CFrame.lookAt(pos, mroot.Position)
		end
	end

	-- Reasons for an alt to move this frame (all need a confirmed setup with the alt role):
	--   1) Kill farm with Auto farm on (not paused): wants the sky platform, and the main on it. While the main is not
	--      on the platform yet the alt goes there ALONE and waits; once the main is there it sticks to it. The old
	--      version did both at the same time, so the alt flickered between the platform and the main's spawn.
	--   2) Winstreak in a match with the "Auto TP" match action: sticks to the main.
	--   3) Auto TP to main (F.autoTP): permanent, independent of Auto farm, mode and the stranger pause.
	local function altStep()
		local cfg = F.cfg
		if not cfg or cfg.role ~= "alt" then return end
		local running = F.on and not F.paused
		local killRun = running and F.mode == KILL
		local matchRun = running and F.mode == WS and F.ws.inMatch and F.altAction == "Auto TP"
		if not (F.autoTP or killRun or matchRun) then return end

		local ch, _, root = liveCharacter(player)
		if not ch then
			F.tpState = "waiting for respawn"
			return
		end
		local main = findMain()
		local mroot
		if main then
			local mch, _, r = liveCharacter(main)
			if mch then mroot = r end
		end
		-- the main stands on its own platform copy, so this account needs the same copy under its feet
		if mroot and onPlatformHeight(mroot) then ensurePlatform() end

		if killRun and F.usePlatform and not (mroot and onPlatformHeight(mroot)) then
			goToPlatform(root)
			F.tpState = mroot and "waiting for the main on the platform" or "waiting for the main"
			return
		end
		if not mroot then
			F.tpState = "waiting for the main"
			return
		end
		stickToMain(root, mroot)
		F.tpState = "on the main"
	end

	local altWarned = false
	win:_bind(RunService.Heartbeat, function()
		local ok, err = pcall(altStep)
		if not ok and not altWarned then
			altWarned = true
			warn("[xxx.com] alt follow error: " .. tostring(err))
		end
	end)

	-- a held sprint key must never stay down when the game window loses focus
	win:_bind(UserInputService.WindowFocusReleased, function() setSprint(false) end)

	------------------------------------------------------------ winstreak: walk back to the saved pad
	local function goToPad(hum, root)
		local ws, pad = F.ws, F.pad
		if not (F.autoGo and pad) then
			setSprint(false)
			return
		end
		if (root.Position - pad).Magnitude <= 3 then
			setSprint(false)
			F.status = "On the pad"
			return
		end
		if F.strangerNear(pad, 8) then
			setSprint(false)
			F.status = "Pad is taken"
			return
		end
		if F.goMode == "Walk" then
			setSprint(true)
			hum:MoveTo(pad)
			F.status = "Walking to the pad"
		elseif not ws.tweening then
			ws.tweening = true
			setSprint(false)
			F.status = "Tweening to the pad"
			local tw = TweenService:Create(root, TweenInfo.new(F.tweenTime, Enum.EasingStyle.Linear), { CFrame = CFrame.new(pad) })
			tw.Completed:Connect(function() ws.tweening = false end)
			task.delay(F.tweenTime + 1, function() ws.tweening = false end)
			tw:Play()
		end
	end

	------------------------------------------------------------ main tick (does nothing without a confirmed setup)
	local lastShot = 0
	local function farmTick()
		local role = F.role()
		if not role then
			F.status = "Finish the setup first"
			return
		end
		local ch, hum, root = liveCharacter(player)
		if not ch then
			F.status, F.paused = "Waiting for respawn", false
			setSprint(false)
			return
		end

		local killFarm = F.mode == KILL
		local ws = F.ws
		local inMatch = false
		if not killFarm then
			if not ws.lobbyPos then ws.lobbyPos = root.Position end
			inMatch = (root.Position - ws.lobbyPos).Magnitude > F.matchDist
			if inMatch and not ws.inMatch then
				ws.inMatch = true
				setSprint(false)
			elseif not inMatch and ws.inMatch then
				ws.inMatch = false
				ws.lobbyPos = root.Position
			end
		end
		F.inMatch = inMatch

		if (killFarm or inMatch) and F.safety and F.strangerNear(root.Position, F.safeRadius) then
			F.paused = true
			F.status = "Paused: stranger within " .. F.safeRadius .. " studs"
			setSprint(false)
			return
		end
		F.paused = false

		if killFarm then
			if role == "main" then
				if F.usePlatform then goToPlatform(root) end
				F.status = "Farming (main)"
				equip(ch)
				if F.autoShoot and os.clock() - lastShot >= F.shootMs / 1000 then
					lastShot = os.clock()
					shoot()
				end
			else
				-- the alt's movement is altStep's job (never decided in two places)
				F.status = findMain() and "Farming (alt)" or "Farming (alt), waiting for the main"
			end
			return
		end

		-- winstreak
		if inMatch then
			F.status = "In match"
			if role == "main" then
				equip(ch)
				if F.autoShoot and os.clock() - lastShot >= F.shootMs / 1000 then
					lastShot = os.clock()
					shoot()
				end
			elseif F.altAction == "Auto Reset" and os.clock() - ws.resetAt > 3 then
				ws.resetAt = os.clock()
				-- the original script used TakeDamage; setting Health is the fallback
				pcall(function() hum:TakeDamage(999) end)
				pcall(function() hum.Health = 0 end)
			end
		else
			F.status = "Lobby"
			if role == "alt" and F.autoTP then
				setSprint(false) -- the alt lives next to the main, altStep moves it
			else
				goToPad(hum, root)
			end
		end
	end

	------------------------------------------------------------ aim camera
	-- The old version overwrote Camera.CFrame every frame while the default camera script was also writing it, and
	-- the alt itself moved every frame, so the view shook. Now the camera is Scriptable for exactly as long as we aim,
	-- sits at the main's head (nothing of its own body in the way) and the previous camera type is restored afterwards.
	-- UNCALIBRATED: FarmAimHeight / FarmAimBack in CONFIG depend on the game's character size and shot origin.
	local camHeld, camPrev = false, nil
	local function releaseCamera()
		if not camHeld then return end
		camHeld = false
		local cam = workspace.CurrentCamera
		if cam then cam.CameraType = camPrev or Enum.CameraType.Custom end
		camPrev = nil
	end
	local function stepCamera()
		local cam = workspace.CurrentCamera
		local want = cam ~= nil and F.on and not F.paused and F.aimCamera and F.role() == "main"
			and F.autoShoot and (F.mode == KILL or F.ws.inMatch)
		local part, root
		if want then
			local ch, _, r = liveCharacter(player)
			part, root = findAltPart(), r
			if not (ch and part) then want = false end
		end
		if not want then
			releaseCamera()
			return
		end
		if not camHeld then
			camHeld = true
			camPrev = cam.CameraType
			if camPrev == Enum.CameraType.Scriptable then camPrev = Enum.CameraType.Custom end
			cam.CameraType = Enum.CameraType.Scriptable
		end
		local eye = root.Position + Vector3.new(0, CONFIG.FarmAimHeight, 0)
		local dir = part.Position - eye
		if dir.Magnitude < 0.5 then return end
		cam.CFrame = CFrame.lookAt(eye - dir.Unit * CONFIG.FarmAimBack, part.Position)
	end
	RunService:BindToRenderStep(CAMERA_STEP, Enum.RenderPriority.Camera.Value + 1, stepCamera)

	------------------------------------------------------------ leave-list
	local leaving = false
	local function leave(reason)
		if leaving then return end
		leaving = true
		note("Leaving server", reason, "warning")
		pcall(function() player:Kick("xxx.com: " .. reason) end)
		task.delay(1, function() pcall(function() game:Shutdown() end) end)
	end
	function F.checkBlacklist()
		if not F.cfg or not F.leaveOn then return end
		local list = blackSet()
		if next(list) == nil then return end
		for _, p in ipairs(Players:GetPlayers()) do
			if p ~= player and list[string.lower(p.Name)] then
				leave(p.Name .. " is in the server")
				return
			end
		end
	end
	win:_bind(Players.PlayerAdded, function() F.checkBlacklist() end)

	------------------------------------------------------------ control
	function F.resetState()
		F.ws = { lobbyPos = nil, inMatch = false, resetAt = 0, tweening = false }
		F.inMatch, F.paused = false, false
	end

	function F.setOn(v)
		F.on = v and true or false
		F.resetState()
		if F.on then
			F.checkBlacklist()
			F.status = "Starting"
		else
			setSprint(false)
			F.status = "Off"
		end
	end

	function F.setMode(m)
		F.mode = m
		F.resetState()
		setSprint(false)
		F.refreshPlatform()
	end

	function F.savePad()
		local ch, _, root = liveCharacter(player)
		if not ch then return false end
		F.pad = root.Position
		return true
	end

	local warned = {}
	local lastAfk = 0
	task.spawn(function()
		local n = 0
		while not win._destroyed do
			task.wait(0.05)
			n += 1
			if n % 40 == 0 then F.checkBlacklist() end -- every 2 s, so a name typed into the list later is caught too
			if F.on and F.cfg then
				local ok, err = pcall(farmTick)
				if not ok then
					err = tostring(err)
					if not warned[err] then
						warned[err] = true
						warn("[xxx.com] farm error: " .. err)
					end
				end
			end
			-- anti-AFK from the original script: a harmless right click every 30 s while something is running
			if VU and (F.on or F.autoTP) and os.clock() - lastAfk >= 30 then
				lastAfk = os.clock()
				pcall(function()
					VU:CaptureController()
					VU:ClickButton2(Vector2.new(0, 0))
				end)
			end
		end
	end)

	------------------------------------------------------------ auto-save
	local AUTOSAVE_SKIP = { farm_on = true, farm_auto_tp = true } -- running switches never come back on by themselves
	local autosavePath = CONFIG.ConfigFolder .. "/autofarm_" .. safeName(player.Name) .. ".json"
	local fsOk = (writefile and readfile and isfile and makefolder and isfolder) and true or false
	local autosaveReady, lastSaved = false, nil

	local function farmFlag(flag)
		return string.sub(flag, 1, 5) == "farm_" and not AUTOSAVE_SKIP[flag]
	end

	-- Returns a comparable signature, the flag values and the pad. Keys are sorted so the signature is stable.
	local function snapshot()
		local flags, keys = {}, {}
		for flag, api in pairs(Library._flagApi) do
			if farmFlag(flag) then
				local ok, v = pcall(api.get)
				if ok and v ~= nil then
					flags[flag] = v
					keys[#keys + 1] = flag
				end
			end
		end
		table.sort(keys)
		local parts = {}
		for _, k in ipairs(keys) do parts[#parts + 1] = k .. "=" .. tostring(flags[k]) end
		local pad
		if F.pad then
			pad = { F.pad.X, F.pad.Y, F.pad.Z }
			parts[#parts + 1] = string.format("pad=%.3f,%.3f,%.3f", pad[1], pad[2], pad[3])
		end
		return table.concat(parts, "\n"), flags, pad
	end

	-- force = write even when nothing changed or auto-save was just switched off (so that state is remembered too)
	local function writeAutosave(force)
		if not fsOk or not autosaveReady then return end
		if not F.autosave and not force then return end
		local sig, flags, pad = snapshot()
		if sig == lastSaved and not force then return end
		local ok, err = pcall(function()
			if not isfolder(CONFIG.RootFolder) then makefolder(CONFIG.RootFolder) end
			if not isfolder(CONFIG.ConfigFolder) then makefolder(CONFIG.ConfigFolder) end
			writefile(autosavePath, HttpService:JSONEncode({ v = 1, place = game.PlaceId, flags = flags, pad = pad }))
		end)
		if ok then
			lastSaved = sig
		else
			warn("[xxx.com] auto-save failed: " .. tostring(err))
		end
	end

	local function loadAutosave()
		if not fsOk then
			warn("[xxx.com] auto-save disabled: the executor has no filesystem functions")
			return
		end
		local okExists, exists = pcall(isfile, autosavePath)
		if not (okExists and exists) then return end
		local okRead, data = pcall(function() return HttpService:JSONDecode(readfile(autosavePath)) end)
		if not okRead or type(data) ~= "table" or type(data.flags) ~= "table" then
			warn("[xxx.com] auto-save file is not valid, ignoring it")
			return
		end
		for flag, v in pairs(data.flags) do
			local api = Library._flagApi[flag]
			if api and farmFlag(flag) then pcall(api.set, v) end
		end
		-- the pad is a position in one specific place
		local p = data.pad
		if data.place == game.PlaceId and type(p) == "table" and type(p[1]) == "number" and type(p[2]) == "number"
			and type(p[3]) == "number" then
			F.pad = Vector3.new(p[1], p[2], p[3])
		end
		note("Auto-save", "Farm settings restored", "success")
	end

	task.spawn(function()
		while not win._destroyed do
			task.wait(CONFIG.FarmAutoSaveEvery)
			pcall(writeAutosave, false)
		end
	end)

	win:_onCleanup(function()
		pcall(writeAutosave, false) -- last state, before everything below resets it
		F.on = false
		F.autoTP = false
		setSprint(false)
		pcall(function() RunService:UnbindFromRenderStep(CAMERA_STEP) end)
		releaseCamera()
		pcall(F.leavePlatform)
		dropPlatform()
		F.cfg = nil
	end)

	------------------------------------------------------------ phase, role and mode gating
	-- tag(item, pred): the card is shown only while pred() is true. G(pred) is a proxy of this tab: calling any Add*
	-- method on it builds the card as usual and tags it. refreshGates() re-evaluates every predicate and reflows;
	-- call it after anything a predicate reads (role, mode, auto shoot, auto go, go mode, alt action, auto TP, platform).
	local function inSetup() return F.cfg == nil end
	-- ready phase, optionally limited to a role, a mode and an extra condition
	local function when(role, mode, extra)
		return function()
			local cfg = F.cfg
			if not cfg then return false end
			if role and cfg.role ~= role then return false end
			if mode and F.mode ~= mode then return false end
			if extra and not extra() then return false end
			return true
		end
	end

	local gated = {}
	local function tag(item, pred)
		item.gated = not pred()
		tab:_syncItem(item)
		gated[#gated + 1] = { item = item, pred = pred }
	end
	local function G(pred)
		return setmetatable({}, {
			__index = function(_, method)
				return function(_, opts)
					local before = #tab._items
					local api = tab[method](tab, opts)
					for i = before + 1, #tab._items do tag(tab._items[i], pred) end
					return api
				end
			end,
		})
	end
	local function refreshGates()
		for _, g in ipairs(gated) do
			local hide = not g.pred()
			if g.item.gated ~= hide then
				g.item.gated = hide
				tab:_syncItem(g.item)
			end
		end
		tab:_reflow(false)
	end

	local anyG = G(when())
	local killG = G(when(nil, KILL))
	local platG = G(when(nil, KILL, function() return F.usePlatform end))
	local wsG = G(when(nil, WS))
	local goG = G(when(nil, WS, function() return F.autoGo end))
	local tweenG = G(when(nil, WS, function() return F.autoGo and F.goMode == "Tween" end))
	local mainG = G(when("main"))
	local shotG = G(when("main", nil, function() return F.autoShoot end))
	local altG = G(when("alt"))
	local altDistG = G(when("alt", nil, function() return F.mode == KILL or F.altAction == "Auto TP" or F.autoTP end))
	local wsAltG = G(when("alt", WS))

	local refreshReview, refreshReady, confirm, unconfirm, setDraft
	local farmToggle, tpToggle

	------------------------------------------------------------ SETUP: one compact card
	local setup, setupItem = makeCard(self, 148, "Farm setup", "Logged in as " .. player.Name, true, nil, "User", CARD_DIV)
	setupItem.key = "farm setup role main alt accounts confirm"
	tag(setupItem, inSetup)

	local seg = new("Frame", {
		Position = UDim2.fromOffset(14, 56), Size = UDim2.new(1, -28, 0, 30), BackgroundColor3 = T.Chip, Parent = setup,
	})
	corner(seg, 9)
	stroke(seg, T.Stroke, 1, 0.5)
	local segBtns = {}
	local function renderSeg()
		for key, b in pairs(segBtns) do
			local on = draft.role == key
			tween(b, 0.2, {
				BackgroundColor3 = Library.Accent, BackgroundTransparency = on and 0 or 1,
				TextColor3 = on and T.KnobOn or T.Sub,
			})
		end
	end
	for i, def in ipairs({ { "main", "Main account" }, { "alt", "Alt account" } }) do
		local b = new("TextButton", {
			Text = def[2], Font = T.Bold, TextSize = 12, TextColor3 = T.Sub, AutoButtonColor = false,
			BackgroundColor3 = Library.Accent, BackgroundTransparency = 1,
			Position = i == 1 and UDim2.new(0, 4, 0, 4) or UDim2.new(0.5, 2, 0, 4), Size = UDim2.new(0.5, -6, 1, -8),
			Parent = seg,
		})
		corner(b, 7)
		b.MouseButton1Click:Connect(function()
			if F.cfg then return end
			Library:PlaySound("Click")
			setDraft(def[1])
		end)
		segBtns[def[1]] = b
	end
	accentHook(function() renderSeg() end)

	-- a captioned text field inside the setup card; y is set by layout()
	local function field(caption, placeholder, flag)
		local holder = new("Frame", {
			Position = UDim2.fromOffset(14, 98), Size = UDim2.new(1, -28, 0, 46), BackgroundTransparency = 1,
			Visible = false, Parent = setup,
		})
		local cap = new("TextLabel", {
			BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 14), Font = T.Font, TextSize = 11, TextColor3 = T.Sub,
			TextXAlignment = Enum.TextXAlignment.Left, Text = caption, Parent = holder,
		})
		local frame = new("Frame", {
			Position = UDim2.fromOffset(0, 16), Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = T.Chip, Parent = holder,
		})
		corner(frame, 9)
		local st = stroke(frame, T.Stroke, 1, 0.5)
		local box = new("TextBox", {
			BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -20, 1, 0),
			Font = T.Font, TextSize = 12, TextColor3 = T.Text, PlaceholderText = placeholder, PlaceholderColor3 = T.Sub,
			TextXAlignment = Enum.TextXAlignment.Left, ClearTextOnFocus = false, Text = "", Parent = frame,
		})
		box.Focused:Connect(function() tween(st, 0.2, { Transparency = 0.05 }) end)
		box.FocusLost:Connect(function() tween(st, 0.2, { Transparency = 0.5 }) end)
		local api = {
			holder = holder, caption = cap,
			Get = function() return box.Text end,
			Set = function(_, v) box.Text = tostring(v) end,
		}
		if flag then
			Library.Flags[flag] = box.Text
			box:GetPropertyChangedSignal("Text"):Connect(function() Library.Flags[flag] = box.Text end)
			registerFlag(flag, { get = api.Get, set = function(v) box.Text = tostring(v) end })
		end
		return api
	end
	local fMain = field("Main account", "username of the main", "farm_main")
	local fAlts = field("Alt accounts", "alt1, alt2", "farm_alts")
	boxes.main, boxes.alts = fMain, fAlts

	-- footer: status line on the left, Confirm on the right
	local foot = new("Frame", {
		Position = UDim2.fromOffset(0, 98), Size = UDim2.new(1, 0, 0, 50), BackgroundTransparency = 1, Parent = setup,
	})
	new("Frame", {
		Position = UDim2.fromOffset(14, 0), Size = UDim2.new(1, -28, 0, 1), BorderSizePixel = 0,
		BackgroundColor3 = T.Stroke, BackgroundTransparency = 0.65, Parent = foot,
	})
	local statusDot = new("Frame", {
		AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 14, 0.5, 1), Size = UDim2.fromOffset(8, 8),
		BackgroundColor3 = T.Sub, BorderSizePixel = 0, Parent = foot,
	})
	corner(statusDot, 4)
	local statusLine = new("TextLabel", {
		AnchorPoint = Vector2.new(0, 0.5), BackgroundTransparency = 1, Position = UDim2.new(0, 30, 0.5, 1),
		Size = UDim2.new(1, -(30 + 14 + 120 + 10), 0, 16), Font = T.Font, TextSize = 12, TextColor3 = T.Sub,
		TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd, Text = "", Parent = foot,
	})
	local confirmBtn = new("TextButton", {
		Text = "Confirm", Font = T.Bold, TextSize = 12, TextColor3 = T.Sub, AutoButtonColor = false,
		AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -14, 0.5, 1), Size = UDim2.fromOffset(120, 28),
		BackgroundColor3 = T.Chip, Parent = foot,
	})
	corner(confirmBtn, 9)
	stroke(confirmBtn, T.Stroke, 1, 0.5)

	local lastOk = false
	local function renderConfirm()
		tween(confirmBtn, 0.2, {
			BackgroundColor3 = lastOk and Library.Accent or T.Chip, BackgroundTransparency = 0,
			TextColor3 = lastOk and T.KnobOn or T.Sub,
		})
	end
	accentHook(function() renderConfirm() end)
	confirmBtn.MouseEnter:Connect(function()
		if lastOk then tween(confirmBtn, 0.15, { BackgroundTransparency = 0.15 }) end
	end)
	confirmBtn.MouseLeave:Connect(function() tween(confirmBtn, 0.15, { BackgroundTransparency = 0 }) end)
	confirmBtn.MouseButton1Click:Connect(function()
		Library:PlaySound("Click")
		if confirm then confirm(false) end
	end)

	-- Only the fields that the chosen role needs are shown; the card grows and shrinks with them.
	local function layout(animate)
		local role = draft.role
		local y = 98
		fMain.holder.Visible = role == "alt"
		fAlts.holder.Visible = role ~= nil
		if role == "alt" then
			fMain.holder.Position = UDim2.fromOffset(14, y)
			y += 54
		end
		if role ~= nil then
			fAlts.caption.Text = role == "main" and "Your alt accounts" or "Other alts (optional)"
			fAlts.holder.Position = UDim2.fromOffset(14, y)
			y += 54
		end
		foot.Position = UDim2.fromOffset(0, y)
		setupItem.height = y + 50
		tab:_reflow(animate)
	end

	-- Validates the draft. Returns { role, ok, problem, hint, mainName, mainKey, altList, altSet, sig }.
	local function evaluate()
		local r = { role = draft.role }
		if not draft.role then
			r.hint = "Choose a role to continue"
			return r
		end
		local altList, altSet = parseNames(boxes.alts.Get())
		local mainName, mainKey
		if draft.role == "main" then
			mainName, mainKey = player.Name, ME
			if altSet[ME] then
				r.problem = "Remove your own username from the alt list"
			elseif #altList == 0 then
				r.problem = "Add at least one alt username"
			end
		else
			local mlist = parseNames(boxes.main.Get())
			if #mlist == 0 then
				r.problem = "Enter the main's username"
			elseif #mlist > 1 then
				r.problem = "Enter exactly one main username"
			else
				mainName, mainKey = mlist[1], string.lower(mlist[1])
				if mainKey == ME then
					r.problem = "The main cannot be this account"
				elseif altSet[mainKey] then
					r.problem = "The main is also in the alt list"
				end
			end
			-- this account is always one of the alts of its own setup
			if not altSet[ME] then
				table.insert(altList, 1, player.Name)
				altSet[ME] = true
			end
		end
		if not r.problem then
			local all = {}
			if draft.role == "alt" then all[1] = mainName end
			for _, n in ipairs(altList) do all[#all + 1] = n end
			for _, n in ipairs(all) do
				if not validName(n) then
					r.problem = "'" .. n .. "' is not a valid username"
					break
				end
			end
		end
		r.mainName, r.mainKey, r.altList, r.altSet = mainName, mainKey, altList, altSet
		local keys = {}
		for k in pairs(altSet) do keys[#keys + 1] = k end
		table.sort(keys)
		r.sig = draft.role .. "|" .. (mainKey or "") .. "|" .. table.concat(keys, ",")
		r.ok = r.problem == nil
		return r
	end

	refreshReview = function()
		local r = evaluate()
		local text, color
		if r.ok then
			if r.role == "main" then
				local n = #r.altList
				text = string.format("Ready: main with %d alt%s", n, n == 1 and "" or "s")
			else
				text = "Ready: alt of " .. r.mainName
			end
			color = NOTIF_COLORS.success
		elseif r.problem then
			text, color = r.problem, NOTIF_COLORS.warning
		else
			text, color = r.hint or "", T.Sub
		end
		statusLine.Text = text
		tween(statusLine, 0.2, { TextColor3 = color })
		tween(statusDot, 0.2, { BackgroundColor3 = color })
		lastOk = r.ok == true
		renderConfirm()
	end

	------------------------------------------------------------ READY card: setup summary + two-click "Change setup"
	local ready, readyItem = makeCard(self, 66, "Setup complete", nil, true, nil, "Success", nil)
	readyItem.key = "setup complete change main alt"
	tag(readyItem, when())
	local readyDesc = new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(38, 32), Size = UDim2.new(1, -(38 + 14 + 138 + 10), 0, 16),
		Font = T.Regular, TextSize = 12, TextColor3 = T.Sub, TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, Text = "", Parent = ready,
	})
	local changeBtn = new("TextButton", {
		Text = "Change setup", Font = T.Bold, TextSize = 11, TextColor3 = T.Text, AutoButtonColor = false,
		AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -14, 0.5, 0), Size = UDim2.fromOffset(130, 28),
		BackgroundColor3 = T.Chip, Parent = ready,
	})
	corner(changeBtn, 9)
	stroke(changeBtn, T.Stroke, 1, 0.5)
	local armed, armToken = false, 0
	local function disarm()
		armed = false
		changeBtn.Text = "Change setup"
		tween(changeBtn, 0.2, { BackgroundColor3 = T.Chip, TextColor3 = T.Text })
	end
	changeBtn.MouseButton1Click:Connect(function()
		Library:PlaySound("Click")
		armToken += 1
		if armed then
			disarm()
			if unconfirm then unconfirm(false) end
			return
		end
		armed = true
		local mine = armToken
		changeBtn.Text = "Click again to confirm"
		tween(changeBtn, 0.2, { BackgroundColor3 = NOTIF_COLORS.warning, TextColor3 = T.KnobOn })
		task.delay(3, function()
			if armed and armToken == mine and changeBtn.Parent then disarm() end
		end)
	end)

	refreshReady = function()
		local cfg = F.cfg
		if not cfg then return end
		if cfg.role == "main" then
			local n = #cfg.altList
			readyDesc.Text = string.format("Main  ·  %d alt%s: %s", n, n == 1 and "" or "s", table.concat(cfg.altList, ", "))
		else
			readyDesc.Text = "Alt  ·  main: " .. cfg.mainName
		end
	end

	------------------------------------------------------------ confirm / unconfirm / draft
	setDraft = function(r)
		if r ~= "main" and r ~= "alt" then r = nil end
		draft.role = r
		Library.Flags.farm_role = r or false
		renderSeg()
		layout(true)
		refreshReview()
	end

	confirm = function(fromConfig)
		if F.cfg then return true end
		local r = evaluate()
		if not r.ok then
			note(fromConfig and "Saved setup not applied" or "Setup", r.problem or r.hint or "The setup is incomplete", "warning")
			return false
		end
		F.cfg = {
			role = r.role, main = r.mainKey, mainName = r.mainName, alts = r.altSet, altList = r.altList, sig = r.sig,
		}
		altCache = nil
		F.resetState()
		if not F.on then F.status = "Off" end
		Library.Flags.farm_confirmed = true
		disarm()
		refreshReady()
		refreshGates()
		if not fromConfig then
			note("Setup confirmed", r.role == "main" and "This account is the Main" or ("This account is an Alt of " .. r.mainName), "success")
		end
		F.checkBlacklist()
		return true
	end

	unconfirm = function(quiet)
		if not F.cfg then return end
		F.cfg = nil
		altCache = nil
		-- everything the setup enabled goes off with it
		if farmToggle and farmToggle.Get() then farmToggle:Set(false) end
		F.setOn(false)
		if tpToggle and tpToggle.Get() then tpToggle:Set(false) end
		F.autoTP, F.tpState = false, nil
		F.leavePlatform()
		Library.Flags.farm_confirmed = false
		refreshGates()
		layout(true)
		refreshReview()
		if not quiet then note("Setup", "Setup reopened, the farm is stopped", "info") end
	end

	------------------------------------------------------------ READY card: status
	local function statusText()
		local cfg = F.cfg
		if not cfg then return "Setup not finished" end
		local text = "This account: " .. (cfg.role == "main" and "Main" or "Alt") .. "  ·  " .. F.mode .. "\nStatus: " .. F.status
		if cfg.role == "alt" and (F.autoTP or (F.on and F.mode == KILL)) then
			text = text .. "\nFollow: " .. (F.tpState or "starting")
		end
		return text
	end
	-- the card height is measured from the first text, so it is created with three lines (the longest case)
	local statusLabel = anyG:AddLabel({ Title = "Farm status", Icon = "Info", Wide = true, Text = "-\n-\n-" })
	local lastStatus = statusText()
	statusLabel:Set(lastStatus)

	local statAcc, setupAcc, lastSig = 0, 0, ""
	win:_bind(RunService.Heartbeat, function(dt)
		-- setup phase: re-validate when the role or one of the name boxes changed (typing, config load)
		setupAcc += dt
		if setupAcc >= 0.2 then
			setupAcc = 0
			if not F.cfg then
				local sig = tostring(draft.role) .. "|" .. boxes.main.Get() .. "|" .. boxes.alts.Get()
				if sig ~= lastSig then
					lastSig = sig
					refreshReview()
				end
			end
		end
		-- ready phase: status text
		statAcc += dt
		if statAcc < 0.4 then return end
		statAcc = 0
		if not F.cfg or not (win.Visible and win._active == tab) then return end
		local text = statusText()
		if text ~= lastStatus then
			lastStatus = text
			statusLabel:Set(text)
		end
	end)

	------------------------------------------------------------ READY: always shown (both roles, both modes)
	farmToggle = anyG:AddToggle({
		Title = "Auto farm", Description = "Runs the selected mode", Icon = "Farm", Flag = "farm_on",
		Callback = function(on) F.setOn(on) end,
	})
	anyG:AddDropdown({
		Title = "Mode", Description = "Kill farm or Winstreak", Icon = "Spin",
		Options = { KILL, WS }, Default = F.mode, Flag = "farm_mode",
		Callback = function(v)
			F.setMode(v)
			refreshGates()
		end,
	})

	------------------------------------------------------------ READY: Kill farm only
	killG:AddToggle({
		Title = "Sky platform", Description = "Farm on a private platform", Icon = "World", Simple = true,
		Default = F.usePlatform, Flag = "farm_platform",
		Callback = function(on)
			F.usePlatform = on
			F.refreshPlatform()
			refreshGates()
		end,
	})
	platG:AddSlider({
		Title = "Platform height", Icon = "Move", Min = 5000, Max = 100000, Increment = 5000, Default = F.platformY,
		Suffix = " studs", Flag = "farm_platform_y", Callback = function(v) F.platformY = v end,
	})
	platG:AddButton({
		Title = "Go to platform", Description = "Teleports you onto the sky platform", Icon = "Flash",
		Callback = function()
			if not F.goNow() then note("Farm", "No living character", "warning") end
		end,
	})
	platG:AddButton({
		Title = "Leave platform", Description = "Stops the farm and takes you back", Icon = "Move",
		Callback = function()
			-- the farm would send you straight back otherwise
			if farmToggle and farmToggle.Get() then farmToggle:Set(false) end
			if tpToggle and tpToggle.Get() then tpToggle:Set(false) end
			if F.leavePlatform() then
				note("Farm", "Back where you were", "info")
			else
				note("Farm", "You are not on the platform", "warning")
			end
		end,
	})

	------------------------------------------------------------ READY: Winstreak only
	wsG:AddToggle({
		Title = "Auto go to pad", Description = "Back to the pad between matches", Icon = "Move", Simple = true,
		Default = F.autoGo, Flag = "farm_auto_go",
		Callback = function(on)
			F.autoGo = on
			refreshGates()
		end,
	})
	goG:AddDropdown({
		Title = "Go mode", Description = "Walk or Tween to the pad", Icon = "Move",
		Options = { "Walk", "Tween" }, Default = F.goMode, Flag = "farm_go_mode",
		Callback = function(v)
			F.goMode = v
			refreshGates()
		end,
	})
	tweenG:AddSlider({
		Title = "Tween time", Icon = "Flash", Min = 0.1, Max = 2, Increment = 0.1, Default = F.tweenTime,
		Suffix = " s", Flag = "farm_tween", Callback = function(v) F.tweenTime = v end,
	})
	wsG:AddSlider({
		Title = "Match distance", Description = "Far from lobby = in a match", Icon = "World", Min = 30, Max = 500,
		Increment = 10, Default = F.matchDist, Suffix = " studs", Flag = "farm_match_dist",
		Callback = function(v) F.matchDist = v end,
	})
	wsG:AddButton({
		Title = "Save pad here", Description = "Stores your current position as the pad", Icon = "Save",
		Callback = function()
			if F.savePad() then note("Farm", "Pad saved", "success") else note("Farm", "No living character", "warning") end
		end,
	})
	wsG:AddButton({
		Title = "Clear pad", Description = "Forgets the saved pad position", Icon = "Close",
		Callback = function()
			F.pad = nil
			note("Farm", "Pad cleared", "info")
		end,
	})
	mainG:AddToggle({
		Title = "Main: auto shoot", Description = "Main only: shoots by itself", Icon = "Combat", Simple = true,
		Default = F.autoShoot, Flag = "farm_auto_shoot",
		Callback = function(on)
			F.autoShoot = on
			refreshGates()
		end,
	})
	wsAltG:AddDropdown({
		Title = "Alt: match action", Description = "Auto TP or Auto Reset", Icon = "Users",
		Options = { "Auto TP", "Auto Reset" }, Default = F.altAction, Flag = "farm_alt_action",
		Callback = function(v)
			F.altAction = v
			refreshGates()
		end,
	})

	------------------------------------------------------------ READY: main (cards that depend on the mode only through a condition)
	mainG:AddDropdown({
		Title = "Equip slot", Description = "Pressed when no tool is held", Icon = "Keyboard",
		Options = { "None", "1", "2", "3", "4", "5" }, Default = F.equipSlot, Flag = "farm_slot",
		Callback = function(v) F.equipSlot = v end,
	})
	shotG:AddSlider({
		Title = "Shoot interval", Icon = "Target", Min = 50, Max = 1000, Increment = 10, Default = F.shootMs,
		Suffix = " ms", Flag = "farm_shoot_ms", Callback = function(v) F.shootMs = v end,
	})
	shotG:AddToggle({
		Title = "Aim camera at alt", Description = "Off = your own camera", Icon = "Target", Simple = true,
		Default = F.aimCamera, Flag = "farm_aim", Callback = function(on) F.aimCamera = on end,
	})

	------------------------------------------------------------ READY: alt (both modes)
	tpToggle = altG:AddToggle({
		Title = "Auto TP to main", Description = "Stays on the main, even after respawn", Icon = "Users", Simple = true,
		Default = F.autoTP, Flag = "farm_auto_tp",
		Callback = function(on)
			F.autoTP = on
			F.tpState = on and "starting" or nil
			if on and not findMain() then
				note("Auto TP", "The main is not in this server yet, waiting for it", "warning")
			end
			refreshGates()
		end,
	})
	altDistG:AddSlider({
		Title = "Alt distance", Description = "In front of the main", Icon = "Users", Min = 2, Max = 10, Increment = 1,
		Default = F.altDist, Suffix = " studs", Flag = "farm_alt_dist", Callback = function(v) F.altDist = v end,
	})

	------------------------------------------------------------ READY: safety and auto-save (both roles, both modes)
	anyG:AddToggle({
		Title = "Pause near strangers", Description = "Stops when a stranger is close", Icon = "Warning", Simple = true,
		Default = F.safety, Flag = "farm_safety", Callback = function(on) F.safety = on end,
	})
	anyG:AddSlider({
		Title = "Safe radius", Icon = "Eye", Min = 30, Max = 500, Increment = 10, Default = F.safeRadius,
		Suffix = " studs", Flag = "farm_safe_radius", Callback = function(v) F.safeRadius = v end,
	})
	anyG:AddToggle({
		Title = "Leave on listed player", Description = "Kicks you out when one joins", Icon = "Power", Simple = true,
		Default = F.leaveOn, Flag = "farm_leave",
		Callback = function(on)
			F.leaveOn = on
			F.checkBlacklist()
		end,
	})
	boxes.black = anyG:AddTextbox({
		Title = "Leave-list", Description = "Usernames, comma separated", Icon = "Users",
		Placeholder = "username1, username2", Flag = "farm_blacklist",
	})
	anyG:AddToggle({
		Title = "Auto-save", Description = fsOk and "Saves farm settings by itself" or "Executor has no file access",
		Icon = "Save", Simple = true, Default = F.autosave, Flag = "farm_autosave",
		Callback = function(on)
			F.autosave = on
			writeAutosave(true) -- remembers the switch itself, also when it was just turned off
		end,
	})

	------------------------------------------------------------ flags for the setup itself
	Library.Flags.farm_role = false
	Library.Flags.farm_confirmed = false
	registerFlag("farm_role", {
		get = function() return draft.role or false end,
		set = function(v) setDraft(type(v) == "string" and v or nil) end,
	})
	registerFlag("farm_confirmed", {
		get = function() return F.cfg ~= nil end,
		-- Deferred so that farm_role / farm_main / farm_alts of the same config are applied first (pairs() order).
		set = function(v)
			task.defer(function()
				if win._destroyed then return end
				if v == true then
					local r = evaluate()
					if F.cfg and r.ok and F.cfg.sig == r.sig then return end -- already running this exact setup
					if F.cfg then unconfirm(true) end
					confirm(true)
				elseif F.cfg then
					unconfirm(true)
				end
			end)
		end,
	})

	-- initial state: setup phase, nothing else visible
	renderSeg()
	layout(false)
	refreshReview()
	refreshGates()

	-- restore the saved farm settings, then start saving changes (a moment later, so the restore itself is not
	-- written back half-applied)
	loadAutosave()
	task.delay(2, function()
		autosaveReady = true
	end)

	return { Farm = F, Toggle = farmToggle }
end

----------------------------------------------------------------------
-- Built-in settings tab (menu key, accent, sound + notifications + theme, config, unload)
----------------------------------------------------------------------
local UI_SIZES = { Tiny = 0.65, Small = 0.8, Normal = 1, Large = 1.15 }
local UI_SIZE_ORDER = { "Tiny", "Small", "Normal", "Large" }

function Window:AddSettingsTab(o)
	o = o or {}
	local win = self
	-- o.Tab: add the cards to an existing tab instead of creating a new one
	local tab = o.Tab or self:AddTab({ Name = o.Name or "Settings", Icon = o.Icon or "Settings" })

	tab:AddKeybind({
		Title = "Menu key", Description = "Show or hide this window", Icon = "Keyboard", Default = win._toggleKey,
		OnChange = function(k) win._toggleKey = k or Enum.KeyCode.RightShift end,
	})
	tab:AddDropdown({
		Title = "Accent", Description = "Colour of switches and sliders", Icon = "Palette",
		Options = ACCENT_ORDER, Default = "Silver",
		Flag = "ui_accent", Callback = function(name) Library:SetAccent(ACCENT_PRESETS[name]) end,
	})
	tab:AddDropdown({
		Title = "Heading font", Description = "Title, card names and tabs", Icon = "type",
		Options = HEADING_FONT_NAMES, Default = Library.HeadingFont, Flag = "ui_heading_font",
		Callback = function(name) Library:SetHeadingFont(name) end,
	})
	tab:AddToggleDropdown({
		Title = "Sound & alerts", Description = "Menu sounds, pop-ups and audio theme", Icon = "Volume", Side = "left",
		Toggles = {
			{
				Title = "UI sounds", Description = "Click and switch sounds", Default = true, Flag = "ui_sounds",
				Callback = function(v) Library.SoundsEnabled = v end,
			},
			{
				Title = "Notifications", Description = "Pop-ups in the bottom right", Default = true, Flag = "ui_notifications",
				Callback = function(v) Library.NotificationsEnabled = v end,
			},
		},
		Dropdown = {
			Title = "Sound theme", Description = "Glass, Soft, Mechanical or Retro",
			Options = THEME_ORDER, Default = Library.SoundTheme, Flag = "ui_sound_theme",
			Callback = function(name) Library:SetSoundTheme(name, true) end,
		},
	})
	local nameBox = tab:AddTextbox({
		Title = "Config name", Description = "Saved in " .. CONFIG.ConfigFolder, Icon = "Edit",
		Default = "default", Placeholder = "name",
	})
	tab:AddButton({
		Title = "Save config", Description = "Write all flagged elements to disk", Icon = "Save",
		Callback = function()
			local ok, err = Library:SaveConfig(nameBox.Get())
			Library:Notify({
				Title = "Config", Content = ok and ("Saved " .. safeName(nameBox.Get())) or ("Save failed: " .. tostring(err)),
				Type = ok and "success" or "error", Force = true,
			})
		end,
	})
	tab:AddButton({
		Title = "Load config", Description = "Apply a saved config", Icon = "Download",
		Callback = function()
			local ok, err = Library:LoadConfig(nameBox.Get())
			Library:Notify({
				Title = "Config", Content = ok and ("Loaded " .. safeName(nameBox.Get())) or ("Load failed: " .. tostring(err)),
				Type = ok and "success" or "error", Force = true,
			})
		end,
	})
	tab:AddDropdown({
		Title = "UI size", Description = "Make the window smaller or larger", Icon = "Dashboard", Side = "right",
		Options = UI_SIZE_ORDER, Default = "Normal", Flag = "ui_size",
		Callback = function(name) win:SetUIScale(UI_SIZES[name] or 1) end,
	})
	tab:AddButton({ Title = "Center window", Description = "Reset the window position", Icon = "Move", Callback = function() win:Center() end })
	tab:AddButton({ Title = "Unload", Description = "Remove this UI completely", Icon = "Power", Callback = function() win:Destroy() end })
	return tab
end

----------------------------------------------------------------------
-- Shared FOV: one set of settings for Silent aim and Aim assist.
-- Screen-space pixels, offsets are measured from the centre of the shape. Controls live in the Silent aim card.
-- UNCALIBRATED: the oval / rectangle stretch factors (ax, ay) are a taste choice.
----------------------------------------------------------------------
local FOV_SHAPE_NAMES = { "Circle", "Oval", "Tall oval", "Square", "Rectangle", "Diamond" }
local FOV_SHAPES = {
	Circle = { kind = "ellipse", ax = 1, ay = 1 },
	Oval = { kind = "ellipse", ax = 1.5, ay = 1 },
	["Tall oval"] = { kind = "ellipse", ax = 1, ay = 1.5 },
	Square = { kind = "box", ax = 1, ay = 1 },
	Rectangle = { kind = "box", ax = 1.5, ay = 1 },
	Diamond = { kind = "diamond", ax = 1, ay = 1 },
}

Library.FOV = { radius = 100, shape = "Circle", visible = true, thickness = CONFIG.FovThickness }

local function fovExtents()
	local f = Library.FOV
	local s = FOV_SHAPES[f.shape] or FOV_SHAPES.Circle
	local r = math.max(tonumber(f.radius) or 100, 1)
	return s, math.max(r * s.ax, 1), math.max(r * s.ay, 1)
end

-- dx, dy: pixel offset from the centre of the FOV
local function insideFov(dx, dy)
	local s, hx, hy = fovExtents()
	if s.kind == "box" then
		return math.abs(dx) <= hx and math.abs(dy) <= hy
	elseif s.kind == "diamond" then
		return math.abs(dx) / hx + math.abs(dy) / hy <= 1
	end
	return (dx / hx) ^ 2 + (dy / hy) ^ 2 <= 1
end

-- FOV outline: only a thin line, drawn with the executor's Drawing library (same settings as Drawing.new("Circle"):
-- Thickness, Color, Transparency, NumSides, Filled = false). No glow, no fill, no animation.
--   Circle            : Drawing "Circle"
--   Square, Rectangle : Drawing "Square"
--   Diamond           : Drawing "Quad"
--   Oval, Tall oval   : a polygon of Drawing "Line" objects (a Circle cannot be stretched)
-- Note that Drawing.Transparency is inverted compared to Roblox GUI: 1 = fully visible, 0 = invisible.
-- Needs the Drawing library; without it nothing is drawn (one warning in the console).
-- Update(show, center): center is in the same space as UserInputService:GetMouseLocation().
-- Destroy() removes every Drawing object (the callers register it as a window cleanup).
local function newFovOutline()
	local SIDES = CONFIG.FovSides
	local hasDrawing = type(Drawing) == "table" and type(Drawing.new) == "function"
	if not hasDrawing then warn("[xxx.com] Drawing library not available, the FOV outline will not be drawn") end

	local all = {} -- every Drawing object, for Destroy and for thickness changes
	local thickness = math.max(tonumber(Library.FOV.thickness) or 1, 1)

	local function make(class)
		local ok, d = pcall(function() return Drawing.new(class) end)
		if not ok or not d then
			warn("[xxx.com] Drawing.new(" .. class .. ") failed: " .. tostring(d))
			return nil
		end
		pcall(function()
			d.Thickness = thickness
			d.Color = CONFIG.FovColor
			d.Transparency = CONFIG.FovTransparency
			d.Filled = false
			d.Visible = false
		end)
		all[#all + 1] = d
		return d
	end

	local circle, square, quad
	local lines = {}
	local active = nil -- "circle" | "box" | "diamond" | "poly" | nil

	local function hideObjects(keep)
		if keep ~= "circle" and circle then circle.Visible = false end
		if keep ~= "box" and square then square.Visible = false end
		if keep ~= "diamond" and quad then quad.Visible = false end
		if keep ~= "poly" then
			for _, l in ipairs(lines) do l.Visible = false end
		end
	end

	-- ellipse points (offsets from the centre), rebuilt only when the extents change
	local pts, ptsKey = {}, nil
	local function ellipsePoints(hx, hy)
		local key = hx .. "|" .. hy
		if key == ptsKey then return pts end
		ptsKey = key
		pts = {}
		local per = math.pi * (3 * (hx + hy) - math.sqrt((3 * hx + hy) * (hx + 3 * hy))) -- Ramanujan
		local n = math.clamp(math.ceil(per / 8), 48, 128)
		for i = 0, n - 1 do
			local a = (i / n) * TWO_PI
			pts[#pts + 1] = Vector2.new(math.cos(a) * hx, math.sin(a) * hy)
		end
		return pts
	end

	local out = {}

	function out.Update(show, center)
		if not hasDrawing or not show or not center then
			if active then
				hideObjects(nil)
				active = nil
			end
			return
		end

		-- follows Library.FOV.thickness (CONFIG.FovThickness), applied to every object including hidden ones
		local th = math.max(tonumber(Library.FOV.thickness) or 1, 1)
		if th ~= thickness then
			thickness = th
			for _, d in ipairs(all) do pcall(function() d.Thickness = th end) end
		end

		local s, hx, hy = fovExtents()
		local mode
		if s.kind == "ellipse" then
			mode = (hx == hy) and "circle" or "poly"
		elseif s.kind == "box" then
			mode = "box"
		else
			mode = "diamond"
		end
		if mode ~= active then
			hideObjects(mode)
			active = mode
		end

		if mode == "circle" then
			circle = circle or make("Circle")
			if not circle then return end
			circle.NumSides = SIDES
			circle.Radius = hx
			circle.Position = center
			circle.Visible = true
		elseif mode == "box" then
			square = square or make("Square")
			if not square then return end
			square.Size = Vector2.new(hx * 2, hy * 2)
			square.Position = Vector2.new(center.X - hx, center.Y - hy)
			square.Visible = true
		elseif mode == "diamond" then
			quad = quad or make("Quad")
			if not quad then return end
			quad.PointA = Vector2.new(center.X, center.Y - hy)
			quad.PointB = Vector2.new(center.X + hx, center.Y)
			quad.PointC = Vector2.new(center.X, center.Y + hy)
			quad.PointD = Vector2.new(center.X - hx, center.Y)
			quad.Visible = true
		else
			local p = ellipsePoints(hx, hy)
			local n = #p
			for i = 1, n do
				local l = lines[i]
				if not l then
					l = make("Line")
					if not l then return end
					lines[i] = l
				end
				l.From = center + p[i]
				l.To = center + p[i % n + 1]
				l.Visible = true
			end
			for i = n + 1, #lines do lines[i].Visible = false end
		end
	end

	function out.Destroy()
		for _, d in ipairs(all) do
			pcall(function() d:Remove() end)
		end
		table.clear(all)
		table.clear(lines)
		circle, square, quad, active = nil, nil, nil, nil
	end

	return out
end

----------------------------------------------------------------------
-- Silent aim card (Combat tab). Ported from the Zenith Hub script (its "SA2" system): while it is on, shots are
-- redirected to the best target inside the FOV by rewriting the arguments of Workspace:Raycast and of
-- FireServer / InvokeServer calls whose remote name contains one of RemoteNames.
--
-- ONE card holds everything: Silent aim switch + keybind chip (EMPTY by default), Wall check, Show FOV, FOV size,
-- FOV shape, Target part. The outline thickness is fixed (CONFIG.FovThickness). The FOV rows drive Library.FOV, which Aim assist uses too. Settings Zenith
-- kept but never showed (team filter, hit chance, range, prediction, 360 mode, wallbang, bullet teleport, aim methods,
-- remote names) stay in the returned State table with Zenith's defaults.
-- Flags (saved with the config): silent_on, silent_on::key, silent_wallcheck, silent_show_fov, silent_fov,
-- silent_fov_shape, silent_target_part.
-- Returns { State = SA, Toggle = switch }.
--
-- Needs: hookmetamethod, newcclosure, getnamecallmethod, checkcaller. Without them the switch turns itself off with a
-- notice. The hooks are installed ONCE per Lua state and are never removed: unloading only detaches this window's
-- handler (getgenv().XXXCOM_SANamecall), after which the hook forwards every call untouched. Re-running the script
-- reuses the installed hook instead of stacking a new one. The optional __index hook for Mouse.Hit is installed only
-- when "Mouse.Hit" is listed in State.aimMethods (not the default).
-- UNVERIFIED: whether the target game builds its shots through Workspace:Raycast or through a remote matching
-- RemoteNames. If shots do not move, find the game's shot remote (or raycast) and extend State.remoteNames / aimMethods.
----------------------------------------------------------------------
function Tab:AddSilentAimCards(o)
	o = o or {}
	local tab = self
	local win = self.Window
	local player = Players.LocalPlayer
	local genv = (type(getgenv) == "function" and getgenv()) or _G
	local isA = game.IsA -- plain function call: unlike remote:IsA() it never touches the namecall method inside the hook
	local MOUSE_HIT = "Mouse.Hit"

	local PART_CHOICES = { "Head", "Torso", "Root", "Closest", "Random" }
	local PART_NAMES = {
		Head = { "Head" },
		Torso = { "UpperTorso", "Torso" }, -- R15 name first, then R6
		Root = { "HumanoidRootPart" },
	}
	-- candidates for "Closest" (R15 and R6 names; missing ones are skipped)
	local BODY_PARTS = {
		"Head", "UpperTorso", "Torso", "LowerTorso", "HumanoidRootPart",
		"LeftUpperArm", "RightUpperArm", "Left Arm", "Right Arm",
		"LeftUpperLeg", "RightUpperLeg", "Left Leg", "Right Leg",
	}

	local SA = {
		on = false,
		part = nil, -- current target part, refreshed every Heartbeat while on
		targetPart = "Head", -- one of PART_CHOICES
		teamTarget = "Enemies", -- "Enemies" | "Teams" | "All"
		wallcheck = false,
		wallbang = false,
		bulletTeleport = false,
		hitChance = 100,
		headshotChance = 100, -- only used by targetPart = "Random"
		threeSixty = false,
		targetRange = 500,
		prediction = 0,
		getTarget = "Closest", -- "Closest" | "Lowest Health"
		aimMethods = { "Raycast" }, -- any of "Raycast", "FireServer", "InvokeServer", "Mouse.Hit"
		remoteNames = { "hit", "bullet", "projectile", "hitscan" },
	}

	local function note(title, content, ntype)
		Library:Notify({ Title = title, Content = content, Type = ntype or "info", Force = true })
	end

	local function hasMethod(name)
		for _, m in ipairs(SA.aimMethods) do
			if m == name then return true end
		end
		return false
	end

	------------------------------------------------------------ target selection
	local function chance(c)
		c = tonumber(c) or 100
		if c >= 100 then return true end
		if c <= 0 then return false end
		return math.random(1, 100) <= c
	end

	local function characterOf(target)
		if typeof(target) ~= "Instance" then return nil end
		if target:IsA("Player") then return target.Character end
		if target:IsA("Model") then return target end
		return nil
	end

	local function alive(target)
		local ch = characterOf(target)
		if not ch then return false end
		local hum = ch:FindFirstChildOfClass("Humanoid")
		return hum ~= nil and hum.Health > 0 and ch:FindFirstChild("HumanoidRootPart") ~= nil
	end

	local function firstOf(ch, names)
		for _, n in ipairs(names) do
			local p = ch:FindFirstChild(n)
			if p and p:IsA("BasePart") then return p end
		end
		return nil
	end

	-- Parts of one character that may be aimed at, according to the Target part setting.
	local function partsOf(ch)
		local mode = SA.targetPart
		if mode == "Closest" then
			local list = {}
			for _, n in ipairs(BODY_PARTS) do
				local p = ch:FindFirstChild(n)
				if p and p:IsA("BasePart") then list[#list + 1] = p end
			end
			return list
		end
		local p
		if mode == "Random" then
			if chance(SA.headshotChance) then
				p = ch:FindFirstChild("Head") or ch:FindFirstChild("HumanoidRootPart")
			else
				p = ch:FindFirstChild("HumanoidRootPart") or ch:FindFirstChild("Head")
			end
		else
			p = firstOf(ch, PART_NAMES[mode] or { tostring(mode) })
		end
		p = p or ch:FindFirstChild("Head") or ch:FindFirstChild("HumanoidRootPart")
		return p and { p } or {}
	end

	local function isEnemy(plr)
		if not plr or plr == player then return false end
		if SA.teamTarget == "All" then return true end
		if SA.teamTarget == "Teams" then
			if player.Team and plr.Team then return player.Team == plr.Team end
			return false
		end
		if player.Team and plr.Team then return player.Team ~= plr.Team end
		return true
	end

	local function visible(ch, part)
		if not SA.wallcheck then return true end
		local cam = workspace.CurrentCamera
		if not cam or not ch or not part then return false end
		local ignore = { ch }
		if player.Character then table.insert(ignore, player.Character) end
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = ignore
		params.IgnoreWater = true
		local origin = cam.CFrame.Position
		return workspace:Raycast(origin, part.Position - origin, params) == nil
	end

	local function predicted(part)
		if not part or not part.Parent then return nil end
		local p = math.clamp(tonumber(SA.prediction) or 0, 0, 0.5)
		if p <= 0 then return part.Position end
		local vel = Vector3.zero
		pcall(function() vel = part.AssemblyLinearVelocity end)
		return part.Position + vel * p
	end

	local function findTarget()
		local cam = workspace.CurrentCamera
		if not cam then return nil, nil end
		local center = Vector2.new(cam.ViewportSize.X / 2, cam.ViewportSize.Y / 2)
		local localChar = player.Character
		local localRoot = localChar and localChar:FindFirstChild("HumanoidRootPart")
		if not localRoot then return nil, nil end

		local range = tonumber(SA.targetRange) or 500
		local bestPlayer, bestPart, bestScore = nil, nil, math.huge

		for _, target in ipairs(Players:GetPlayers()) do
			if isEnemy(target) and alive(target) then
				local ch = target.Character
				for _, part in ipairs(partsOf(ch)) do
					local worldDist = (part.Position - localRoot.Position).Magnitude
					if worldDist <= range then
						local sp, onScreen = cam:WorldToViewportPoint(part.Position)
						local inFov, screenDist = false, math.huge
						if SA.threeSixty then
							inFov = true
						elseif onScreen and sp.Z > 0 then
							local dx, dy = sp.X - center.X, sp.Y - center.Y
							screenDist = dx * dx + dy * dy
							inFov = insideFov(dx, dy)
						end
						-- the (expensive) wall-check raycast only runs for parts that are already inside the FOV
						if inFov and visible(ch, part) then
							local secondary = SA.threeSixty and worldDist or screenDist
							local score
							if SA.getTarget == "Lowest Health" then
								local hum = ch:FindFirstChildOfClass("Humanoid")
								score = (hum and hum.Health or math.huge) + secondary * 1e-9
							else
								score = secondary
							end
							if score < bestScore then
								bestScore, bestPlayer, bestPart = score, target, part
							end
						end
					end
				end
			end
		end
		return bestPlayer, bestPart
	end

	local function updateTarget()
		if not SA.on then
			SA.part = nil
			return
		end
		local _, part = findTarget()
		SA.part = part
	end

	------------------------------------------------------------ argument rewriting
	local function rewriteValue(value, keyHint, targetPos, hitPart)
		local kind = typeof(value)
		keyHint = type(keyHint) == "string" and string.lower(keyHint) or ""

		if kind == "Vector3" then
			if keyHint == "direction" or keyHint == "lookvector" or keyHint == "dir" or keyHint == "aimdirection" then
				local delta = targetPos - value
				return delta.Magnitude > 0 and delta.Unit or value
			elseif keyHint == "hitposition" or keyHint == "hitpos" or keyHint == "endposition" or keyHint == "endpos"
				or keyHint == "targetposition" then
				return targetPos
			elseif SA.bulletTeleport and (keyHint == "origin" or keyHint == "start" or keyHint == "startpos"
				or keyHint == "startposition" or keyHint == "muzzleposition") then
				local delta = targetPos - value
				return delta.Magnitude > 0 and targetPos - delta.Unit * 2 or value
			end
			return value

		elseif kind == "CFrame" then
			if keyHint == "direction" or keyHint == "lookvector" or keyHint == "dir" then
				return CFrame.lookAt(value.Position, targetPos)
			elseif keyHint == "origin" or keyHint == "start" or keyHint == "startpos" or keyHint == "startposition" then
				if SA.bulletTeleport then
					local delta = targetPos - value.Position
					if delta.Magnitude > 0 then return CFrame.new(targetPos - delta.Unit * 2) end
				end
				return value
			end
			return value

		elseif kind == "Ray" then
			local origin = value.Origin
			if SA.bulletTeleport then
				local d = targetPos - origin
				if d.Magnitude > 0 then origin = targetPos - d.Unit * 2 end
			end
			local delta = targetPos - origin
			return delta.Magnitude > 0 and Ray.new(origin, delta.Unit * 1000) or value

		elseif kind == "table" then
			local out = {}
			local hasDirection, hasHitPosition, hasHitPart = false, false, false
			for key, child in pairs(value) do
				local hint = type(key) == "string" and string.lower(key) or ""
				out[key] = rewriteValue(child, hint, targetPos, hitPart)
				if hint == "direction" or hint == "lookvector" or hint == "dir" then
					hasDirection = true
				elseif hint == "hitposition" or hint == "hitpos" or hint == "endposition" or hint == "endpos" then
					hasHitPosition = true
				elseif hint == "hitpart" or hint == "target" then
					hasHitPart = true
				end
			end
			if hasDirection and not hasHitPosition then out.hitPosition = targetPos end
			if hasDirection and not hasHitPart then out.hitPart = hitPart end
			if SA.wallbang then
				for key in pairs(out) do
					local hint = type(key) == "string" and string.lower(key) or ""
					if hint == "hitthroughwall" or hint == "ignorewalls" or hint == "wallbang" or hint == "penetrate" then
						out[key] = true
					end
				end
			end
			return out
		end
		return value
	end

	local function rewriteArguments(args, targetPos, hitPart)
		local new = table.clone(args)
		for i = 1, args.n or #args do
			local value = new[i]
			local kind = typeof(value)
			if kind == "table" or kind == "Ray" then
				new[i] = rewriteValue(value, nil, targetPos, hitPart)
			elseif kind == "Vector3" then
				local delta = targetPos - value
				if delta.Magnitude > 0 then new[i] = delta.Unit * math.max(delta.Magnitude, 1) end
			elseif kind == "CFrame" then
				new[i] = CFrame.lookAt(value.Position, targetPos)
			end
		end
		return new
	end

	local function remoteMatches(remote)
		if typeof(remote) ~= "Instance" then return false end
		if not (isA(remote, "RemoteEvent") or isA(remote, "RemoteFunction") or isA(remote, "UnreliableRemoteEvent")) then
			return false
		end
		local name = string.lower(remote.Name)
		for _, wanted in ipairs(SA.remoteNames) do
			if string.find(name, string.lower(tostring(wanted)), 1, true) then return true end
		end
		return false
	end

	------------------------------------------------------------ hook handlers (called by the once-installed hooks)
	local function restoreMethod(m)
		if type(setnamecallmethod) == "function" then pcall(setnamecallmethod, m) end
	end

	local function handleNamecall(oldNC, ...)
		if not SA.on or checkcaller() then return oldNC(...) end

		local method = getnamecallmethod()
		local isRaycast = method == "Raycast"
		local isFire = method == "FireServer"
		local isInvoke = method == "InvokeServer"
		if not (isRaycast or isFire or isInvoke) then return oldNC(...) end
		if isRaycast and not hasMethod("Raycast") then return oldNC(...) end
		if isFire and not hasMethod("FireServer") then return oldNC(...) end
		if isInvoke and not hasMethod("InvokeServer") then return oldNC(...) end

		local args = table.pack(...)
		if (isFire or isInvoke) and not remoteMatches(args[1]) then return oldNC(...) end
		if not SA.threeSixty and not chance(SA.hitChance) then return oldNC(...) end

		local hitPart = SA.part
		if not hitPart or not hitPart.Parent then return oldNC(...) end
		local targetPos = predicted(hitPart)
		if not targetPos then return oldNC(...) end

		if isRaycast then
			local origin, direction = args[2], args[3]
			if typeof(origin) ~= "Vector3" or typeof(direction) ~= "Vector3" then return oldNC(...) end
			local delta = targetPos - origin
			if SA.bulletTeleport then
				if delta.Magnitude > 0 then
					local unit = delta.Unit
					args[2] = targetPos - unit * 2
					args[3] = unit * (delta.Magnitude + 2)
				end
			elseif SA.wallbang then
				-- stand-in for a RaycastResult: only the fields games normally read
				return {
					Instance = hitPart, Position = targetPos,
					Normal = delta.Magnitude > 0 and delta.Unit or Vector3.new(0, 1, 0),
					Material = hitPart.Material, Distance = delta.Magnitude,
				}
			elseif delta.Magnitude > 0 then
				args[3] = delta.Unit * direction.Magnitude
			end
			restoreMethod(method)
			return oldNC(table.unpack(args, 1, args.n))
		end

		local rewritten = rewriteArguments(args, targetPos, hitPart)
		restoreMethod(method)
		return oldNC(table.unpack(rewritten, 1, args.n))
	end

	local mouseObj
	local function handleIndex(oldIdx, self, key)
		if not SA.on or not hasMethod(MOUSE_HIT) or checkcaller() then return oldIdx(self, key) end
		if key ~= "Hit" and key ~= "Target" and key ~= "TargetFilter" and key ~= "UnitRay" and key ~= "X" and key ~= "Y" then
			return oldIdx(self, key)
		end
		if not mouseObj then mouseObj = player:GetMouse() end
		if self ~= mouseObj then return oldIdx(self, key) end

		local hitPart = SA.part
		local cam = workspace.CurrentCamera
		local targetPos = hitPart and hitPart.Parent and predicted(hitPart)
		if not cam or not targetPos then return oldIdx(self, key) end

		local camPos = cam.CFrame.Position
		local direction = targetPos - camPos
		if key == "Hit" then
			if direction.Magnitude > 0 then return CFrame.lookAt(targetPos, targetPos + direction.Unit) end
		elseif key == "Target" then
			return hitPart
		elseif key == "TargetFilter" then
			return nil
		elseif key == "UnitRay" then
			if direction.Magnitude > 0 then return Ray.new(camPos, direction.Unit * (direction.Magnitude + 5)) end
		elseif key == "X" then
			return cam:WorldToViewportPoint(targetPos).X
		elseif key == "Y" then
			return cam:WorldToViewportPoint(targetPos).Y
		end
		return oldIdx(self, key)
	end

	local function installHooks()
		if type(hookmetamethod) ~= "function" or type(newcclosure) ~= "function"
			or type(getnamecallmethod) ~= "function" or type(checkcaller) ~= "function" then
			return false, "executor lacks hookmetamethod / newcclosure / getnamecallmethod / checkcaller"
		end
		if not genv.XXXCOM_SAHooked then
			local ok, err = pcall(function()
				local oldNC
				oldNC = hookmetamethod(game, "__namecall", newcclosure(function(...)
					local h = genv.XXXCOM_SANamecall
					if h then return h(oldNC, ...) end
					return oldNC(...)
				end))
			end)
			if not ok then return false, "namecall hook failed: " .. tostring(err) end
			genv.XXXCOM_SAHooked = true
		end
		genv.XXXCOM_SANamecall = handleNamecall

		if hasMethod(MOUSE_HIT) then
			if not genv.XXXCOM_SAIndexHooked then
				local ok, err = pcall(function()
					local oldIdx
					oldIdx = hookmetamethod(game, "__index", newcclosure(function(self, key)
						local h = genv.XXXCOM_SAIndex
						if h then return h(oldIdx, self, key) end
						return oldIdx(self, key)
					end))
				end)
				if not ok then return false, "index hook failed: " .. tostring(err) end
				genv.XXXCOM_SAIndexHooked = true
			end
			genv.XXXCOM_SAIndex = handleIndex
		end
		return true
	end

	------------------------------------------------------------ FOV outline (shared with Aim assist, see Library.FOV)
	local fovOutline = newFovOutline()
	win:_onCleanup(fovOutline.Destroy)
	win:_bind(RunService.RenderStepped, function()
		local cam = workspace.CurrentCamera
		if SA.on and Library.FOV.visible and not SA.threeSixty and cam then
			fovOutline.Update(true, Vector2.new(cam.ViewportSize.X / 2, cam.ViewportSize.Y / 2))
		else
			fovOutline.Update(false)
		end
	end)

	local warned = false
	win:_bind(RunService.Heartbeat, function()
		local ok, err = pcall(updateTarget)
		if not ok and not warned then
			warned = true
			warn("[xxx.com] silent aim target error: " .. tostring(err))
		end
	end)

	------------------------------------------------------------ control
	local switch
	local function setEnabled(on)
		if on then
			local ok, why = installHooks()
			if not ok then
				SA.on, SA.part = false, nil
				note("Silent aim unavailable", why or "hook failed", "error")
				if switch and switch:Get() then switch:Set(false) end
				return
			end
			SA.on = true
		else
			SA.on, SA.part = false, nil
		end
	end

	------------------------------------------------------------ the single card
	local TOP = 52 -- first row, under the header and its divider
	local BOTTOM = 10
	local ROW = 42 -- switch row
	local SLIDER_ROW = 54
	local DD_ROW = 56 -- dropdown row, closed

	local card, item = makeCard(self, 300, "Silent aim", "Redirects your shots", o.Wide == true, nil, "Target", CARD_DIV)
	item.side = o.Side -- optional "left" or "right"
	item.key = item.key .. " fov wall check target part shape oval circle keybind"

	local rows = {} -- { frame, h (closed height), extra (open dropdown list) }
	local function newRow(height, divider)
		local frame = new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, height), Parent = card })
		if divider then
			new("Frame", {
				Position = UDim2.new(0, 14, 1, -1), Size = UDim2.new(1, -28, 0, 1), BorderSizePixel = 0,
				BackgroundColor3 = T.Stroke, BackgroundTransparency = 0.65, Parent = frame,
			})
		end
		local row = { frame = frame, h = height, extra = 0 }
		rows[#rows + 1] = row
		return row
	end

	-- Positions the rows, sets the card's closed height and (while a list is open) its open height, then reflows the tab.
	local function relayout(animate)
		local y, closed = TOP, TOP
		for _, row in ipairs(rows) do
			local h = row.h + row.extra
			local pos, size = UDim2.fromOffset(0, y), UDim2.new(1, 0, 0, h)
			if animate then
				tween(row.frame, 0.28, { Position = pos, Size = size })
			else
				row.frame.Position, row.frame.Size = pos, size
			end
			y += h
			closed += row.h
		end
		item.height = closed + BOTTOM
		item.openH = (y > closed) and (y + BOTTOM) or nil
		tab:_reflow(animate)
	end

	local function rowText(parent, y, h, str, size, font, color, rightPad)
		return new("TextLabel", {
			BackgroundTransparency = 1, Position = UDim2.fromOffset(14, y), Size = UDim2.new(1, -(14 + rightPad), 0, h),
			Font = font, TextSize = size, TextColor3 = color, TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd, Text = str or "", Parent = parent,
		})
	end

	-- switch row; Keyed = true adds a keybind chip left of the switch (empty unless spec.Key is given)
	local function addSwitchRow(spec)
		local row = newRow(ROW, spec.Divider ~= false)
		local frame = row.frame
		local state = spec.Default == true
		local keyed = spec.Keyed == true
		local rightPad = keyed and (14 + 46 + 8 + 64 + 10) or (14 + 46 + 12)
		rowText(frame, 5, 16, spec.Title, 13, T.Font, T.Text, rightPad)
		rowText(frame, 22, 14, spec.Description, 11, T.Regular, T.Sub, rightPad)

		local track = new("TextButton", {
			Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -14, 0, 20),
			Size = UDim2.fromOffset(46, 24), BackgroundColor3 = T.Off, Parent = frame,
		})
		corner(track, 12)
		local knob = new("Frame", {
			AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 3, 0.5, 0), Size = UDim2.fromOffset(18, 18),
			BackgroundColor3 = T.Knob, Parent = track,
		})
		corner(knob, 9)
		local function render(animate)
			local d = animate and 0.22 or 0
			tween(track, d, { BackgroundColor3 = state and Library.Accent or T.Off })
			tween(knob, d, {
				Position = state and UDim2.new(0, 25, 0.5, 0) or UDim2.new(0, 3, 0.5, 0),
				BackgroundColor3 = state and T.KnobOn or T.Knob,
			}, Enum.EasingStyle.Back)
		end
		accentHook(function() render(false) end)

		-- mode: nil = full, "silent" = no callback, "config" = callback without sound
		local function set(v, mode)
			state = v and true or false
			render(true)
			if spec.Flag then Library.Flags[spec.Flag] = state end
			if mode == "silent" then return end
			if mode ~= "config" then Library:PlaySound(state and "On" or "Off") end
			if spec.Callback then task.spawn(spec.Callback, state) end
		end
		track.MouseButton1Click:Connect(function() set(not state) end)

		local keyApi
		if keyed then
			keyApi = makeKeyChip(win, frame, UDim2.new(1, -(14 + 46 + 8), 0, 20), Vector2.new(1, 0.5), spec.Key, nil)
			table.insert(win._binds, { key = keyApi, fire = function() set(not state) end })
		end

		if spec.Flag then
			Library.Flags[spec.Flag] = state
			registerFlag(spec.Flag, { get = function() return state end, set = function(v) set(v == true, "config") end })
			if keyApi then
				registerFlag(spec.Flag .. "::key", {
					get = function() local k = keyApi.Get() return k and k.Name or false end,
					set = function(v)
						if type(v) == "string" then
							local ok, kc = pcall(function() return Enum.KeyCode[v] end)
							if ok then keyApi.Set(kc, true) end
						else
							keyApi.Set(nil, true)
						end
					end,
				})
			end
		end
		return { Set = function(_, v) set(v) end, Get = function() return state end }
	end

	local function addSliderRow(spec)
		local row = newRow(SLIDER_ROW, spec.Divider ~= false)
		local frame = row.frame
		local min, max, inc = spec.Min, spec.Max, spec.Increment or 1
		local value = math.clamp(spec.Default or min, min, max)
		rowText(frame, 5, 16, spec.Title, 13, T.Font, T.Text, 14 + 90)
		local valueLabel = new("TextLabel", {
			BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -14, 0, 5),
			Size = UDim2.fromOffset(90, 16), Font = T.Bold, TextSize = 13, TextColor3 = T.Text,
			TextXAlignment = Enum.TextXAlignment.Right, Parent = frame,
		})
		local track = new("Frame", {
			Position = UDim2.new(0, 14, 0, 36), Size = UDim2.new(1, -28, 0, 6), BackgroundColor3 = T.Off, Parent = frame,
		})
		corner(track, 3)
		local fill = new("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Library.Accent, Parent = track })
		corner(fill, 3)
		local knob = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(1, 0.5), Size = UDim2.fromOffset(14, 14),
			BackgroundColor3 = T.Knob, Parent = fill,
		})
		corner(knob, 7)
		accentHook(function(c) fill.BackgroundColor3 = c end)

		local function render(animate)
			local a = (max == min) and 0 or (value - min) / (max - min)
			tween(fill, animate and 0.08 or 0, { Size = UDim2.fromScale(a, 1) }, Enum.EasingStyle.Linear)
			valueLabel.Text = string.format("%d", value) .. (spec.Suffix or "")
		end
		local function set(v, mode)
			v = math.clamp(v, min, max)
			v = min + math.floor((v - min) / inc + 0.5) * inc
			v = math.clamp(v, min, max)
			if v == value then return end
			value = v
			render(true)
			if spec.Flag then Library.Flags[spec.Flag] = value end
			if mode ~= "silent" and spec.Callback then task.spawn(spec.Callback, value) end
		end
		render(false)

		local hit = new("TextButton", {
			Text = "", BackgroundTransparency = 1, Position = UDim2.fromOffset(8, 24), Size = UDim2.new(1, -16, 0, 26),
			Parent = frame,
		})
		local dragging = false
		local function fromX(x)
			local a = math.clamp((x - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
			set(min + (max - min) * a)
		end
		hit.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				tween(knob, 0.15, { Size = UDim2.fromOffset(18, 18) })
				fromX(input.Position.X)
			end
		end)
		win:_bind(UserInputService.InputChanged, function(input)
			if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
				fromX(input.Position.X)
			end
		end)
		win:_bind(UserInputService.InputEnded, function(input)
			if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
				dragging = false
				tween(knob, 0.15, { Size = UDim2.fromOffset(14, 14) })
			end
		end)

		if spec.Flag then
			Library.Flags[spec.Flag] = value
			registerFlag(spec.Flag, { get = function() return value end, set = function(v) if type(v) == "number" then set(v) end end })
		end
		return { Set = function(_, v) set(v) end, Get = function() return value end }
	end

	-- Only one list is open at a time; opening a row grows it and pushes the rows below it down.
	local openDD
	local function addDropdownRow(spec)
		local row = newRow(DD_ROW, spec.Divider ~= false)
		local frame = row.frame
		local options = spec.Options
		local value = spec.Default
		local open = false
		local dd = {}

		rowText(frame, 3, 16, spec.Title, 13, T.Font, T.Text, 14)
		local box = new("TextButton", {
			Text = "", AutoButtonColor = false, Position = UDim2.fromOffset(14, 22), Size = UDim2.new(1, -28, 0, 28),
			BackgroundColor3 = T.Chip, Parent = frame,
		})
		corner(box, 9)
		stroke(box, T.Stroke, 1, 0.5)
		local valueLabel = new("TextLabel", {
			BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -40, 1, 0),
			Font = T.Font, TextSize = 12, TextColor3 = T.Text, TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd, Parent = box,
		})
		local arrow = drawIcon("Chevron", 16, T.Sub, false, {
			AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -8, 0.5, 0), Parent = box,
		})
		local list = new("ScrollingFrame", {
			Position = UDim2.fromOffset(14, 54), Size = UDim2.new(1, -28, 0, 0), BackgroundTransparency = 1,
			BorderSizePixel = 0, ScrollBarThickness = 0, CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y, Parent = frame,
		})
		new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder, Parent = list })

		local buttons = {}
		local function listHeight() return math.min(#options, 5) * 28 end
		local function refreshVisual()
			valueLabel.Text = value ~= nil and tostring(value) or "Select..."
			for name, b in pairs(buttons) do
				b.TextColor3 = (name == tostring(value)) and Library.Accent or T.Sub
			end
		end
		local function setOpen(v)
			if open == v then return end
			if v and openDD and openDD ~= dd then openDD.close() end
			open = v
			if v then openDD = dd elseif openDD == dd then openDD = nil end
			row.extra = v and (listHeight() + 4) or 0
			card.ZIndex = openDD and 10 or 1
			relayout(true)
			tween(list, 0.28, { Size = UDim2.new(1, -28, 0, v and listHeight() or 0) })
			tween(arrow.Frame, 0.25, { Rotation = v and 180 or 0 })
		end
		dd.close = function() setOpen(false) end

		local function set(v, mode)
			value = v
			refreshVisual()
			if spec.Flag then Library.Flags[spec.Flag] = value end
			if mode ~= "silent" then
				if mode ~= "config" then Library:PlaySound("Click") end
				if spec.Callback then task.spawn(spec.Callback, value) end
			end
		end
		for i, name in ipairs(options) do
			local b = new("TextButton", {
				Text = tostring(name), Font = T.Font, TextSize = 12, TextColor3 = T.Sub, AutoButtonColor = false,
				TextXAlignment = Enum.TextXAlignment.Left, BackgroundColor3 = T.CardHover, BackgroundTransparency = 1,
				Size = UDim2.new(1, -4, 0, 26), LayoutOrder = i, Parent = list,
			})
			corner(b, 7)
			padding(b, 10, 0, 0, 0)
			b.MouseEnter:Connect(function() tween(b, 0.15, { BackgroundTransparency = 0.4 }) end)
			b.MouseLeave:Connect(function() tween(b, 0.15, { BackgroundTransparency = 1 }) end)
			b.MouseButton1Click:Connect(function()
				set(name)
				setOpen(false)
			end)
			buttons[tostring(name)] = b
		end
		accentHook(function() refreshVisual() end)
		refreshVisual()
		box.MouseButton1Click:Connect(function()
			Library:PlaySound("Click")
			setOpen(not open)
		end)

		if spec.Flag then
			Library.Flags[spec.Flag] = value
			registerFlag(spec.Flag, {
				get = function() return value end,
				set = function(v)
					for _, n in ipairs(options) do
						if tostring(n) == tostring(v) then set(n, "config") return end
					end
				end,
			})
		end
		return { Set = function(_, v) set(v) end, Get = function() return value end }
	end

	-- the keybind starts EMPTY: it is only assigned when o.Keybind is passed in or the user sets it
	switch = addSwitchRow({
		Title = "Silent aim", Description = "Click the chip to bind a key", Keyed = true, Key = o.Keybind,
		Flag = "silent_on", Callback = function(v) setEnabled(v) end,
	})
	addSwitchRow({
		Title = "Wall check", Description = "Skip targets behind walls", Default = SA.wallcheck,
		Flag = "silent_wallcheck", Callback = function(v) SA.wallcheck = v end,
	})
	addSwitchRow({
		Title = "Show FOV", Description = "Outline for Silent aim and Aim assist", Default = Library.FOV.visible,
		Flag = "silent_show_fov", Callback = function(v) Library.FOV.visible = v end,
	})
	addSliderRow({
		Title = "FOV size", Min = 10, Max = 500, Increment = 5, Default = Library.FOV.radius, Suffix = " px",
		Flag = "silent_fov", Callback = function(v) Library.FOV.radius = v end,
	})
	addDropdownRow({
		Title = "FOV shape", Options = FOV_SHAPE_NAMES, Default = Library.FOV.shape,
		Flag = "silent_fov_shape", Callback = function(v) Library.FOV.shape = v end,
	})
	addDropdownRow({
		Title = "Target part", Options = PART_CHOICES, Default = SA.targetPart, Divider = false,
		Flag = "silent_target_part", Callback = function(v) SA.targetPart = v end,
	})
	relayout(false)

	win:_onCleanup(function()
		SA.on, SA.part = false, nil
		-- the hooks themselves stay installed and forward untouched once no handler is registered
		if genv.XXXCOM_SANamecall == handleNamecall then genv.XXXCOM_SANamecall = nil end
		if genv.XXXCOM_SAIndex == handleIndex then genv.XXXCOM_SAIndex = nil end
	end)

	return { State = SA, Toggle = switch }
end

----------------------------------------------------------------------
-- Aim assist (Combat tab). Ported from the "FiveM Aimbot" script: while the right mouse button is held, the
-- cursor is pulled toward the nearest player whose lock part is inside the shared FOV (centred on the cursor),
-- with optional velocity prediction. The FOV (size, shape, thickness, visibility) is the one set of Library.FOV,
-- controlled from the Silent aim card.
-- Flags: aim_assist_on, aim_assist_team, aim_assist_alive, aim_assist_wallcheck, aim_assist_part, aim_assist_prediction.
-- Returns { Toggle = enable switch }.
-- Needs mousemoverel (or mouse_move, as in the original). Without either, the switch turns itself off with a notice.
-- UNVERIFIED: that mousemoverel / mouse_move exists and moves the cursor relative in the player's executor.
-- UNCALIBRATED: no smoothing, same as the original (full distance to the target every frame).
----------------------------------------------------------------------
function Tab:AddAimAssistCards(o)
	o = o or {}
	local tab = self
	local win = self.Window
	local player = Players.LocalPlayer

	local PART_CHOICES = { "Head", "Torso", "Root" }
	local PART_NAMES = {
		Head = { "Head" },
		Torso = { "UpperTorso", "Torso" }, -- R15 name first, then R6
		Root = { "HumanoidRootPart" },
	}
	local AA = { on = false, holding = false, teamCheck = false, aliveCheck = true, wallCheck = false, lockPart = "Head", prediction = 0.05 }
	local mover
	local toggle

	local function note(title, content, ntype)
		Library:Notify({ Title = title, Content = content, Type = ntype or "info", Force = true })
	end

	local function findPart(ch)
		for _, n in ipairs(PART_NAMES[AA.lockPart] or PART_NAMES.Head) do
			local p = ch:FindFirstChild(n)
			if p and p:IsA("BasePart") then return p end
		end
		return nil
	end

	-- the menu must not steer the cursor while you right-click inside it
	local function mouseOverMenu()
		if not win.Visible then return false end
		local m = UserInputService:GetMouseLocation()
		local p, sz = win._main.AbsolutePosition, win._main.AbsoluteSize
		return m.X >= p.X and m.X <= p.X + sz.X and m.Y >= p.Y and m.Y <= p.Y + sz.Y
	end

	-- Team check. Teams are read from everything a game commonly uses, for both players:
	--   Player.Team (Teams service), Player.TeamColor (when not neutral), attributes and ValueBase children whose name
	--   is team-like (Team, TeamName, TeamId, TeamColor ..., Side, Squad, Faction) on the Player, on its leaderstats and on
	--   its Character, plus "hudSide": on which side of the screen centre the player's avatar sits in the match
	--   scoreboard at the top of the HUD (an avatar image whose URL contains the UserId; left vs right group).
	--   Every key that exists for BOTH players is compared: all equal = teammates, any different = enemies, no
	--   shared key = unknown, treated as enemy (so the aim assist still works).
	-- UNVERIFIED: a game that keeps the team somewhere else (a folder per team, a table in a module) is not covered.
	local TEAM_NAME_SKIP = { "kill", "score", "point", "dmg", "damage", "death", "win", "rank", "level" }
	local function isTeamName(n)
		n = string.lower(n)
		if n == "side" or n == "squad" or n == "faction" then return true end
		if string.sub(n, 1, 4) ~= "team" then return false end
		for _, bad in ipairs(TEAM_NAME_SKIP) do
			if string.find(n, bad, 1, true) then return false end
		end
		return true
	end
	-- UNVERIFIED, game-specific fallback: finds avatar images near the top centre of the screen whose URL contains a
	-- player's UserId and records on which side of the centre they are. Rescanned every 1.5 s, only while Team check is on.
	local hudCache = { at = -10, map = {} }
	local function hudSides()
		local now = os.clock()
		if now - hudCache.at < 1.5 then return hudCache.map end
		hudCache.at = now
		local map = {}
		local pg = player:FindFirstChildOfClass("PlayerGui")
		local cam = workspace.CurrentCamera
		if pg and cam then
			local vp = cam.ViewportSize
			local byId = {}
			for _, p in ipairs(Players:GetPlayers()) do byId[tostring(p.UserId)] = p end
			for _, d in ipairs(pg:GetDescendants()) do
				if (d:IsA("ImageLabel") or d:IsA("ImageButton")) and d.Image ~= "" and d.AbsoluteSize.X > 0 then
					local cxp = d.AbsolutePosition.X + d.AbsoluteSize.X / 2
					local cyp = d.AbsolutePosition.Y + d.AbsoluteSize.Y / 2
					local off = cxp - vp.X / 2
					if cyp < vp.Y * 0.2 and math.abs(off) < vp.X * 0.25 and math.abs(off) > 4 then
						for num in string.gmatch(d.Image, "%d%d%d%d+") do
							local p = byId[num]
							if p then
								local side = off < 0 and "L" or "R"
								if map[p] == nil then map[p] = side elseif map[p] ~= side then map[p] = false end
							end
						end
					end
				end
			end
		end
		for p, v in pairs(map) do
			if v == false then map[p] = nil end
		end
		hudCache.map = map
		return map
	end
	local function collectTeam(plr)
		local info = {}
		if plr.Team ~= nil then info.Team = plr.Team end
		if not plr.Neutral then info.TeamColor = plr.TeamColor end
		local function scan(inst, tag)
			if not inst then return end
			for name, v in pairs(inst:GetAttributes()) do
				if isTeamName(name) then info[tag .. "@" .. name] = v end
			end
			for _, c in ipairs(inst:GetChildren()) do
				if c:IsA("ValueBase") and isTeamName(c.Name) then
					local ok, v = pcall(function() return c.Value end)
					if ok and v ~= nil then info[tag .. "/" .. c.Name] = v end
				end
			end
		end
		scan(plr, "player")
		scan(plr:FindFirstChild("leaderstats"), "stats")
		scan(plr.Character, "char")
		local side = hudSides()[plr]
		if side then info.hudSide = side end
		return info
	end
	local teamCache = setmetatable({}, { __mode = "k" }) -- player -> { at, info }, refreshed twice a second
	local function teamInfo(plr)
		local e = teamCache[plr]
		local now = os.clock()
		if not e or now - e.at > 0.5 then
			e = { at = now, info = collectTeam(plr) }
			teamCache[plr] = e
		end
		return e.info
	end
	-- "same" | "enemy" | "unknown" (no key that exists for both players)
	local function teamState(plr)
		local mine, theirs = teamInfo(player), teamInfo(plr)
		local shared = false
		for k, v in pairs(mine) do
			local o = theirs[k]
			if o ~= nil then
				if o ~= v then return "enemy" end
				shared = true
			end
		end
		return shared and "same" or "unknown"
	end
	local function sameTeam(plr)
		return teamState(plr) == "same"
	end

	-- Tells you what Team check sees right now, so a failing detection is visible at once instead of silently doing nothing.
	local function reportTeamCoverage()
		if not AA.teamCheck then return end
		local mates, foes, unknown = {}, {}, {}
		for _, plr in ipairs(Players:GetPlayers()) do
			if plr ~= player then
				local state = teamState(plr)
				if state == "same" then
					mates[#mates + 1] = plr.Name
				elseif state == "enemy" then
					foes[#foes + 1] = plr.Name
				else
					unknown[#unknown + 1] = plr.Name
				end
			end
		end
		if #mates == 0 and #foes == 0 and #unknown > 0 then
			note("Team check", "This game exposes no team data I can read, so nobody is skipped.", "warning")
		else
			note("Team check", string.format("Teammates: %s\nEnemies: %s\nUnknown: %s",
				#mates > 0 and table.concat(mates, ", ") or "-", #foes > 0 and table.concat(foes, ", ") or "-",
				#unknown > 0 and table.concat(unknown, ", ") or "-"), "info")
		end
	end

	-- Wall check: a ray from the camera to the lock part must not hit anything except that player and yourself.
	-- UNVERIFIED: transparent or non-colliding parts still block the ray (Raycast ignores CanCollide = false only through
	-- RaycastParams.RespectCanCollide, which is not enabled here), so decoration between you and the target can hide it.
	local function visibleTo(cam, ch, part)
		if not AA.wallCheck then return true end
		local ignore = { ch }
		if player.Character then table.insert(ignore, player.Character) end
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = ignore
		params.IgnoreWater = true
		local origin = cam.CFrame.Position
		return workspace:Raycast(origin, part.Position - origin, params) == nil
	end

	-- nearest player (by screen distance to the cursor) whose lock part is on screen and inside the shared FOV
	local function pickTarget(cam, m)
		local bestPart, bestHum, bestD = nil, nil, math.huge
		for _, plr in ipairs(Players:GetPlayers()) do
			if plr ~= player then
				local ch = plr.Character
				local part = ch and findPart(ch)
				local hum = ch and ch:FindFirstChildOfClass("Humanoid")
				local teammate = AA.teamCheck and sameTeam(plr)
				if part and hum and not teammate and (not AA.aliveCheck or hum.Health > 0) then
					local sp, onScreen = cam:WorldToViewportPoint(part.Position)
					if onScreen and sp.Z > 0 then
						local dx, dy = sp.X - m.X, sp.Y - m.Y
						if insideFov(dx, dy) then
							local d = dx * dx + dy * dy
							-- the ray only runs for a candidate that would become the new best
							if d < bestD and visibleTo(cam, ch, part) then bestD, bestPart, bestHum = d, part, hum end
						end
					end
				end
			end
		end
		return bestPart, bestHum
	end

	local outline = newFovOutline()
	win:_onCleanup(outline.Destroy)

	local function step()
		local cam = workspace.CurrentCamera
		local m = UserInputService:GetMouseLocation()
		if AA.on and cam and AA.holding and mover and not mouseOverMenu() then
			local part, hum = pickTarget(cam, m)
			if part and hum.Health > 0 then
				local pos = part.Position
				if AA.prediction > 0 then pos += part.AssemblyLinearVelocity * AA.prediction end
				local sp = cam:WorldToViewportPoint(pos)
				local dx, dy = sp.X - m.X, sp.Y - m.Y
				if sp.Z > 0 and dx == dx and dy == dy then
					pcall(mover, dx, dy)
				end
			end
		end
		outline.Update(AA.on and Library.FOV.visible and cam ~= nil, m)
	end

	local warned = false
	win:_bind(RunService.RenderStepped, function()
		local ok, err = pcall(step)
		if not ok and not warned then
			warned = true
			warn("[xxx.com] aim assist error: " .. tostring(err))
		end
	end)

	win:_bind(UserInputService.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton2 and not UserInputService:GetFocusedTextBox() then
			AA.holding = true
		end
	end)
	win:_bind(UserInputService.InputEnded, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton2 then AA.holding = false end
	end)
	win:_bind(UserInputService.WindowFocusReleased, function() AA.holding = false end)

	local function setEnabled(on)
		if on then
			mover = (type(mousemoverel) == "function" and mousemoverel) or (type(mouse_move) == "function" and mouse_move) or nil
			if not mover then
				AA.on = false
				note("Aim assist unavailable", "executor has neither mousemoverel nor mouse_move", "error")
				if toggle and toggle:Get() then toggle:Set(false) end
				return
			end
			AA.on = true
		else
			AA.on, AA.holding = false, false
		end
	end

	local api = tab:AddToggleDropdown({
		Title = "Aim assist", Description = "Hold right mouse to pull the cursor", Icon = "Target", Side = o.Side,
		Toggles = {
			{ Title = "Enabled", Description = "Hold right mouse to aim", Default = false, Flag = "aim_assist_on", Callback = setEnabled },
			{
				Title = "Team check", Description = "Skip your teammates", Default = false, Flag = "aim_assist_team",
				Callback = function(v)
					AA.teamCheck = v
					if v then task.delay(1.5, reportTeamCoverage) end -- after the first scan of the HUD
				end,
			},
			{
				Title = "Alive check", Description = "Skip dead players", Default = true, Flag = "aim_assist_alive",
				Callback = function(v) AA.aliveCheck = v end,
			},
			{
				Title = "Wall check", Description = "Skip targets behind walls", Default = false, Flag = "aim_assist_wallcheck",
				Callback = function(v) AA.wallCheck = v end,
			},
		},
		Dropdown = {
			Title = "Lock part", Description = "Where the cursor goes", Options = PART_CHOICES, Default = AA.lockPart,
			Flag = "aim_assist_part", Callback = function(v) AA.lockPart = v end,
		},
	})
	toggle = api.Toggles[1]

	tab:AddSlider({
		Title = "Prediction", Description = "Leads moving targets", Icon = "Flash", Min = 0, Max = 0.5, Increment = 0.01,
		Default = AA.prediction, Suffix = " s", Flag = "aim_assist_prediction",
		Callback = function(v) AA.prediction = v end,
	})
	tab:AddLabel({
		Title = "Aim assist FOV", Icon = "Info",
		Text = "Size, shape, thickness and visibility are shared with Silent aim. Change them in the Silent aim card.",
	})

	win:_onCleanup(function() AA.on, AA.holding = false, false end)
	return { Toggle = toggle }
end

----------------------------------------------------------------------
-- About cards (About tab). Content taken from the XXX.COM v1.7 About page: community links (copy to clipboard),
-- a "coming soon" YouTube entry, and version / executor / place id. The version shown is this library's own
-- (o.Version, default CONFIG.Version), not v1.7's. Links live in CONFIG.
----------------------------------------------------------------------
function Tab:AddAboutCards(o)
	o = o or {}

	local function copyText(txt)
		local fn = (type(setclipboard) == "function" and setclipboard) or (type(toclipboard) == "function" and toclipboard)
			or (syn and syn.write_clipboard)
		if not fn then return false end
		return pcall(fn, txt) and true or false
	end

	local function linkCard(title, link)
		return self:AddButton({
			Title = title, Description = link, Icon = "Copy",
			Callback = function()
				if copyText(link) then
					Library:Notify({ Title = "Link copied", Content = link, Type = "success", Force = true })
				else
					Library:Notify({ Title = "Clipboard unavailable", Content = link, Type = "warning", Force = true })
				end
			end,
		})
	end

	linkCard("X17 Discord", CONFIG.DiscordLink)
	linkCard("TikTok", CONFIG.TikTokLink)
	self:AddLabel({ Title = "YouTube", Icon = "Info", Text = "Coming soon" })

	local exec = "unknown"
	if type(identifyexecutor) == "function" then
		local ok, name, ver = pcall(identifyexecutor)
		if ok and type(name) == "string" then
			exec = (type(ver) == "string" and ver ~= "") and (name .. " " .. ver) or name
		end
	end
	self:AddLabel({
		Title = "About", Icon = "Info", Wide = true,
		Text = "Version: " .. (o.Version or CONFIG.Version) .. "\nExecutor: " .. exec .. "\nPlace ID: " .. tostring(game.PlaceId),
	})
end

----------------------------------------------------------------------
-- ESP cards (Visuals tab): Box ESP, Corner box, Skeleton ESP, Tracer ESP + name, distance and health bar.
--
-- Drawing method: identical to newFovOutline. Every shape is a Drawing object created with Drawing.new inside pcall,
-- Thickness / Color / Transparency / Filled / Visible set one by one, Drawing semantics for Transparency
-- (1 = fully visible, 0 = invisible), removed with :Remove() in the window cleanup.
--   Box ESP     : Drawing "Square" (not filled)
--   Corner box  : 8 Drawing "Line"
--   Skeleton    : one Drawing "Line" per bone (R15: 14, R6: 5)
--   Tracer      : one Drawing "Line"
--   Name / distance : Drawing "Text"; health bar: two filled Drawing "Square"
-- Objects are pooled per player and created only when the matching feature is first switched on. An object that
-- was not touched in a frame is hidden at the end of that frame, so toggling a feature off clears it at once.
--
-- Flags (saved with the config): esp_on, esp_on::key, esp_team, esp_box, esp_corner, esp_skeleton, esp_tracer,
-- esp_tracer_origin, esp_name, esp_distance, esp_health, esp_name_source, esp_color_mode, esp_max_dist,
-- esp_thickness, esp_corner_len.
-- State table: Library.ESP (also returned as State).
--
-- Needs the Drawing library. Without it the master switch turns itself off with a notice.
-- UNCALIBRATED: the 2D box is built from the head top and the feet height (see ESP_CONFIG), not from the real model
-- bounds, so unusual rigs (custom heights, HipHeight changes, accessories far above the head) will not be framed
-- exactly. The box does not rotate with the character, it is an upright screen-space box.
-- UNVERIFIED: Team check reads Player.Team only. A game that keeps teams in attributes, values or a custom table is
-- not covered (the Aim assist card has a wider detector, kept private to that card).
----------------------------------------------------------------------
local ESP_CONFIG = {
	Thickness = 1.5,        -- px, starting value of the Line thickness slider
	Transparency = nil,     -- nil = leave the executor default (visible). Set a number only if you know its direction
	MaxDistance = 2000,     -- studs, starting value of the Max distance slider
	CornerPercent = 25,     -- starting value of the Corner length slider (percent of each box side)
	BoxAspect = 0.55,       -- box width = box height * BoxAspect
	HeadPad = 0.1,          -- studs above the top of the head
	R6Below = 3,            -- studs from HumanoidRootPart centre to the feet on R6 rigs
	TextSize = 13,
	TextFont = 2,           -- Drawing font id (2 = Plex on the common executors); ignored if rejected
	HealthBarWidth = 3,     -- px
	HealthBarGap = 4,       -- px between the health bar and the box
}

local ESP_R15_BONES = {
	{ "Head", "UpperTorso" }, { "UpperTorso", "LowerTorso" },
	{ "UpperTorso", "LeftUpperArm" }, { "LeftUpperArm", "LeftLowerArm" }, { "LeftLowerArm", "LeftHand" },
	{ "UpperTorso", "RightUpperArm" }, { "RightUpperArm", "RightLowerArm" }, { "RightLowerArm", "RightHand" },
	{ "LowerTorso", "LeftUpperLeg" }, { "LeftUpperLeg", "LeftLowerLeg" }, { "LeftLowerLeg", "LeftFoot" },
	{ "LowerTorso", "RightUpperLeg" }, { "RightUpperLeg", "RightLowerLeg" }, { "RightLowerLeg", "RightFoot" },
}
local ESP_R6_BONES = {
	{ "Head", "Torso" }, { "Torso", "Left Arm" }, { "Torso", "Right Arm" }, { "Torso", "Left Leg" }, { "Torso", "Right Leg" },
}

function Tab:AddESPCards(o)
	o = o or {}
	local win = self.Window
	local player = Players.LocalPlayer

	local hasDrawing = type(Drawing) == "table" and type(Drawing.new) == "function"
	if not hasDrawing then warn("[xxx.com] Drawing library not available, ESP will not be drawn") end

	local ESP = {
		on = false, teamCheck = false,
		box = false, corner = false, skeleton = false, tracer = false,
		name = false, distance = false, health = false,
		colorMode = "Accent",           -- "Accent" | "White" | "Team color" | "Health"
		tracerOrigin = "Bottom",        -- "Bottom" | "Center" | "Mouse"
		nameSource = "Display name",    -- "Display name" | "Username"
		maxDist = ESP_CONFIG.MaxDistance,
		thickness = ESP_CONFIG.Thickness,
		cornerLen = ESP_CONFIG.CornerPercent,
	}
	Library.ESP = ESP

	local function note(title, content, ntype)
		Library:Notify({ Title = title, Content = content, Type = ntype or "info", Force = true })
	end

	------------------------------------------------------------ drawing pool
	-- Every Drawing object lives in a record { d = object, stamp = frame id of last use }. State is kept in the
	-- record, not in tables keyed by the Drawing object, and Visible / Color are written every frame the object is
	-- used, so nothing depends on how an executor wraps its Drawing objects.
	local entries = {}                                   -- player -> entry
	local frameId = 0
	local anyVisible = false
	local appliedThickness = ESP.thickness
	local warnedClass, warnedErr = {}, {}
	local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new(0, 0, 0)

	local function reportOnce(key, text)
		if warnedErr[key] then return end
		warnedErr[key] = true
		warn("[xxx.com] " .. text)
		note("ESP", text, "error")
	end

	local function rawSet(d, key, value) d[key] = value end
	local function trySet(d, key, value) pcall(rawSet, d, key, value) end

	local function newEntry()
		return { objs = {}, list = {}, thick = {} }
	end

	-- the creation call is wrapped in a function, some executors need Drawing.new to be called as a plain call
	local function create(class)
		return Drawing.new(class)
	end

	-- kind: "line" | "shape" (outline square) | "fill" (filled square) | "back" (translucent filled square) | "text"
	local function make(entry, class, kind)
		local ok, d = pcall(create, class)
		if not ok or not d then
			if not warnedClass[class] then
				warnedClass[class] = true
				reportOnce("new:" .. class, "Drawing.new(" .. class .. ") failed on this executor: " .. tostring(d))
			end
			return nil
		end
		-- Transparency is only written when ESP_CONFIG.Transparency is set: executors disagree on its direction,
		-- the default of a fresh object is always the visible one
		if ESP_CONFIG.Transparency ~= nil then trySet(d, "Transparency", ESP_CONFIG.Transparency) end
		trySet(d, "Color", WHITE)
		if kind == "line" or kind == "shape" then
			trySet(d, "Thickness", ESP.thickness)
			if kind == "shape" then trySet(d, "Filled", false) end
			entry.thick[#entry.thick + 1] = d
		elseif kind == "fill" then
			trySet(d, "Filled", true)
		elseif kind == "back" then
			trySet(d, "Filled", true)
		elseif kind == "text" then
			trySet(d, "Size", ESP_CONFIG.TextSize)
			trySet(d, "Center", true)
			trySet(d, "Outline", true)
			trySet(d, "Font", ESP_CONFIG.TextFont)
		end
		trySet(d, "Visible", false)
		local rec = { d = d, stamp = -1, shown = false }
		entry.list[#entry.list + 1] = rec
		return rec
	end

	local function getObj(entry, slot, class, kind)
		local rec = entry.objs[slot]
		if rec then return rec end
		rec = make(entry, class, kind)
		entry.objs[slot] = rec
		return rec
	end

	-- marks the record as drawn this frame and sets its colour
	local function commit(rec, color)
		rec.stamp = frameId
		trySet(rec.d, "Color", color)
	end

	local function drawLine(entry, slot, a, b, color)
		local rec = getObj(entry, slot, "Line", "line")
		if not rec then return end
		local d = rec.d
		d.From = a
		d.To = b
		commit(rec, color)
	end

	-- Visible is written every frame for used objects and once for unused ones (when it was still on).
	local function finalize(entry)
		for _, rec in ipairs(entry.list) do
			if rec.stamp == frameId then
				rec.shown = true
				trySet(rec.d, "Visible", true)
			elseif rec.shown then
				rec.shown = false
				trySet(rec.d, "Visible", false)
			end
		end
	end

	local function destroyEntry(entry)
		for _, rec in ipairs(entry.list) do
			local d = rec.d
			pcall(function() d:Remove() end)
		end
		table.clear(entry.list)
		table.clear(entry.thick)
		table.clear(entry.objs)
	end

	local function hideAll()
		frameId += 1 -- nothing carries the new id, so finalize hides everything
		for _, entry in pairs(entries) do finalize(entry) end
	end

	local function destroyAll()
		for plr, entry in pairs(entries) do
			destroyEntry(entry)
			entries[plr] = nil
		end
	end

	win:_bind(Players.PlayerRemoving, function(plr)
		local entry = entries[plr]
		if entry then
			destroyEntry(entry)
			entries[plr] = nil
		end
	end)

	------------------------------------------------------------ helpers
	local function sameTeam(plr)
		local mine, theirs = player.Team, plr.Team
		if mine ~= nil and theirs ~= nil then return mine == theirs end
		return false
	end

	local function colorFor(plr, ratio)
		local mode = ESP.colorMode
		if mode == "Health" then
			return Color3.new(1 - ratio, ratio, 0.15)
		elseif mode == "Team color" then
			return plr.Team and plr.TeamColor.Color or WHITE
		elseif mode == "White" then
			return WHITE
		end
		return Library.Accent or WHITE
	end

	-- WorldToViewportPoint is in the same space as the Drawing library and as UserInputService:GetMouseLocation()
	local function project(cam, pos)
		local v = cam:WorldToViewportPoint(pos)
		if v.Z <= 0 or v.X ~= v.X or v.Y ~= v.Y or math.abs(v.X) > 1e5 or math.abs(v.Y) > 1e5 then return nil end
		return Vector2.new(v.X, v.Y)
	end

	local function partOf(ch, name)
		local p = ch:FindFirstChild(name)
		if p and p:IsA("BasePart") then return p end
		return nil
	end

	-- Text objects: every write is guarded, an executor that rejects one property must not abort the player
	local function setText(rec, text, pos, color)
		local d = rec.d
		trySet(d, "Text", text)
		trySet(d, "Position", pos)
		commit(rec, color)
	end

	------------------------------------------------------------ one player
	local function drawPlayer(plr, entry, cam, vp, camPos, mouse)
		local ch = plr.Character
		if not ch then return end
		local hum = ch:FindFirstChildOfClass("Humanoid")
		-- HumanoidRootPart first, then the usual fallbacks for rigs that do not have one
		local root = partOf(ch, "HumanoidRootPart") or ch.PrimaryPart or partOf(ch, "Torso") or partOf(ch, "UpperTorso")
			or partOf(ch, "Head")
		if not root then return end
		if hum and hum.Health <= 0 then return end
		if ESP.teamCheck and sameTeam(plr) then return end

		local rootPos = root.Position
		local dist = (rootPos - camPos).Magnitude
		if dist > ESP.maxDist then return end

		local ratio = hum and math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1) or 1
		local color = colorFor(plr, ratio)
		local isR6 = hum ~= nil and hum.RigType == Enum.HumanoidRigType.R6

		-- skeleton: needs no box
		if ESP.skeleton then
			local bones = isR6 and ESP_R6_BONES or ESP_R15_BONES
			for i, pair in ipairs(bones) do
				local pa, pb = partOf(ch, pair[1]), partOf(ch, pair[2])
				if pa and pb then
					local a, b = project(cam, pa.Position), project(cam, pb.Position)
					if a and b then drawLine(entry, "bone" .. i, a, b, color) end
				end
			end
		end

		local needBox = ESP.box or ESP.corner or ESP.tracer or ESP.name or ESP.distance or ESP.health
		if not needBox then return end

		local head = partOf(ch, "Head")
		local topY = head and (head.Position.Y + head.Size.Y * 0.5 + ESP_CONFIG.HeadPad) or (rootPos.Y + 2.8)
		local below
		if isR6 then
			below = ESP_CONFIG.R6Below
		elseif hum then
			below = hum.HipHeight + root.Size.Y * 0.5
		else
			below = ESP_CONFIG.R6Below
		end
		local top = project(cam, Vector3.new(rootPos.X, topY, rootPos.Z))
		local bottom = project(cam, Vector3.new(rootPos.X, rootPos.Y - below, rootPos.Z))
		if not top or not bottom then return end

		local h = bottom.Y - top.Y
		if h < 2 then return end
		local w = h * ESP_CONFIG.BoxAspect
		local cx = (top.X + bottom.X) * 0.5
		local x1, y1, x2, y2 = cx - w * 0.5, top.Y, cx + w * 0.5, bottom.Y

		if ESP.box then
			local rec = getObj(entry, "box", "Square", "shape")
			if rec then
				rec.d.Size = Vector2.new(w, h)
				rec.d.Position = Vector2.new(x1, y1)
				commit(rec, color)
			end
		end

		if ESP.corner then
			local lx, ly = w * ESP.cornerLen / 100, h * ESP.cornerLen / 100
			drawLine(entry, "c1", Vector2.new(x1, y1), Vector2.new(x1 + lx, y1), color)
			drawLine(entry, "c2", Vector2.new(x1, y1), Vector2.new(x1, y1 + ly), color)
			drawLine(entry, "c3", Vector2.new(x2, y1), Vector2.new(x2 - lx, y1), color)
			drawLine(entry, "c4", Vector2.new(x2, y1), Vector2.new(x2, y1 + ly), color)
			drawLine(entry, "c5", Vector2.new(x1, y2), Vector2.new(x1 + lx, y2), color)
			drawLine(entry, "c6", Vector2.new(x1, y2), Vector2.new(x1, y2 - ly), color)
			drawLine(entry, "c7", Vector2.new(x2, y2), Vector2.new(x2 - lx, y2), color)
			drawLine(entry, "c8", Vector2.new(x2, y2), Vector2.new(x2, y2 - ly), color)
		end

		if ESP.tracer then
			local origin
			if ESP.tracerOrigin == "Center" then
				origin = Vector2.new(vp.X * 0.5, vp.Y * 0.5)
			elseif ESP.tracerOrigin == "Mouse" then
				origin = mouse
			else
				origin = Vector2.new(vp.X * 0.5, vp.Y)
			end
			drawLine(entry, "tracer", origin, Vector2.new(cx, y2), color)
		end

		if ESP.health then
			local bw = ESP_CONFIG.HealthBarWidth
			local bx = x1 - ESP_CONFIG.HealthBarGap - bw
			local back = getObj(entry, "hpBack", "Square", "back")
			local fill = getObj(entry, "hpFill", "Square", "fill")
			if back and fill then
				back.d.Size = Vector2.new(bw + 2, h + 2)
				back.d.Position = Vector2.new(bx - 1, y1 - 1)
				commit(back, BLACK)
				local fh = h * ratio
				fill.d.Size = Vector2.new(bw, fh)
				fill.d.Position = Vector2.new(bx, y1 + (h - fh))
				commit(fill, Color3.new(1 - ratio, ratio, 0.15))
			end
		end

		if ESP.name then
			local rec = getObj(entry, "name", "Text", "text")
			if rec then
				setText(rec, ESP.nameSource == "Username" and plr.Name or plr.DisplayName,
					Vector2.new(cx, y1 - ESP_CONFIG.TextSize - 3), WHITE)
			end
		end

		if ESP.distance then
			local rec = getObj(entry, "dist", "Text", "text")
			if rec then
				setText(rec, string.format("[%d st]", math.floor(dist + 0.5)), Vector2.new(cx, y2 + 2), WHITE)
			end
		end
	end

	------------------------------------------------------------ frame step
	local function step()
		frameId += 1
		local cam = workspace.CurrentCamera
		if not (ESP.on and hasDrawing and cam) then
			if anyVisible then
				hideAll()
				anyVisible = false
			end
			return
		end
		anyVisible = true

		-- line thickness follows the slider, applied to every line / outline square including hidden ones
		if ESP.thickness ~= appliedThickness then
			appliedThickness = ESP.thickness
			for _, entry in pairs(entries) do
				for _, d in ipairs(entry.thick) do trySet(d, "Thickness", appliedThickness) end
			end
		end

		local vp = cam.ViewportSize
		local camPos = cam.CFrame.Position
		local mouse = UserInputService:GetMouseLocation()
		for _, plr in ipairs(Players:GetPlayers()) do
			if plr ~= player then
				local entry = entries[plr]
				if not entry then
					entry = newEntry()
					entries[plr] = entry
				end
				local ok, err = pcall(drawPlayer, plr, entry, cam, vp, camPos, mouse)
				if not ok then reportOnce("draw:" .. tostring(err), "ESP error: " .. tostring(err)) end
				finalize(entry)
			end
		end
	end

	win:_bind(RunService.RenderStepped, function()
		local ok, err = pcall(step)
		if not ok then reportOnce("step:" .. tostring(err), "ESP step error: " .. tostring(err)) end
	end)

	win:_onCleanup(function()
		ESP.on = false
		destroyAll()
	end)

	------------------------------------------------------------ cards
	local master
	master = self:AddToggle({
		Title = "ESP", Description = "Master switch for all ESP", Icon = "Eye", Flag = "esp_on",
		Keybind = o.Keybind,
		Callback = function(v)
			if v and not hasDrawing then
				ESP.on = false
				note("ESP unavailable", "executor has no Drawing library", "error")
				if master and master:Get() then master:Set(false) end
				return
			end
			ESP.on = v
		end,
	})
	self:AddToggle({
		Title = "Team check", Description = "Hide teammates (Player.Team)", Icon = "Users", Simple = true,
		Default = ESP.teamCheck, Flag = "esp_team", Callback = function(v) ESP.teamCheck = v end,
	})

	self:AddToggleDropdown({
		Title = "ESP shapes", Description = "What is drawn on players", Icon = "box", Side = o.Side,
		Toggles = {
			{ Title = "Box ESP", Description = "Upright 2D box", Default = ESP.box, Flag = "esp_box",
				Callback = function(v) ESP.box = v end },
			{ Title = "Corner box", Description = "Corners only", Default = ESP.corner, Flag = "esp_corner",
				Callback = function(v) ESP.corner = v end },
			{ Title = "Skeleton ESP", Description = "Bones, R15 and R6", Default = ESP.skeleton, Flag = "esp_skeleton",
				Callback = function(v) ESP.skeleton = v end },
			{ Title = "Tracer ESP", Description = "Line to the feet", Default = ESP.tracer, Flag = "esp_tracer",
				Callback = function(v) ESP.tracer = v end },
		},
		Dropdown = {
			Title = "Tracer origin", Description = "Where tracers start", Options = { "Bottom", "Center", "Mouse" },
			Default = ESP.tracerOrigin, Flag = "esp_tracer_origin", Callback = function(v) ESP.tracerOrigin = v end,
		},
	})

	self:AddToggleDropdown({
		Title = "ESP info", Description = "Text and bars", Icon = "Info",
		Toggles = {
			{ Title = "Name", Description = "Above the box", Default = ESP.name, Flag = "esp_name",
				Callback = function(v) ESP.name = v end },
			{ Title = "Distance", Description = "Below the box, in studs", Default = ESP.distance, Flag = "esp_distance",
				Callback = function(v) ESP.distance = v end },
			{ Title = "Health bar", Description = "Left of the box", Default = ESP.health, Flag = "esp_health",
				Callback = function(v) ESP.health = v end },
		},
		Dropdown = {
			Title = "Name source", Description = "Display name or username", Options = { "Display name", "Username" },
			Default = ESP.nameSource, Flag = "esp_name_source", Callback = function(v) ESP.nameSource = v end,
		},
	})

	self:AddDropdown({
		Title = "Color mode", Description = "Accent, white, team or health", Icon = "Palette",
		Options = { "Accent", "White", "Team color", "Health" }, Default = ESP.colorMode,
		Flag = "esp_color_mode", Callback = function(v) ESP.colorMode = v end,
	})
	self:AddSlider({
		Title = "Max distance", Description = "Players farther away are skipped", Icon = "World", Min = 100, Max = 5000,
		Increment = 100, Default = ESP.maxDist, Suffix = " st", Flag = "esp_max_dist",
		Callback = function(v) ESP.maxDist = v end,
	})
	self:AddSlider({
		Title = "Line thickness", Icon = "Sliders", Min = 1, Max = 4, Increment = 0.5, Default = ESP.thickness,
		Suffix = " px", Flag = "esp_thickness", Callback = function(v) ESP.thickness = v end,
	})
	self:AddSlider({
		Title = "Corner length", Description = "Corner box, percent of each side", Icon = "Move", Min = 10, Max = 50,
		Increment = 5, Default = ESP.cornerLen, Suffix = "%", Flag = "esp_corner_len",
		Callback = function(v) ESP.cornerLen = v end,
	})
	self:AddLabel({
		Title = "ESP notes", Icon = "Info",
		Text = "Drawn with the executor's Drawing library, like the FOV outline. Team check reads Player.Team only.",
	})

	return { State = ESP, Toggle = master }
end

----------------------------------------------------------------------
-- Group card: ONE card holding several switch / slider / dropdown rows (same rows as the Silent aim card).
-- spec: Title, Description, Icon, Side, Wide.  Returns { Switch, Slider, Dropdown, Finish } - call Finish() after the rows.
----------------------------------------------------------------------
local function makeGroupCard(tab, spec)
	local win = tab.Window
	local TOP = 52 -- first row, under the header and its divider
	local BOTTOM = 10
	local ROW = 42 -- switch row
	local SLIDER_ROW = 54
	local DD_ROW = 56 -- dropdown row, closed
	local card, item = makeCard(tab, 300, spec.Title, spec.Description, spec.Wide == true, nil, spec.Icon, CARD_DIV)
	item.side = spec.Side -- optional "left" or "right"
	item.key = item.key .. " " .. (spec.Keywords or "")

	local rows = {} -- { frame, h (closed height), extra (open dropdown list) }
	local function newRow(height, divider)
		local frame = new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, height), Parent = card })
		if divider then
			new("Frame", {
				Position = UDim2.new(0, 14, 1, -1), Size = UDim2.new(1, -28, 0, 1), BorderSizePixel = 0,
				BackgroundColor3 = T.Stroke, BackgroundTransparency = 0.65, Parent = frame,
			})
		end
		local row = { frame = frame, h = height, extra = 0 }
		rows[#rows + 1] = row
		return row
	end

	-- Positions the rows, sets the card's closed height and (while a list is open) its open height, then reflows the tab.
	local function relayout(animate)
		local y, closed = TOP, TOP
		for _, row in ipairs(rows) do
			local h = row.h + row.extra
			local pos, size = UDim2.fromOffset(0, y), UDim2.new(1, 0, 0, h)
			if animate then
				tween(row.frame, 0.28, { Position = pos, Size = size })
			else
				row.frame.Position, row.frame.Size = pos, size
			end
			y += h
			closed += row.h
		end
		item.height = closed + BOTTOM
		item.openH = (y > closed) and (y + BOTTOM) or nil
		tab:_reflow(animate)
	end

	local function rowText(parent, y, h, str, size, font, color, rightPad)
		return new("TextLabel", {
			BackgroundTransparency = 1, Position = UDim2.fromOffset(14, y), Size = UDim2.new(1, -(14 + rightPad), 0, h),
			Font = font, TextSize = size, TextColor3 = color, TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd, Text = str or "", Parent = parent,
		})
	end

	-- switch row; Keyed = true adds a keybind chip left of the switch (empty unless spec.Key is given)
	local function addSwitchRow(spec)
		local row = newRow(ROW, spec.Divider ~= false)
		local frame = row.frame
		local state = spec.Default == true
		local keyed = spec.Keyed == true
		local rightPad = keyed and (14 + 46 + 8 + 64 + 10) or (14 + 46 + 12)
		rowText(frame, 5, 16, spec.Title, 13, T.Font, T.Text, rightPad)
		rowText(frame, 22, 14, spec.Description, 11, T.Regular, T.Sub, rightPad)

		local track = new("TextButton", {
			Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -14, 0, 20),
			Size = UDim2.fromOffset(46, 24), BackgroundColor3 = T.Off, Parent = frame,
		})
		corner(track, 12)
		local knob = new("Frame", {
			AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 3, 0.5, 0), Size = UDim2.fromOffset(18, 18),
			BackgroundColor3 = T.Knob, Parent = track,
		})
		corner(knob, 9)
		local function render(animate)
			local d = animate and 0.22 or 0
			tween(track, d, { BackgroundColor3 = state and Library.Accent or T.Off })
			tween(knob, d, {
				Position = state and UDim2.new(0, 25, 0.5, 0) or UDim2.new(0, 3, 0.5, 0),
				BackgroundColor3 = state and T.KnobOn or T.Knob,
			}, Enum.EasingStyle.Back)
		end
		accentHook(function() render(false) end)

		-- mode: nil = full, "silent" = no callback, "config" = callback without sound
		local function set(v, mode)
			state = v and true or false
			render(true)
			if spec.Flag then Library.Flags[spec.Flag] = state end
			if mode == "silent" then return end
			if mode ~= "config" then Library:PlaySound(state and "On" or "Off") end
			if spec.Callback then task.spawn(spec.Callback, state) end
		end
		track.MouseButton1Click:Connect(function() set(not state) end)

		local keyApi
		if keyed then
			keyApi = makeKeyChip(win, frame, UDim2.new(1, -(14 + 46 + 8), 0, 20), Vector2.new(1, 0.5), spec.Key, nil)
			table.insert(win._binds, { key = keyApi, fire = function() set(not state) end })
		end

		if spec.Flag then
			Library.Flags[spec.Flag] = state
			registerFlag(spec.Flag, { get = function() return state end, set = function(v) set(v == true, "config") end })
			if keyApi then
				registerFlag(spec.Flag .. "::key", {
					get = function() local k = keyApi.Get() return k and k.Name or false end,
					set = function(v)
						if type(v) == "string" then
							local ok, kc = pcall(function() return Enum.KeyCode[v] end)
							if ok then keyApi.Set(kc, true) end
						else
							keyApi.Set(nil, true)
						end
					end,
				})
			end
		end
		return { Set = function(_, v) set(v) end, Get = function() return state end }
	end

	local function addSliderRow(spec)
		local row = newRow(SLIDER_ROW, spec.Divider ~= false)
		local frame = row.frame
		local min, max, inc = spec.Min, spec.Max, spec.Increment or 1
		local value = math.clamp(spec.Default or min, min, max)
		rowText(frame, 5, 16, spec.Title, 13, T.Font, T.Text, 14 + 90)
		local valueLabel = new("TextLabel", {
			BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -14, 0, 5),
			Size = UDim2.fromOffset(90, 16), Font = T.Bold, TextSize = 13, TextColor3 = T.Text,
			TextXAlignment = Enum.TextXAlignment.Right, Parent = frame,
		})
		local track = new("Frame", {
			Position = UDim2.new(0, 14, 0, 36), Size = UDim2.new(1, -28, 0, 6), BackgroundColor3 = T.Off, Parent = frame,
		})
		corner(track, 3)
		local fill = new("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Library.Accent, Parent = track })
		corner(fill, 3)
		local knob = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(1, 0.5), Size = UDim2.fromOffset(14, 14),
			BackgroundColor3 = T.Knob, Parent = fill,
		})
		corner(knob, 7)
		accentHook(function(c) fill.BackgroundColor3 = c end)

		local function render(animate)
			local a = (max == min) and 0 or (value - min) / (max - min)
			tween(fill, animate and 0.08 or 0, { Size = UDim2.fromScale(a, 1) }, Enum.EasingStyle.Linear)
			valueLabel.Text = string.format("%d", value) .. (spec.Suffix or "")
		end
		local function set(v, mode)
			v = math.clamp(v, min, max)
			v = min + math.floor((v - min) / inc + 0.5) * inc
			v = math.clamp(v, min, max)
			if v == value then return end
			value = v
			render(true)
			if spec.Flag then Library.Flags[spec.Flag] = value end
			if mode ~= "silent" and spec.Callback then task.spawn(spec.Callback, value) end
		end
		render(false)

		local hit = new("TextButton", {
			Text = "", BackgroundTransparency = 1, Position = UDim2.fromOffset(8, 24), Size = UDim2.new(1, -16, 0, 26),
			Parent = frame,
		})
		local dragging = false
		local function fromX(x)
			local a = math.clamp((x - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
			set(min + (max - min) * a)
		end
		hit.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				tween(knob, 0.15, { Size = UDim2.fromOffset(18, 18) })
				fromX(input.Position.X)
			end
		end)
		win:_bind(UserInputService.InputChanged, function(input)
			if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
				fromX(input.Position.X)
			end
		end)
		win:_bind(UserInputService.InputEnded, function(input)
			if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
				dragging = false
				tween(knob, 0.15, { Size = UDim2.fromOffset(14, 14) })
			end
		end)

		if spec.Flag then
			Library.Flags[spec.Flag] = value
			registerFlag(spec.Flag, { get = function() return value end, set = function(v) if type(v) == "number" then set(v) end end })
		end
		return { Set = function(_, v) set(v) end, Get = function() return value end }
	end

	-- Only one list is open at a time; opening a row grows it and pushes the rows below it down.
	local openDD
	local function addDropdownRow(spec)
		local row = newRow(DD_ROW, spec.Divider ~= false)
		local frame = row.frame
		local options = spec.Options
		local value = spec.Default
		local open = false
		local dd = {}

		rowText(frame, 3, 16, spec.Title, 13, T.Font, T.Text, 14)
		local box = new("TextButton", {
			Text = "", AutoButtonColor = false, Position = UDim2.fromOffset(14, 22), Size = UDim2.new(1, -28, 0, 28),
			BackgroundColor3 = T.Chip, Parent = frame,
		})
		corner(box, 9)
		stroke(box, T.Stroke, 1, 0.5)
		local valueLabel = new("TextLabel", {
			BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -40, 1, 0),
			Font = T.Font, TextSize = 12, TextColor3 = T.Text, TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd, Parent = box,
		})
		local arrow = drawIcon("Chevron", 16, T.Sub, false, {
			AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -8, 0.5, 0), Parent = box,
		})
		local list = new("ScrollingFrame", {
			Position = UDim2.fromOffset(14, 54), Size = UDim2.new(1, -28, 0, 0), BackgroundTransparency = 1,
			BorderSizePixel = 0, ScrollBarThickness = 0, CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y, Parent = frame,
		})
		new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder, Parent = list })

		local buttons = {}
		local function listHeight() return math.min(#options, 5) * 28 end
		local function refreshVisual()
			valueLabel.Text = value ~= nil and tostring(value) or "Select..."
			for name, b in pairs(buttons) do
				b.TextColor3 = (name == tostring(value)) and Library.Accent or T.Sub
			end
		end
		local function setOpen(v)
			if open == v then return end
			if v and openDD and openDD ~= dd then openDD.close() end
			open = v
			if v then openDD = dd elseif openDD == dd then openDD = nil end
			row.extra = v and (listHeight() + 4) or 0
			card.ZIndex = openDD and 10 or 1
			relayout(true)
			tween(list, 0.28, { Size = UDim2.new(1, -28, 0, v and listHeight() or 0) })
			tween(arrow.Frame, 0.25, { Rotation = v and 180 or 0 })
		end
		dd.close = function() setOpen(false) end

		local function set(v, mode)
			value = v
			refreshVisual()
			if spec.Flag then Library.Flags[spec.Flag] = value end
			if mode ~= "silent" then
				if mode ~= "config" then Library:PlaySound("Click") end
				if spec.Callback then task.spawn(spec.Callback, value) end
			end
		end
		for i, name in ipairs(options) do
			local b = new("TextButton", {
				Text = tostring(name), Font = T.Font, TextSize = 12, TextColor3 = T.Sub, AutoButtonColor = false,
				TextXAlignment = Enum.TextXAlignment.Left, BackgroundColor3 = T.CardHover, BackgroundTransparency = 1,
				Size = UDim2.new(1, -4, 0, 26), LayoutOrder = i, Parent = list,
			})
			corner(b, 7)
			padding(b, 10, 0, 0, 0)
			b.MouseEnter:Connect(function() tween(b, 0.15, { BackgroundTransparency = 0.4 }) end)
			b.MouseLeave:Connect(function() tween(b, 0.15, { BackgroundTransparency = 1 }) end)
			b.MouseButton1Click:Connect(function()
				set(name)
				setOpen(false)
			end)
			buttons[tostring(name)] = b
		end
		accentHook(function() refreshVisual() end)
		refreshVisual()
		box.MouseButton1Click:Connect(function()
			Library:PlaySound("Click")
			setOpen(not open)
		end)

		if spec.Flag then
			Library.Flags[spec.Flag] = value
			registerFlag(spec.Flag, {
				get = function() return value end,
				set = function(v)
					for _, n in ipairs(options) do
						if tostring(n) == tostring(v) then set(n, "config") return end
					end
				end,
			})
		end
		return { Set = function(_, v) set(v) end, Get = function() return value end }
	end


	return {
		Switch = addSwitchRow, Slider = addSliderRow, Dropdown = addDropdownRow,
		Finish = function() relayout(false) end,
	}
end

----------------------------------------------------------------------
-- PART A: Player cards (Fly rewritten, God mode layered)
--
-- Fly (old problem: velocity written by hand every frame while PlatformStand froze the avatar, so it never turned or
-- tilted and felt stuck). Now: BodyVelocity + BodyGyro, smooth acceleration, avatar faces the camera and leans into
-- the move direction. Fly pose "Admin" = PlatformStand + lean (classic admin fly), "Upright" = normal animated avatar.
-- Keyboard (W A S D, Space up, Left Shift down) and touch / gamepad (Humanoid.MoveDirection) both work.
--
-- God mode layers (each is its own switch):
--   God mode      : velocity desync spike. The spike is set after physics (Heartbeat) and removed before the next
--                   physics step (RenderStepped), so the server receives it but you never simulate it. It no longer
--                   spawns a thread per frame and no longer fights Fly over the root velocity.
--   Lock health   : CLIENT side only. Keeps your local Health at max. Helps only when the game checks health locally.
--   Anti-ragdoll  : disables the FallingDown and Ragdoll humanoid states locally.
--   Damage log    : pop-up with the HP lost and, when the game sets the standard "creator" tag, who did it.
--
-- UNVERIFIED: whether any layer stops knife or rifle damage depends on how that game applies damage. If damage is a
-- server script changing server Health from a server-side hit check, only the desync spike can help, and only if the
-- server's hit check reads your replicated position/velocity. Use Damage log to see what actually hits you.
----------------------------------------------------------------------
local PLAYER_CONFIG = {
	WalkSpeed = 32,
	JumpPower = 100,
	FlySpeed = 60,
	Gravity = 100,
	CameraFov = 90,
	VoidMargin = 60,
	GodSpike = 2 ^ 16,                -- velocity component of the desync spike
	FlyTiltForward = math.rad(55),    -- UNCALIBRATED taste values for the Admin fly pose
	FlyTiltSide = math.rad(25),
	FlyAccel = 9,                     -- higher = snappier start and stop
	DamageLogEvery = 0.4,             -- seconds between damage pop-ups
}

function Tab:AddPlayerCards(o)
	o = o or {}
	local win = self.Window
	local player = Players.LocalPlayer

	local P = {
		god = false, healthLock = false, antiRagdoll = false, damageLog = false,
		antiVoid = false, afk = false,
		walk = false, jump = false, infJump = false, bhop = false,
		fly = false, noclip = false, clickTp = false,
		grav = false, fov = false, zoom = false,
		walkSpeed = PLAYER_CONFIG.WalkSpeed, jumpPower = PLAYER_CONFIG.JumpPower, flySpeed = PLAYER_CONFIG.FlySpeed,
		flyPose = "Admin",
		gravity = PLAYER_CONFIG.Gravity, cameraFov = PLAYER_CONFIG.CameraFov,
	}
	Library.PlayerTools = P

	local function humanoid()
		local ch = player.Character
		return ch and ch:FindFirstChildOfClass("Humanoid") or nil
	end

	local function rootPart()
		local ch = player.Character
		if not ch then return nil end
		local r = ch:FindFirstChild("HumanoidRootPart")
		if r and r:IsA("BasePart") then return r end
		return nil
	end

	local function typing()
		return UserInputService:GetFocusedTextBox() ~= nil
	end

	------------------------------------------------------------ God mode: velocity desync spike
	local godSpiked, godSaved, godRoot = false, nil, nil
	local function godSpikeStart()
		if godSpiked then return end
		local root = rootPart()
		if not root then return end
		godRoot = root
		godSaved = root.AssemblyLinearVelocity
		root.AssemblyLinearVelocity = Vector3.new(1, 1, 1) * PLAYER_CONFIG.GodSpike
		godSpiked = true
	end
	local function godSpikeEnd()
		if not godSpiked then return end
		godSpiked = false
		local root, saved = godRoot, godSaved
		godRoot, godSaved = nil, nil
		if root and root.Parent and saved then root.AssemblyLinearVelocity = saved end
	end

	------------------------------------------------------------ Lock health + damage log
	local lastHum, lastHealth, lastLogAt = nil, nil, 0
	local function damageSource(hum)
		local tag = hum:FindFirstChild("creator")
		if tag and tag:IsA("ObjectValue") and typeof(tag.Value) == "Instance" then return tag.Value.Name end
		return nil
	end
	local function healthStep()
		local hum = humanoid()
		if not hum then
			lastHum, lastHealth = nil, nil
			return
		end
		if hum ~= lastHum then lastHum, lastHealth = hum, hum.Health end
		local h = hum.Health
		if P.damageLog and lastHealth and h < lastHealth - 0.01 and os.clock() - lastLogAt >= PLAYER_CONFIG.DamageLogEvery then
			lastLogAt = os.clock()
			local src = damageSource(hum)
			Library:Notify({
				Title = h <= 0 and "You died" or "Damage taken",
				Content = string.format("-%d HP%s%s", math.floor(lastHealth - h + 0.5), src and (" from " .. src) or "",
					P.healthLock and " (approximate while Lock health is on)" or ""),
				Type = h <= 0 and "error" or "warning", Force = true, Duration = 3,
			})
		end
		lastHealth = h
		if P.healthLock and h > 0 and h < hum.MaxHealth then
			hum.Health = hum.MaxHealth
			lastHealth = hum.MaxHealth
		end
	end

	------------------------------------------------------------ Anti-ragdoll
	local RAG_STATES = { Enum.HumanoidStateType.FallingDown, Enum.HumanoidStateType.Ragdoll }
	local ragHum
	local function setRagStates(hum, enabled)
		for _, s in ipairs(RAG_STATES) do pcall(hum.SetStateEnabled, hum, s, enabled) end
	end
	local function ragdollStep()
		local hum = humanoid()
		if hum and hum ~= ragHum then
			ragHum = hum
			setRagStates(hum, false)
		end
	end
	local function restoreRagdoll()
		if ragHum and ragHum.Parent then setRagStates(ragHum, true) end
		ragHum = nil
	end

	------------------------------------------------------------ Walk speed / Jump power (originals restored on off)
	local origSpeed = setmetatable({}, { __mode = "k" })
	local origJump = setmetatable({}, { __mode = "k" })
	local origJumpUse = setmetatable({}, { __mode = "k" })

	local function applyMovement()
		local hum = humanoid()
		if not hum then return end
		if P.walk then
			if origSpeed[hum] == nil then origSpeed[hum] = hum.WalkSpeed end
			if hum.WalkSpeed ~= P.walkSpeed then hum.WalkSpeed = P.walkSpeed end
		end
		if P.jump then
			if origJump[hum] == nil then
				origJump[hum] = hum.JumpPower
				origJumpUse[hum] = hum.UseJumpPower
			end
			if not hum.UseJumpPower then hum.UseJumpPower = true end
			if hum.JumpPower ~= P.jumpPower then hum.JumpPower = P.jumpPower end
		end
		if P.bhop and not typing() and UserInputService:IsKeyDown(Enum.KeyCode.Space)
			and hum.FloorMaterial ~= Enum.Material.Air then
			hum.Jump = true
		end
	end

	local function restoreWalk()
		local hum = humanoid()
		if hum and origSpeed[hum] ~= nil then
			hum.WalkSpeed = origSpeed[hum]
			origSpeed[hum] = nil
		end
	end

	local function restoreJump()
		local hum = humanoid()
		if hum and origJump[hum] ~= nil then
			hum.JumpPower = origJump[hum]
			hum.UseJumpPower = origJumpUse[hum] == true
			origJump[hum], origJumpUse[hum] = nil, nil
		end
	end

	------------------------------------------------------------ Noclip
	local noclipParts = setmetatable({}, { __mode = "k" }) -- part -> CanCollide it had before
	local function noclipStep()
		local ch = player.Character
		if not ch then return end
		for _, part in ipairs(ch:GetDescendants()) do
			if part:IsA("BasePart") and part.CanCollide then
				if noclipParts[part] == nil then noclipParts[part] = true end
				part.CanCollide = false
			end
		end
	end
	local function restoreNoclip()
		for part, was in pairs(noclipParts) do
			if part.Parent then part.CanCollide = was end
			noclipParts[part] = nil
		end
	end

	------------------------------------------------------------ Fly (BodyVelocity + BodyGyro)
	local flyVel, flyGyro, flyHum, flyAutoRotate
	local flyCur = Vector3.zero

	local function stopFly()
		if flyVel then flyVel:Destroy() end
		if flyGyro then flyGyro:Destroy() end
		flyVel, flyGyro = nil, nil
		if flyHum and flyHum.Parent then
			flyHum.PlatformStand = false
			if flyAutoRotate ~= nil then flyHum.AutoRotate = flyAutoRotate end
		end
		flyHum, flyAutoRotate, flyCur = nil, nil, Vector3.zero
	end

	local function startFly(root, hum)
		stopFly()
		flyHum = hum
		flyAutoRotate = hum.AutoRotate
		flyVel = new("BodyVelocity", {
			Name = "xxxcom_fly_vel", MaxForce = Vector3.new(9e9, 9e9, 9e9), Velocity = Vector3.zero, Parent = root,
		})
		flyGyro = new("BodyGyro", {
			Name = "xxxcom_fly_gyro", MaxTorque = Vector3.new(9e9, 9e9, 9e9), P = 30000, D = 1000,
			CFrame = root.CFrame, Parent = root,
		})
	end

	local function flyStep(dt)
		local cam = workspace.CurrentCamera
		local root, hum = rootPart(), humanoid()
		if not cam or not root or not hum or hum.Health <= 0 then return end
		-- (re)create when the character changed or the game removed our objects
		if flyHum ~= hum or not flyVel or flyVel.Parent ~= root or not flyGyro or flyGyro.Parent ~= root then
			startFly(root, hum)
		end
		local admin = P.flyPose == "Admin"
		if hum.PlatformStand ~= admin then hum.PlatformStand = admin end
		if hum.AutoRotate then hum.AutoRotate = false end

		local cf = cam.CFrame
		local look, right = cf.LookVector, cf.RightVector
		local flatLook = Vector3.new(look.X, 0, look.Z)
		flatLook = flatLook.Magnitude > 0.001 and flatLook.Unit or Vector3.new(0, 0, -1)
		local flatRight = Vector3.new(right.X, 0, right.Z)
		flatRight = flatRight.Magnitude > 0.001 and flatRight.Unit or Vector3.new(1, 0, 0)

		local dir = Vector3.zero
		if not typing() then
			if UserInputService:IsKeyDown(Enum.KeyCode.W) then dir += look end
			if UserInputService:IsKeyDown(Enum.KeyCode.S) then dir -= look end
			if UserInputService:IsKeyDown(Enum.KeyCode.D) then dir += right end
			if UserInputService:IsKeyDown(Enum.KeyCode.A) then dir -= right end
			if UserInputService:IsKeyDown(Enum.KeyCode.Space) then dir += Vector3.yAxis end
			if UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) then dir -= Vector3.yAxis end
		end
		if dir.Magnitude < 0.01 then
			-- touch / gamepad: the game's own move input, turned into camera-relative flight
			local md = hum.MoveDirection
			if md.Magnitude > 0.01 then
				dir = look * md:Dot(flatLook) + right * md:Dot(flatRight)
			end
		end

		local target = dir.Magnitude > 0.01 and dir.Unit * P.flySpeed or Vector3.zero
		flyCur = flyCur:Lerp(target, 1 - math.exp(-dt * PLAYER_CONFIG.FlyAccel))
		flyVel.Velocity = flyCur

		local pos = root.Position
		local base = CFrame.lookAt(pos, pos + flatLook)
		if admin then
			local spd = math.max(P.flySpeed, 1)
			local fwd = math.clamp(flyCur:Dot(flatLook) / spd, -1, 1)
			local side = math.clamp(flyCur:Dot(flatRight) / spd, -1, 1)
			flyGyro.CFrame = base * CFrame.Angles(-fwd * PLAYER_CONFIG.FlyTiltForward, 0, -side * PLAYER_CONFIG.FlyTiltSide)
		else
			flyGyro.CFrame = base
		end
	end

	------------------------------------------------------------ Anti-void
	local lastSafe -- CFrame where the character last stood on something
	local function antiVoidStep()
		local root, hum = rootPart(), humanoid()
		if not root or not hum then return end
		if hum.FloorMaterial ~= Enum.Material.Air and root.Position.Y > workspace.FallenPartsDestroyHeight + PLAYER_CONFIG.VoidMargin then
			lastSafe = root.CFrame
		end
		if lastSafe and root.Position.Y < workspace.FallenPartsDestroyHeight + PLAYER_CONFIG.VoidMargin then
			root.AssemblyLinearVelocity = Vector3.zero
			root.CFrame = lastSafe + Vector3.new(0, 3, 0)
		end
	end

	------------------------------------------------------------ Gravity / Camera FOV / zoom (originals restored)
	local origGravity, origFov, origZoom
	local function applyWorld()
		if P.grav then
			if origGravity == nil then origGravity = workspace.Gravity end
			if workspace.Gravity ~= P.gravity then workspace.Gravity = P.gravity end
		end
		if P.fov then
			local cam = workspace.CurrentCamera
			if cam then
				if origFov == nil then origFov = cam.FieldOfView end
				if cam.FieldOfView ~= P.cameraFov then cam.FieldOfView = P.cameraFov end
			end
		end
		if P.zoom then
			if origZoom == nil then origZoom = player.CameraMaxZoomDistance end
			if player.CameraMaxZoomDistance < 100000 then player.CameraMaxZoomDistance = 100000 end
		end
	end
	local function restoreGravity()
		if origGravity ~= nil then workspace.Gravity = origGravity end
		origGravity = nil
	end
	local function restoreFov()
		local cam = workspace.CurrentCamera
		if origFov ~= nil and cam then cam.FieldOfView = origFov end
		origFov = nil
	end
	local function restoreZoom()
		if origZoom ~= nil then player.CameraMaxZoomDistance = origZoom end
		origZoom = nil
	end

	------------------------------------------------------------ connections
	win:_bind(RunService.Heartbeat, function(dt)
		if P.god then godSpikeStart() end
		if P.walk or P.jump or P.bhop then pcall(applyMovement) end
		if P.fly then pcall(flyStep, dt) end
		if P.antiVoid then pcall(antiVoidStep) end
		if P.antiRagdoll then pcall(ragdollStep) end
		if P.healthLock or P.damageLog then pcall(healthStep) end
	end)
	win:_bind(RunService.RenderStepped, function()
		godSpikeEnd() -- always runs, so the spike can never stay on after God mode is switched off
		if P.grav or P.fov or P.zoom then pcall(applyWorld) end
	end)
	win:_bind(RunService.Stepped, function()
		if P.noclip then pcall(noclipStep) end
	end)
	win:_bind(UserInputService.JumpRequest, function()
		if not P.infJump then return end
		local hum = humanoid()
		if hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
	end)
	win:_bind(UserInputService.InputBegan, function(input, processed)
		if processed or not P.clickTp then return end
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
		if not UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then return end
		pcall(function()
			local root = rootPart()
			local hit = player:GetMouse().Hit
			if root and hit then root.CFrame = CFrame.new(hit.Position + Vector3.new(0, 3, 0)) end
		end)
	end)
	win:_bind(player.Idled, function()
		if not P.afk then return end
		local ok, vu = pcall(function() return game:GetService("VirtualUser") end)
		if ok and vu then
			pcall(function()
				vu:CaptureController()
				vu:ClickButton2(Vector2.zero)
			end)
		end
	end)
	-- a new character starts clean
	win:_bind(player.CharacterAdded, function()
		pcall(stopFly)
		lastSafe = nil
		ragHum, godSpiked, godRoot, godSaved = nil, false, nil, nil
		table.clear(noclipParts)
	end)

	win:_onCleanup(function()
		P.god, P.healthLock, P.antiRagdoll, P.damageLog = false, false, false, false
		P.antiVoid, P.afk, P.walk, P.jump, P.infJump, P.bhop = false, false, false, false, false, false
		P.fly, P.noclip, P.clickTp, P.grav, P.fov, P.zoom = false, false, false, false, false, false
		pcall(godSpikeEnd)
		pcall(restoreRagdoll)
		pcall(restoreWalk)
		pcall(restoreJump)
		pcall(restoreNoclip)
		pcall(stopFly)
		pcall(restoreGravity)
		pcall(restoreFov)
		pcall(restoreZoom)
	end)

	------------------------------------------------------------ cards
	local prot = makeGroupCard(self, {
		Title = "Protection", Description = "Stay alive and connected", Icon = "shield", Side = "left",
		Keywords = "god mode invincible health lock ragdoll damage log anti void afk idle",
	})
	prot.Switch({
		Title = "God mode", Description = "Velocity desync every frame", Keyed = true, Key = o.GodKey,
		Flag = "player_god", Callback = function(v) P.god = v end,
	})
	prot.Switch({
		Title = "Lock health", Description = "Client side: keeps local HP full",
		Flag = "player_healthlock", Callback = function(v) P.healthLock = v end,
	})
	prot.Switch({
		Title = "Anti-ragdoll", Description = "Blocks fall-down and ragdoll states",
		Flag = "player_antiragdoll", Callback = function(v)
			P.antiRagdoll = v
			if not v then pcall(restoreRagdoll) end
		end,
	})
	prot.Switch({
		Title = "Damage log", Description = "Pop-up with HP lost and source",
		Flag = "player_damagelog", Callback = function(v)
			P.damageLog = v
			lastHealth = nil
		end,
	})
	prot.Switch({
		Title = "Anti-void", Description = "Back to safe ground when you fall out", Flag = "player_antivoid",
		Callback = function(v)
			P.antiVoid = v
			lastSafe = nil
		end,
	})
	prot.Switch({
		Title = "Anti-AFK", Description = "Stops the idle kick", Divider = false, Flag = "player_afk",
		Callback = function(v) P.afk = v end,
	})
	prot.Finish()

	local move = makeGroupCard(self, {
		Title = "Movement", Description = "Speed and jumping", Icon = "footprints", Side = "right",
		Keywords = "walk speed walkspeed jump power infinite bunny hop bhop",
	})
	move.Switch({
		Title = "Walk speed", Description = "Keeps WalkSpeed at the value below", Keyed = true,
		Flag = "player_ws_on", Callback = function(v)
			P.walk = v
			if not v then pcall(restoreWalk) end
		end,
	})
	move.Slider({
		Title = "Walk speed value", Min = 16, Max = 250, Increment = 1, Default = P.walkSpeed,
		Flag = "player_ws", Callback = function(v) P.walkSpeed = v end,
	})
	move.Switch({
		Title = "Jump power", Description = "Keeps JumpPower at the value below",
		Flag = "player_jp_on", Callback = function(v)
			P.jump = v
			if not v then pcall(restoreJump) end
		end,
	})
	move.Slider({
		Title = "Jump power value", Min = 50, Max = 400, Increment = 5, Default = P.jumpPower,
		Flag = "player_jp", Callback = function(v) P.jumpPower = v end,
	})
	move.Switch({
		Title = "Infinite jump", Description = "Jump again in mid-air", Flag = "player_infjump",
		Callback = function(v) P.infJump = v end,
	})
	move.Switch({
		Title = "Bunny hop", Description = "Hold Space to keep jumping", Divider = false, Flag = "player_bhop",
		Callback = function(v) P.bhop = v end,
	})
	move.Finish()

	local flight = makeGroupCard(self, {
		Title = "Flight", Description = "Fly, walk through walls, teleport", Icon = "plane", Side = "left",
		Keywords = "fly noclip click teleport tp admin",
	})
	flight.Switch({
		Title = "Fly", Description = "W A S D, Space up, Left Shift down", Keyed = true,
		Flag = "player_fly", Callback = function(v)
			P.fly = v
			if not v then pcall(stopFly) end
		end,
	})
	flight.Slider({
		Title = "Fly speed", Min = 10, Max = 300, Increment = 5, Default = P.flySpeed, Suffix = " st/s",
		Flag = "player_fly_speed", Callback = function(v) P.flySpeed = v end,
	})
	flight.Dropdown({
		Title = "Fly pose", Options = { "Admin", "Upright" }, Default = P.flyPose,
		Flag = "player_fly_pose", Callback = function(v) P.flyPose = v end,
	})
	flight.Switch({
		Title = "Noclip", Description = "Walk through walls", Keyed = true,
		Flag = "player_noclip", Callback = function(v)
			P.noclip = v
			if not v then pcall(restoreNoclip) end
		end,
	})
	flight.Switch({
		Title = "Click teleport", Description = "Hold Ctrl and click to teleport", Divider = false,
		Flag = "player_clicktp", Callback = function(v) P.clickTp = v end,
	})
	flight.Finish()

	local world = makeGroupCard(self, {
		Title = "Camera & physics", Description = "Gravity, field of view, zoom", Icon = "camera", Side = "right",
		Keywords = "gravity fov field of view zoom camera",
	})
	world.Switch({
		Title = "Gravity", Description = "Overrides workspace gravity",
		Flag = "player_grav_on", Callback = function(v)
			P.grav = v
			if not v then pcall(restoreGravity) end
		end,
	})
	world.Slider({
		Title = "Gravity value", Min = 10, Max = 300, Increment = 5, Default = P.gravity,
		Flag = "player_grav", Callback = function(v) P.gravity = v end,
	})
	world.Switch({
		Title = "Camera FOV", Description = "Overrides the field of view",
		Flag = "player_fov_on", Callback = function(v)
			P.fov = v
			if not v then pcall(restoreFov) end
		end,
	})
	world.Slider({
		Title = "Camera FOV value", Min = 30, Max = 120, Increment = 1, Default = P.cameraFov, Suffix = "°",
		Flag = "player_fov", Callback = function(v) P.cameraFov = v end,
	})
	world.Switch({
		Title = "Unlock zoom", Description = "Zoom the camera out without a limit", Divider = false,
		Flag = "player_zoom", Callback = function(v)
			P.zoom = v
			if not v then pcall(restoreZoom) end
		end,
	})
	world.Finish()

	self:AddButton({
		Title = "Reset character", Description = "Kills the character so it respawns", Icon = "refresh-cw", Side = "left",
		Callback = function()
			local hum = humanoid()
			if hum then hum.Health = 0 end
		end,
	})
	self:AddButton({
		Title = "Rejoin server", Description = "Teleports back into this same server", Icon = "log-in", Side = "right",
		Callback = function()
			local ok, err = pcall(function()
				game:GetService("TeleportService"):TeleportToPlaceInstance(game.PlaceId, game.JobId, player)
			end)
			if not ok then Library:Notify({ Title = "Rejoin failed", Content = tostring(err), Type = "error", Force = true }) end
		end,
	})
	self:AddLabel({
		Title = "Player notes", Icon = "Info",
		Text = "God mode is a desync trick and may not stop damage the server applies directly. Turn on Damage log to see what hits you. Lock health only changes your local health bar.",
	})

	return { State = P }
end

----------------------------------------------------------------------
-- PART B: World cards
--   Avatar changer : type a username (or a numeric user ID), Preview shows the avatar and names, Apply wears that look
--                    on YOUR character only (rebuilt by hand, nobody else sees it; ApplyDescription is blocked on the client).
--                    Copies accessories (hats, hair, layered clothing), classic clothing (shirt, pants, t-shirt), the
--                    face and the body colours. Body shape, scale and animations stay yours (E.COPY_BODY = true
--                    switches the full body morph back on; E.COPY_FACE / E.COPY_COLORS switch those two off).
--                    A report (accessories kept, clothing) shows after Apply.
--                    The look stays after death and respawn until Restore is pressed.
--   Lighting       : Fullbright, No fog, No shadows, Time lock (+ hour). Originals are restored when a switch goes off.
--   Teleport       : player dropdown (auto refreshing), Teleport to player, Spectate.
--   Performance    : FPS cap (needs setfpscap), Low graphics (quality level 1).
--
-- Flags: world_avatar_user, world_fullbright, world_nofog, world_noshadows, world_time_on,
-- world_time, world_fps_on, world_fps, world_lowgfx.
-- UNVERIFIED: Players:CreateHumanoidModelFromDescription / GetHumanoidDescriptionFromUserId / GetCharacterAppearanceAsync /
-- GetCharacterAppearanceInfoAsync / game:GetObjects availability, writing MeshPart.MeshId (falls back to ApplyMesh).
-- Not copied: emotes, tools, dynamic head facial animation clips, and the head shape when the head part types differ.
-- Restore returns what the character wore when you first applied (snapshot taken before the first change).
-- UNCALIBRATED: Restore of FPS cap uses getfpscap when the executor has it, otherwise 60.
----------------------------------------------------------------------
function Tab:AddWorldCards(o)
	o = o or {}
	local tab = self
	local win = self.Window
	local player = Players.LocalPlayer
	local Lighting = game:GetService("Lighting")
	local UserService
	pcall(function() UserService = game:GetService("UserService") end)

	local function note(title, content, ntype)
		Library:Notify({ Title = title, Content = content, Type = ntype or "info", Force = true })
	end
	local function humanoid()
		local ch = player.Character
		return ch and ch:FindFirstChildOfClass("Humanoid") or nil
	end
	local function rootPart()
		local ch = player.Character
		local r = ch and ch:FindFirstChild("HumanoidRootPart")
		if r and r:IsA("BasePart") then return r end
		return nil
	end

	------------------------------------------------------------ avatar changer
	local AV = { userId = nil, userName = nil, display = nil, snapshot = nil, look = nil, applied = false,
		busy = false, token = 0, scaleTouched = false, last = nil }

	local card = makeCard(self, 192, "Avatar changer", "Only you see it", true, nil, "User", CARD_DIV)
	local item = tab._items[#tab._items]
	item.key = item.key .. " avatar skin morph copy look username preview"

	local thumb = new("ImageLabel", {
		Position = UDim2.fromOffset(14, 58), Size = UDim2.fromOffset(92, 92), BackgroundColor3 = T.Chip,
		Image = "", ScaleType = Enum.ScaleType.Crop, BorderSizePixel = 0, Parent = card,
	})
	corner(thumb, 12)
	stroke(thumb, T.Stroke, 1, 0.5)

	local boxFrame = new("Frame", {
		Position = UDim2.fromOffset(118, 58), Size = UDim2.new(1, -132, 0, 30), BackgroundColor3 = T.Chip, Parent = card,
	})
	corner(boxFrame, 9)
	local boxStroke = stroke(boxFrame, T.Stroke, 1, 0.5)
	local box = new("TextBox", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -20, 1, 0),
		Font = T.Font, TextSize = 12, TextColor3 = T.Text, PlaceholderText = "Username or ID",
		PlaceholderColor3 = T.Sub, TextXAlignment = Enum.TextXAlignment.Left, ClearTextOnFocus = false, Text = "",
		Parent = boxFrame,
	})
	box.Focused:Connect(function() tween(boxStroke, 0.2, { Transparency = 0.05 }) end)

	local nameLabel = regHeading(new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(118, 94), Size = UDim2.new(1, -132, 0, 18),
		Font = T.Display, TextSize = 15, TextColor3 = T.Text, TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, Text = "", Parent = card,
	}))
	local infoLabel = new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(118, 113), Size = UDim2.new(1, -132, 0, 14),
		Font = T.Regular, TextSize = 11, TextColor3 = T.Sub, TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, Text = "", Parent = card,
	})
	local statusLabel = new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(118, 129), Size = UDim2.new(1, -132, 0, 14),
		Font = T.Font, TextSize = 11, TextColor3 = T.Sub, TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, Text = "", Parent = card,
	})
	local function setStatus(text, color)
		statusLabel.Text = text
		statusLabel.TextColor3 = color or T.Sub
	end

	local btnRow = new("Frame", {
		Position = UDim2.fromOffset(14, 154), Size = UDim2.new(1, -28, 0, 28), BackgroundTransparency = 1, Parent = card,
	})
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = btnRow,
	})
	local function actionButton(order, text, callback)
		local b = new("TextButton", {
			Text = text, Font = T.Bold, TextSize = 12, TextColor3 = T.Text, AutoButtonColor = false,
			BackgroundColor3 = T.Chip, Size = UDim2.new(1 / 3, -6, 1, 0), LayoutOrder = order, Parent = btnRow,
		})
		corner(b, 9)
		stroke(b, T.Stroke, 1, 0.5)
		b.MouseEnter:Connect(function() tween(b, 0.15, { BackgroundColor3 = T.CardHover }) end)
		b.MouseLeave:Connect(function() tween(b, 0.2, { BackgroundColor3 = T.Chip }) end)
		b.MouseButton1Click:Connect(function()
			Library:PlaySound("Click")
			callback()
		end)
	end

	-- username or numeric user ID -> userId, canonical username (or nil, reason)
	local function resolveUser(text)
		local clean = (string.gsub(tostring(text or ""), "[%s@]", ""))
		if clean == "" then return nil, "Type a username first" end
		if string.match(clean, "^%d+$") then
			local id = tonumber(clean)
			local ok, name = pcall(Players.GetNameFromUserIdAsync, Players, id)
			if not ok or type(name) ~= "string" then return nil, "No user with that ID" end
			return id, name
		end
		if #clean < 3 or #clean > 20 or string.find(clean, "[^%w_]") then return nil, "Not a valid username" end
		local ok, id = pcall(Players.GetUserIdFromNameAsync, Players, clean)
		if not ok or type(id) ~= "number" then return nil, "User not found" end
		local okName, name = pcall(Players.GetNameFromUserIdAsync, Players, id)
		return id, (okName and type(name) == "string") and name or clean
	end

	local function preview()
		AV.token += 1
		local my = AV.token
		local text = box.Text
		setStatus("", T.Sub)
		task.spawn(function()
			local id, name = resolveUser(text)
			if my ~= AV.token or not card.Parent then return end
			if not id then
				setStatus(tostring(name), NOTIF_COLORS.warning)
				return
			end
			local display = name
			if UserService then
				local okInfo, infos = pcall(function() return UserService:GetUserInfosByUserIdsAsync({ id }) end)
				if okInfo and type(infos) == "table" and infos[1] and type(infos[1].DisplayName) == "string"
					and infos[1].DisplayName ~= "" then
					display = infos[1].DisplayName
				end
			end
			local okImg, img = pcall(Players.GetUserThumbnailAsync, Players, id, Enum.ThumbnailType.AvatarBust, Enum.ThumbnailSize.Size420x420)
			if my ~= AV.token or not card.Parent then return end
			AV.userId, AV.userName, AV.display = id, name, display
			nameLabel.Text = display
			infoLabel.Text = "@" .. name
			if okImg and type(img) == "string" then thumb.Image = img end
			setStatus("", T.Sub)
		end)
	end
	box.FocusLost:Connect(function(enter)
		tween(boxStroke, 0.2, { Transparency = 0.5 })
		if enter then preview() end
	end)

	------------------------------------------------------------ appearance engine
	-- Humanoid:ApplyDescription is blocked on the client ("can only be called by the backend server"), so the look is
	-- rebuilt by hand on YOUR character. Nothing here replicates, so only you see it.
	--
	-- Where the target's look comes from (first one that works; the winner is shown after Apply):
	--   "rig"         Players:GetHumanoidDescriptionFromUserId + Players:CreateHumanoidModelFromDescription(desc, your rig type),
	--                 or Players:CreateHumanoidModelFromUserId. A fully assembled copy of the target, so everything is copied:
	--                 body part meshes + textures + SurfaceAppearance + WrapTarget cages, FINAL part sizes (body scale and
	--                 proportions), joints (Motor6D C0/C1), attachments, HipHeight, accessories (hats, hair, layered
	--                 clothing), classic clothing, body colours, face, head shape, animations, display name.
	--   "appearance"  Players:GetCharacterAppearanceAsync(userId): accessories, clothing, colours, face and whatever body
	--                 parts it returns. Body scale then comes from the description or GetCharacterAppearanceInfoAsync and is
	--                 applied through the Humanoid scale values (BodyHeightScale ...), so the engine resizes the body.
	--   "description" HumanoidDescription + game:GetObjects per asset: accessories, clothing, face, colours only.
	--
	-- NOTE: E.COPY_BODY = false (default) skips every body shape step below; accessories, clothing, face and body colours are written.
	-- UNVERIFIED (not run here): that CreateHumanoidModelFrom* are callable from your executor, that MeshId can be written
	-- on a live MeshPart (falls back to MeshPart:ApplyMesh, then sethiddenproperty), that the game's Animate script reloads
	-- animations when AnimationId changes, and that the game does not delete foreign accessories (the report shows how
	-- many survived). Head shape is skipped when your head and the target's head are different classes (Part+SpecialMesh
	-- vs MeshPart), because replacing the Head instance can kill the character.
	-- Restore returns the look snapshot taken before the first change (sizes, joints, meshes, accessories, animations).
	local E = {}
	-- false: only accessories (hair, hats, layered clothing) and classic clothing (shirt, pants, t-shirt) are copied.
	-- true: also body parts, scale, colours, face, animations, display name (the full morph).
	E.COPY_BODY = false
	E.MARK = "xxxAvatar" -- attribute on every instance this engine adds, so a re-check can tell ours from the game's
	-- with COPY_BODY = false these two still copy the target's face and body colours (no shapes, sizes or meshes)
	E.COPY_FACE = true
	E.COPY_COLORS = true

	-- description property / info key -> Humanoid NumberValue
	E.SCALE_MAP = {
		{ desc = "HeightScale", info = "height", value = "BodyHeightScale" },
		{ desc = "WidthScale", info = "width", value = "BodyWidthScale" },
		{ desc = "DepthScale", info = "depth", value = "BodyDepthScale" },
		{ desc = "HeadScale", info = "head", value = "HeadScale" },
		{ desc = "BodyTypeScale", info = "bodyType", value = "BodyTypeScale" },
		{ desc = "ProportionScale", info = "proportion", value = "BodyProportionScale" },
	}
	-- HumanoidDescription property / Enum.AssetType name -> folder and Animation names inside the default Animate script
	E.ANIM_SLOTS = {
		{ key = "IdleAnimation", folder = "idle", names = { "Animation1", "Animation2" } },
		{ key = "WalkAnimation", folder = "walk", names = { "WalkAnim" } },
		{ key = "RunAnimation", folder = "run", names = { "RunAnim" } },
		{ key = "JumpAnimation", folder = "jump", names = { "JumpAnim" } },
		{ key = "FallAnimation", folder = "fall", names = { "FallAnim" } },
		{ key = "ClimbAnimation", folder = "climb", names = { "ClimbAnim" } },
		{ key = "SwimAnimation", folder = "swim", names = { "Swim" } },
	}
	E.KEEP_CHILD_CLASSES = { WrapTarget = true, SurfaceAppearance = true, FaceControls = true }
	E.VALUE_CHILD_NAMES = { OriginalSize = true, AvatarPartScaleType = true }
	E.SPECIAL_PROPS = { "MeshType", "MeshId", "TextureId", "Scale", "Offset" }

	function E.assetNumber(s)
		return string.match(tostring(s or ""), "(%d+)[^%d]*$")
	end

	function E.sameAsset(a, b)
		if a == b then return true end
		local x, y = E.assetNumber(a), E.assetNumber(b)
		return x ~= nil and x == y
	end

	function E.isClothing(c)
		return c:IsA("Shirt") or c:IsA("Pants") or c:IsA("ShirtGraphic")
	end

	function E.emptyLook()
		return {
			accessories = {}, welds = {}, clothing = {}, colors = nil, face = nil, parts = {}, joints = {}, rig = nil,
			baked = false, hipHeight = nil, scales = nil, anims = nil, animsRaw = nil, scaleValues = nil, displayName = nil,
		}
	end

	function E.lookIsEmpty(look)
		return #look.accessories == 0 and #look.clothing == 0 and look.colors == nil and next(look.parts) == nil
			and look.face == nil
	end

	function E.setFace(head, texture)
		local face = head:FindFirstChild("face") or head:FindFirstChildOfClass("Decal")
		if face then
			pcall(function() face.Texture = texture end)
		else
			pcall(function()
				local d = Instance.new("Decal")
				d.Name, d.Texture, d.Face, d.Parent = "face", texture, Enum.NormalId.Front, head
			end)
		end
	end

	------------------------------------------------------------ reading a look (target model or your own character)
	function E.readPart(p)
		local d = {
			class = p.ClassName, size = p.Size, color = p.Color, material = p.Material, reflectance = p.Reflectance,
			attach = {}, children = {}, values = {},
		}
		if p:IsA("MeshPart") then
			d.meshId, d.textureId = p.MeshId, p.TextureID
			-- a bare copy of the part, kept only as the source for MeshPart:ApplyMesh
			local okC, cl = pcall(function() return p:Clone() end)
			if okC and cl then
				for _, c in ipairs(cl:GetChildren()) do pcall(function() c:Destroy() end) end
				d.meshSource = cl
			end
		end
		local sm = p:FindFirstChildOfClass("SpecialMesh")
		if sm then
			d.special = {}
			for _, prop in ipairs(E.SPECIAL_PROPS) do d.special[prop] = sm[prop] end
		end
		for _, c in ipairs(p:GetChildren()) do
			if c:IsA("Attachment") then
				d.attach[c.Name] = c.CFrame
			elseif E.KEEP_CHILD_CLASSES[c.ClassName] then
				local okK, k = pcall(function() return c:Clone() end)
				if okK and k then d.children[#d.children + 1] = k end
			elseif E.VALUE_CHILD_NAMES[c.Name] and c:IsA("ValueBase") then
				d.values[c.Name] = { class = c.ClassName, value = c.Value }
			end
		end
		if p.Name == "Head" then
			local face = p:FindFirstChild("face") or p:FindFirstChildOfClass("Decal")
			if face then d.face = face.Texture end
		end
		return d
	end

	-- body joints only: both ends are direct children of the model
	function E.readJoints(model)
		local joints = {}
		for _, m in ipairs(model:GetDescendants()) do
			if m:IsA("Motor6D") and m.Part0 and m.Part1 and m.Part0.Parent == model and m.Part1.Parent == model then
				joints[m.Name] = { C0 = m.C0, C1 = m.C1, part1 = m.Part1.Name }
			end
		end
		return joints
	end

	function E.readScaleValues(hum)
		local out = {}
		for _, m in ipairs(E.SCALE_MAP) do
			local v = hum:FindFirstChild(m.value)
			if v and v:IsA("NumberValue") then out[m.value] = v.Value end
		end
		return out
	end

	function E.readAnims(ch)
		local out = {}
		local animate = ch:FindFirstChild("Animate")
		if not animate then return out end
		for _, slot in ipairs(E.ANIM_SLOTS) do
			local folder = animate:FindFirstChild(slot.folder)
			if folder then
				local row = {}
				for _, name in ipairs(slot.names) do
					local inst = folder:FindFirstChild(name)
					if inst and inst:IsA("Animation") then row[name] = inst.AnimationId end
				end
				out[slot.key] = row
			end
		end
		return out
	end

	function E.readLook(model)
		local look = E.emptyLook()
		for _, c in ipairs(model:GetChildren()) do
			if c:IsA("Accessory") then
				local okK, k = pcall(function() return c:Clone() end)
				if okK and k then
					look.accessories[#look.accessories + 1] = k
					local handle = c:FindFirstChild("Handle")
					local w = handle and handle:FindFirstChild("AccessoryWeld")
					if w and w:IsA("JointInstance") and w.Part0 then
						look.welds[k] = { part0 = w.Part0.Name, C0 = w.C0, C1 = w.C1 }
					end
				end
			elseif E.isClothing(c) then
				local okK, k = pcall(function() return c:Clone() end)
				if okK and k then look.clothing[#look.clothing + 1] = k end
			elseif c:IsA("BodyColors") then
				local okK, k = pcall(function() return c:Clone() end)
				if okK and k then look.colors = k end
			elseif c:IsA("BasePart") then
				look.parts[c.Name] = E.readPart(c)
			elseif c:IsA("Humanoid") then
				look.hipHeight, look.rig, look.displayName = c.HipHeight, c.RigType, c.DisplayName
			end
		end
		look.joints = E.readJoints(model)
		if look.rig == nil then
			if look.parts.UpperTorso then
				look.rig = Enum.HumanoidRigType.R15
			elseif look.parts.Torso then
				look.rig = Enum.HumanoidRigType.R6
			end
		end
		return look
	end

	-- copy of what your character wears right now, taken once before the first change (used by Restore)
	function E.snapshot(ch, hum)
		local look = E.readLook(ch)
		look.baked = true
		look.rig = hum.RigType
		look.animsRaw = E.readAnims(ch)
		look.scaleValues = E.readScaleValues(hum)
		return look
	end

	------------------------------------------------------------ getting the target's look
	-- scales and animation ids: from the description when we have one, otherwise from GetCharacterAppearanceInfoAsync
	function E.addExtras(look, userId, desc)
		look.scales, look.anims = {}, {}
		local gotAnims = false
		if desc then
			for _, m in ipairs(E.SCALE_MAP) do
				local ok, v = pcall(function() return desc[m.desc] end)
				if ok and type(v) == "number" then look.scales[m.value] = v end
			end
			for _, slot in ipairs(E.ANIM_SLOTS) do
				local ok, v = pcall(function() return desc[slot.key] end)
				if ok and type(v) == "number" then
					look.anims[slot.key] = v
					gotAnims = true
				end
			end
		end
		if gotAnims and next(look.scales) ~= nil then return end
		local okI, info = pcall(function() return Players:GetCharacterAppearanceInfoAsync(userId) end)
		if not (okI and type(info) == "table") then return end
		if next(look.scales) == nil and type(info.scales) == "table" then
			for _, m in ipairs(E.SCALE_MAP) do
				local v = info.scales[m.info]
				if type(v) == "number" then look.scales[m.value] = v end
			end
		end
		if not gotAnims and type(info.assets) == "table" then
			for _, a in ipairs(info.assets) do
				local typeId = type(a) == "table" and type(a.assetType) == "table" and a.assetType.id or nil
				if typeId and type(a.id) == "number" then
					for _, slot in ipairs(E.ANIM_SLOTS) do
						local okE, item = pcall(function() return Enum.AssetType[slot.key] end)
						if okE and item and item.Value == typeId then look.anims[slot.key] = a.id end
					end
				end
			end
		end
	end

	-- last resort: build the look from a HumanoidDescription (needs game:GetObjects to load the assets)
	function E.fromDescription(desc)
		local look = E.emptyLook()
		local function load(id)
			if type(id) ~= "number" or id <= 0 then return nil end
			if type(game.GetObjects) ~= "function" then return nil end
			local ok, objs = pcall(function() return game:GetObjects("rbxassetid://" .. id) end)
			if ok and type(objs) == "table" then return objs[1] end
			return nil
		end
		local okA, list = pcall(function() return desc:GetAccessories(true) end)
		if okA and type(list) == "table" then
			for _, a in ipairs(list) do
				local obj = load(a.AssetId)
				if obj and obj:IsA("Accessory") then look.accessories[#look.accessories + 1] = obj end
			end
		end
		for _, prop in ipairs({ "Shirt", "Pants", "GraphicTShirt" }) do
			local obj = load(desc[prop])
			if obj and E.isClothing(obj) then look.clothing[#look.clothing + 1] = obj end
		end
		local face = load(desc.Face)
		if face and face:IsA("Decal") then look.face = face.Texture end
		local bc = Instance.new("BodyColors")
		bc.HeadColor3, bc.TorsoColor3 = desc.HeadColor, desc.TorsoColor
		bc.LeftArmColor3, bc.RightArmColor3 = desc.LeftArmColor, desc.RightArmColor
		bc.LeftLegColor3, bc.RightLegColor3 = desc.LeftLegColor, desc.RightLegColor
		look.colors = bc
		return look
	end

	-- returns look, method name  or  nil, reason
	function E.fetchLook(userId, rigType)
		local why = {}
		local desc
		local okD, d = pcall(function() return Players:GetHumanoidDescriptionFromUserId(userId) end)
		if okD and typeof(d) == "Instance" then
			desc = d
		else
			why[#why + 1] = "description: " .. tostring(d)
		end

		-- way 1: a fully assembled copy of the target
		local rig
		if desc then
			local okR, r = pcall(function() return Players:CreateHumanoidModelFromDescription(desc, rigType) end)
			if okR and typeof(r) == "Instance" then
				rig = r
			else
				why[#why + 1] = "rig from description: " .. tostring(r)
			end
		end
		if not rig then
			local okR, r = pcall(function() return Players:CreateHumanoidModelFromUserId(userId) end)
			if okR and typeof(r) == "Instance" then
				rig = r
			else
				why[#why + 1] = "rig from user: " .. tostring(r)
			end
		end
		if rig then
			local okRead, look = pcall(E.readLook, rig)
			if not desc then
				pcall(function() desc = rig:FindFirstChildOfClass("Humanoid"):GetAppliedDescription() end)
			end
			pcall(function() rig:Destroy() end)
			if okRead and next(look.parts) ~= nil then
				look.baked = true -- the part sizes already include the target's body scale
				E.addExtras(look, userId, desc)
				return look, "rig"
			end
			why[#why + 1] = okRead and "rig had no body parts" or ("rig read: " .. tostring(look))
		end

		-- way 2: the appearance model
		local okA, model = pcall(function() return Players:GetCharacterAppearanceAsync(userId) end)
		if okA and typeof(model) == "Instance" then
			local okRead, look = pcall(E.readLook, model)
			pcall(function() model:Destroy() end)
			if okRead and not E.lookIsEmpty(look) then
				E.addExtras(look, userId, desc)
				return look, "appearance"
			end
			why[#why + 1] = okRead and "appearance model was empty" or ("appearance read: " .. tostring(look))
		else
			why[#why + 1] = "appearance: " .. tostring(model)
		end

		-- way 3: description + GetObjects
		if desc then
			local okF, look = pcall(E.fromDescription, desc)
			if okF and not E.lookIsEmpty(look) then
				E.addExtras(look, userId, desc)
				return look, "description"
			end
			why[#why + 1] = "could not load the assets (no game:GetObjects?)"
		end
		return nil, table.concat(why, " | ")
	end

	------------------------------------------------------------ writing a look onto your character
	function E.setMesh(part, d)
		if E.sameAsset(part.MeshId, d.meshId) then return true end
		pcall(function() part.MeshId = d.meshId end)
		if E.sameAsset(part.MeshId, d.meshId) then return true end
		if d.meshSource then
			pcall(function() part:ApplyMesh(d.meshSource) end)
			if E.sameAsset(part.MeshId, d.meshId) then return true end
		end
		if type(sethiddenproperty) == "function" then
			pcall(sethiddenproperty, part, "MeshId", d.meshId)
			if E.sameAsset(part.MeshId, d.meshId) then return true end
		end
		return false
	end

	-- returns true when the part class matches the target's and everything was written
	function E.writePart(part, d, geometry, stats)
		if part.Name == "HumanoidRootPart" then
			if geometry and d.size then pcall(function() part.Size = d.size end) end
			return true
		end
		pcall(function() part.Color = d.color end)
		if d.material then pcall(function() part.Material = d.material end) end
		if d.reflectance then pcall(function() part.Reflectance = d.reflectance end) end
		if part.ClassName ~= d.class then return false end
		if geometry and d.size then pcall(function() part.Size = d.size end) end

		if part:IsA("MeshPart") and d.meshId and d.meshId ~= "" then
			stats.meshTotal += 1
			if E.setMesh(part, d) then stats.meshOk += 1 end
			if d.textureId then pcall(function() part.TextureID = d.textureId end) end
		end
		if d.special then
			local sm = part:FindFirstChildOfClass("SpecialMesh")
			if sm then
				for _, prop in ipairs(E.SPECIAL_PROPS) do
					pcall(function() sm[prop] = d.special[prop] end)
				end
			end
		end

		-- body textures, layered clothing cages, dynamic head: replace with the target's copies
		for _, c in ipairs(part:GetChildren()) do
			if E.KEEP_CHILD_CLASSES[c.ClassName] then pcall(function() c:Destroy() end) end
		end
		for _, k in ipairs(d.children) do
			local okK, copy = pcall(function() return k:Clone() end)
			if okK and copy then pcall(function() copy.Parent = part end) end
		end
		for name, v in pairs(d.values) do
			local inst = part:FindFirstChild(name)
			if inst and inst:IsA("ValueBase") then
				pcall(function() inst.Value = v.value end)
			else
				pcall(function()
					local n = Instance.new(v.class)
					n.Name, n.Value, n.Parent = name, v.value, part
				end)
			end
		end
		if d.face then E.setFace(part, d.face) end

		for name, cf in pairs(d.attach) do
			local a = part:FindFirstChild(name)
			if a and a:IsA("Attachment") then
				if geometry then pcall(function() a.CFrame = cf end) end
			else
				pcall(function()
					local n = Instance.new("Attachment")
					n.Name, n.CFrame, n.Parent = name, cf, part
				end)
			end
		end
		return true
	end

	function E.writeJoints(ch, joints)
		for _, m in ipairs(ch:GetDescendants()) do
			if m:IsA("Motor6D") and m.Part0 and m.Part1 and m.Part0.Parent == ch and m.Part1.Parent == ch then
				local j = joints[m.Name]
				if j and j.part1 == m.Part1.Name then
					pcall(function()
						m.C0 = j.C0
						m.C1 = j.C1
					end)
				end
			end
		end
	end

	function E.isWelded(acc)
		local handle = acc:FindFirstChild("Handle")
		if not handle then return true end
		for _, c in ipairs(handle:GetChildren()) do
			if c:IsA("JointInstance") or c:IsA("WeldConstraint") then return true end
		end
		return false
	end

	-- manual weld when Humanoid:AddAccessory did not make one: the target's own weld numbers first, attachments second
	function E.weldAccessory(ch, acc, saved)
		local handle = acc:FindFirstChild("Handle")
		if not (handle and handle:IsA("BasePart")) then return false end
		local part0, c0, c1
		for _, at in ipairs(handle:GetChildren()) do
			if at:IsA("Attachment") then
				for _, p in ipairs(ch:GetChildren()) do
					local pa = p:IsA("BasePart") and p:FindFirstChild(at.Name) or nil
					if pa and pa:IsA("Attachment") then
						part0, c0, c1 = p, pa.CFrame, at.CFrame
						break
					end
				end
			end
			if part0 then break end
		end
		if not part0 and saved then
			local named = ch:FindFirstChild(saved.part0)
			if named and named:IsA("BasePart") then part0, c0, c1 = named, saved.C0, saved.C1 end
		end
		if not part0 then return false end
		local w = Instance.new("Weld")
		w.Name, w.Part0, w.Part1, w.C0, w.C1, w.Parent = "AccessoryWeld", part0, handle, c0, c1, handle
		return true
	end

	function E.addAccessories(ch, hum, look, stats)
		local added = {}
		for _, acc in ipairs(look.accessories) do
			stats.accTotal += 1
			local okC, a = pcall(function() return acc:Clone() end)
			if okC and a then
				local handle = a:FindFirstChild("Handle")
				local w = handle and handle:FindFirstChild("AccessoryWeld")
				if w then pcall(function() w:Destroy() end) end
				pcall(function() a:SetAttribute(E.MARK, true) end)
				local okAdd = pcall(function() hum:AddAccessory(a) end)
				if not okAdd then pcall(function() a.Parent = ch end) end
				added[#added + 1] = { inst = a, src = acc }
			end
		end
		task.wait() -- one frame is enough for AddAccessory to weld
		for _, rec in ipairs(added) do
			if rec.inst.Parent == ch and not E.isWelded(rec.inst) then
				pcall(E.weldAccessory, ch, rec.inst, look.welds[rec.src])
			end
		end
		task.wait() -- a game script that deletes foreign accessories shows up here as a lower count
		for _, rec in ipairs(added) do
			if rec.inst.Parent == ch and E.isWelded(rec.inst) then stats.accOk += 1 end
		end
	end

	function E.setScales(hum, map, bias)
		local n = 0
		for _, m in ipairs(E.SCALE_MAP) do
			local v = hum:FindFirstChild(m.value)
			local want = map[m.value]
			if v and v:IsA("NumberValue") and type(want) == "number" and want == want then
				local target = want + (want >= 1 and -math.abs(bias) or bias)
				if pcall(function() v.Value = target end) then n += 1 end
			end
		end
		return n
	end

	-- the Humanoid only rescales the body when a scale value changes, so push every value slightly off and back
	function E.nudgeScales(hum, map)
		if E.setScales(hum, map, 0.0005) == 0 then return false end
		task.wait(0.1)
		E.setScales(hum, map, 0)
		return true
	end

	-- target animation ids into your Animate script; 0 / missing means "use what the game had before"
	function E.writeAnims(ch, hum, look, baseAnims)
		if hum.RigType ~= Enum.HumanoidRigType.R15 then return 0 end
		local animate = ch:FindFirstChild("Animate")
		if not animate then return 0 end
		local n = 0
		for _, slot in ipairs(E.ANIM_SLOTS) do
			local folder = animate:FindFirstChild(slot.folder)
			if folder then
				for _, name in ipairs(slot.names) do
					local inst = folder:FindFirstChild(name)
					if inst and inst:IsA("Animation") then
						local want
						if look.animsRaw then
							local row = look.animsRaw[slot.key]
							want = row and row[name]
						else
							local id = look.anims and look.anims[slot.key]
							if type(id) == "number" and id > 0 then
								want = "rbxassetid://" .. id
							else
								local row = baseAnims and baseAnims[slot.key]
								want = row and row[name]
							end
						end
						if want and inst.AnimationId ~= want then
							if pcall(function() inst.AnimationId = want end) then n += 1 end
						end
					end
				end
			end
		end
		return n
	end

	-- the whole write: strip, body, accessories, clothing, colours, scale, animations, name
	function E.write(ch, hum, look, baseAnims)
		local stats = {
			partsTotal = 0, partsOk = 0, meshTotal = 0, meshOk = 0, accTotal = 0, accOk = 0, clothing = 0, anims = 0,
			scaled = false, geometry = false, notes = {},
		}
		local rigOk = look.rig == nil or look.rig == hum.RigType
		if E.COPY_BODY and not rigOk then
			stats.notes[#stats.notes + 1] = "target rig type differs from yours, body shape skipped"
		end

		pcall(function() hum:RemoveAccessories() end)
		for _, c in ipairs(ch:GetChildren()) do
			if c:IsA("Accessory") or E.isClothing(c) or ((E.COPY_BODY or E.COPY_COLORS) and c:IsA("BodyColors")) then
				pcall(function() c:Destroy() end)
			end
		end

		if rigOk and E.COPY_BODY then
			stats.geometry = look.baked == true
			for _, p in ipairs(ch:GetChildren()) do
				local d = p:IsA("BasePart") and look.parts[p.Name] or nil
				if d then
					local okW, classOk = pcall(E.writePart, p, d, look.baked, stats)
					if p.Name ~= "HumanoidRootPart" then
						stats.partsTotal += 1
						if okW and classOk then
							stats.partsOk += 1
						elseif okW then
							stats.notes[#stats.notes + 1] = p.Name .. " shape not copied (different part type)"
						else
							stats.notes[#stats.notes + 1] = p.Name .. " failed: " .. string.sub(tostring(classOk), 1, 40)
						end
					end
				end
			end
			if look.baked then
				E.writeJoints(ch, look.joints)
				if type(look.hipHeight) == "number" then pcall(function() hum.HipHeight = look.hipHeight end) end
			end
		end
		if E.COPY_BODY and look.face then
			local head = ch:FindFirstChild("Head")
			if head then E.setFace(head, look.face) end
		end
		if not E.COPY_BODY then
			if E.COPY_COLORS then
				for _, p in ipairs(ch:GetChildren()) do
					local d = p:IsA("BasePart") and p.Name ~= "HumanoidRootPart" and look.parts[p.Name] or nil
					if d then pcall(function() p.Color = d.color end) end
				end
			end
			if E.COPY_FACE then
				local head = ch:FindFirstChild("Head")
				local tex = look.face or (look.parts.Head and look.parts.Head.face)
				if head and tex then
					E.setFace(head, tex)
					stats.face = true
				end
			end
		end

		E.addAccessories(ch, hum, look, stats)
		for _, c in ipairs(look.clothing) do
			local okC, k = pcall(function() return c:Clone() end)
			if okC and k then
				pcall(function() k:SetAttribute(E.MARK, true) end)
				if pcall(function() k.Parent = ch end) then stats.clothing += 1 end
			end
		end
		if (E.COPY_BODY or E.COPY_COLORS) and look.colors then
			local okC, bc = pcall(function() return look.colors:Clone() end)
			if okC and bc then
				pcall(function() bc:SetAttribute(E.MARK, true) end)
				pcall(function() bc.Parent = ch end)
			end
		end

		if E.COPY_BODY and rigOk and not look.baked and look.scales and next(look.scales) ~= nil
			and hum.RigType == Enum.HumanoidRigType.R15 then
			stats.scaled = E.nudgeScales(hum, look.scales)
		end
		if E.COPY_BODY and (look.animsRaw or look.anims) then stats.anims = E.writeAnims(ch, hum, look, baseAnims) end
		if E.COPY_BODY and type(look.displayName) == "string" and look.displayName ~= "" then
			pcall(function() hum.DisplayName = look.displayName end)
		end
		return stats
	end

	-- true when the game added its own accessories / clothes / colours after ours, or removed ours
	function E.isDirty(ch, last)
		local acc, cl = 0, 0
		for _, c in ipairs(ch:GetChildren()) do
			local wearable = c:IsA("Accessory") or E.isClothing(c) or (E.COPY_COLORS and c:IsA("BodyColors"))
			if wearable then
				if c:GetAttribute(E.MARK) ~= true then return true end
				if c:IsA("Accessory") then
					acc += 1
				elseif E.isClothing(c) then
					cl += 1
				end
			end
		end
		return acc < last.acc or cl < last.cl
	end

	function E.summary(stats, how)
		local short = string.format("%s: %d/%d acc, %d clothing", how, stats.accOk, stats.accTotal, stats.clothing)
		local long = string.format("Source: %s. Accessories and hair kept %d/%d. Clothing %d.%s%s Body shape not changed.",
			how, stats.accOk, stats.accTotal, stats.clothing, E.COPY_FACE and " Face copied." or "",
			E.COPY_COLORS and " Body colours copied." or "")
		if E.COPY_BODY then
			long = string.format(
				"Source: %s. Body parts %d/%d (meshes %d/%d). Accessories kept %d/%d. Clothing %d. Animations %d.%s%s",
				how, stats.partsOk, stats.partsTotal, stats.meshOk, stats.meshTotal, stats.accOk, stats.accTotal,
				stats.clothing, stats.anims, stats.geometry and " Final part sizes copied." or "",
				stats.scaled and " Body scale applied." or "")
		end
		if #stats.notes > 0 then
			local list = {}
			for i = 1, math.min(3, #stats.notes) do list[i] = stats.notes[i] end
			long = long .. " Notes: " .. table.concat(list, "; ") .. "."
		end
		return { short = short, long = long }
	end

	local function applyLook(src)
		local ch, hum = player.Character, humanoid()
		if not ch or not hum or hum.Health <= 0 then return false, "No living character" end
		if not AV.snapshot then
			local okS, snap = pcall(E.snapshot, ch, hum)
			if not okS then return false, "Could not snapshot your look: " .. tostring(snap) end
			AV.snapshot = snap
		end
		local ok, res = pcall(E.write, ch, hum, src, AV.snapshot.animsRaw)
		if ok and res.scaled then AV.scaleTouched = true end
		if ok then AV.last = { acc = res.accOk, cl = res.clothing } end
		return ok, res
	end

	local function applyUser()
		if AV.busy then return end
		if not AV.userId then
			setStatus("Preview first", NOTIF_COLORS.warning)
			return
		end
		AV.busy = true
		setStatus("Loading...", T.Sub)
		task.spawn(function()
			local okRun, errRun = pcall(function()
				local hum0 = humanoid()
				local rigType = hum0 and hum0.RigType or Enum.HumanoidRigType.R15
				local src, how = E.fetchLook(AV.userId, rigType)
				if not src then
					setStatus("Could not load: " .. string.sub(tostring(how), 1, 60), NOTIF_COLORS.error)
					return
				end
				src.displayName = AV.display
				local ok, res = applyLook(src)
				if ok then
					AV.look, AV.applied = src, true
					setStatus("Applied", NOTIF_COLORS.success)
					if res.accOk < res.accTotal then
						note("Avatar changer", "The game removed " .. (res.accTotal - res.accOk) .. " of " .. res.accTotal
							.. " accessories", "warning")
					end
				else
					setStatus(string.sub(tostring(res), 1, 70), NOTIF_COLORS.error)
				end
			end)
			if not okRun then setStatus(string.sub(tostring(errRun), 1, 70), NOTIF_COLORS.error) end
			AV.busy = false
		end)
	end

	local function restoreLook()
		if AV.busy then return end
		if not (AV.applied and AV.snapshot) then
			setStatus("Nothing to restore", NOTIF_COLORS.warning)
			return
		end
		AV.look = nil -- stops the look from being re-applied after a respawn
		local ch, hum = player.Character, humanoid()
		if not ch or not hum then
			setStatus("No living character", NOTIF_COLORS.warning)
			return
		end
		AV.busy = true
		local ok, err = pcall(function()
			if AV.scaleTouched and AV.snapshot.scaleValues then
				E.setScales(hum, AV.snapshot.scaleValues, 0)
				task.wait(0.3)
				AV.scaleTouched = false
			end
			E.write(ch, hum, AV.snapshot, AV.snapshot.animsRaw)
		end)
		AV.busy = false
		if ok then
			AV.applied = false
			setStatus("Restored", NOTIF_COLORS.success)
		else
			setStatus(string.sub(tostring(err), 1, 70), NOTIF_COLORS.error)
		end
	end

	actionButton(1, "Preview", preview)
	actionButton(2, "Apply", applyUser)
	actionButton(3, "Restore", restoreLook)

	-- the look is permanent: after every respawn it is put back until the player presses Restore
	-- The snapshot is kept across respawns (it holds copies, not references), so Restore still returns the game's outfit.
	-- The look goes on the moment the character exists; short re-checks then catch the game adding its own outfit after.
	win:_bind(player.CharacterAdded, function(char)
		if not AV.look then return end
		task.spawn(function()
			local hum = char:WaitForChild("Humanoid", 10)
			if not hum or win._destroyed then return end
			char:WaitForChild("Head", 3)
			local function put()
				if char ~= player.Character or not AV.look or win._destroyed then return false end
				if AV.busy then return true end
				AV.busy = true
				local ok = applyLook(AV.look)
				AV.busy = false
				if ok then AV.applied = true end
				return true
			end
			if not put() then return end
			local last = 0
			for _, at in ipairs({ 0.3, 0.8, 1.6, 3, 5 }) do
				task.wait(at - last)
				last = at
				if char ~= player.Character or not AV.look or win._destroyed then return end
				if AV.last and not AV.busy and E.isDirty(char, AV.last) then put() end
			end
		end)
	end)

	Library.Flags.world_avatar_user = box.Text
	box:GetPropertyChangedSignal("Text"):Connect(function() Library.Flags.world_avatar_user = box.Text end)
	registerFlag("world_avatar_user", { get = function() return box.Text end, set = function(v) box.Text = tostring(v) end })

	win:_onCleanup(function()
		AV.look = nil
		if AV.applied and AV.snapshot then pcall(restoreLook) end
	end)

	------------------------------------------------------------ lighting
	local L = { full = false, fog = false, shadows = false, time = false, hour = 12 }
	local orig = {}
	local function hold(id, inst, prop, value)
		if orig[id] == nil then orig[id] = { inst = inst, prop = prop, value = inst[prop] } end
		if inst[prop] ~= value then inst[prop] = value end
	end
	local function release(prefix)
		for id, rec in pairs(orig) do
			if string.sub(id, 1, #prefix) == prefix then
				if rec.inst.Parent then pcall(function() rec.inst[rec.prop] = rec.value end) end
				orig[id] = nil
			end
		end
	end
	local function lightingStep()
		if L.full then
			hold("full.Brightness", Lighting, "Brightness", 2)
			hold("full.Ambient", Lighting, "Ambient", Color3.fromRGB(170, 170, 170))
			hold("full.Outdoor", Lighting, "OutdoorAmbient", Color3.fromRGB(170, 170, 170))
		end
		if L.fog then
			hold("fog.End", Lighting, "FogEnd", 1e9)
			hold("fog.Start", Lighting, "FogStart", 1e9)
			for _, c in ipairs(Lighting:GetChildren()) do
				if c:IsA("Atmosphere") then
					hold("fog.Density." .. c:GetDebugId(), c, "Density", 0)
					hold("fog.Haze." .. c:GetDebugId(), c, "Haze", 0)
				end
			end
		end
		if L.shadows then hold("shadow.Global", Lighting, "GlobalShadows", false) end
		if L.time then hold("time.Clock", Lighting, "ClockTime", L.hour) end
	end
	win:_bind(RunService.RenderStepped, function()
		if L.full or L.fog or L.shadows or L.time then pcall(lightingStep) end
	end)
	win:_onCleanup(function()
		L.full, L.fog, L.shadows, L.time = false, false, false, false
		release("")
	end)

	------------------------------------------------------------ teleport and spectate
	local target
	local function playerNames()
		local t = {}
		for _, p in ipairs(Players:GetPlayers()) do
			if p ~= player then t[#t + 1] = p.Name end
		end
		table.sort(t)
		if #t == 0 then t[1] = "(nobody)" end
		return t
	end
	local function targetPlayer()
		if not target then return nil end
		local p = Players:FindFirstChild(target)
		if p and p:IsA("Player") and p ~= player then return p end
		return nil
	end
	local spectating = false
	local specToggle
	local function stopSpectate()
		spectating = false
		local cam, hum = workspace.CurrentCamera, humanoid()
		if cam and hum then cam.CameraSubject = hum end
	end
	win:_bind(RunService.RenderStepped, function()
		if not spectating then return end
		local plr, cam = targetPlayer(), workspace.CurrentCamera
		if not plr or not cam then
			stopSpectate()
			if specToggle and specToggle:Get() then specToggle:Set(false) end
			return
		end
		local hum = plr.Character and plr.Character:FindFirstChildOfClass("Humanoid")
		if hum and cam.CameraSubject ~= hum then cam.CameraSubject = hum end
	end)
	win:_onCleanup(function() pcall(stopSpectate) end)

	-- ---------- cards, in flow order: Lighting and Performance on the left, the rest on the right
	local light = makeGroupCard(self, {
		Title = "Lighting", Description = "Brightness, fog, shadows, time", Icon = "sun", Side = "left",
		Keywords = "fullbright fog shadows time clock day night",
	})
	light.Switch({
		Title = "Fullbright", Description = "Bright ambient light", Flag = "world_fullbright",
		Callback = function(v)
			L.full = v
			if not v then release("full.") end
		end,
	})
	light.Switch({
		Title = "No fog", Description = "Removes fog and haze", Flag = "world_nofog",
		Callback = function(v)
			L.fog = v
			if not v then release("fog.") end
		end,
	})
	light.Switch({
		Title = "No shadows", Description = "Turns global shadows off", Flag = "world_noshadows",
		Callback = function(v)
			L.shadows = v
			if not v then release("shadow.") end
		end,
	})
	light.Switch({
		Title = "Time lock", Description = "Holds the clock at the hour below", Flag = "world_time_on",
		Callback = function(v)
			L.time = v
			if not v then release("time.") end
		end,
	})
	light.Slider({
		Title = "Hour", Min = 0, Max = 24, Increment = 1, Default = L.hour, Divider = false,
		Flag = "world_time", Callback = function(v) L.hour = v end,
	})
	light.Finish()

	local FPS = { on = false, value = 144 }
	local origCap, origQuality
	local fpsSwitch
	local function restoreCap()
		if type(setfpscap) == "function" then
			pcall(setfpscap, type(origCap) == "number" and origCap or 60)
		end
		origCap = nil
	end
	local function setLowGfx(v)
		local ok = pcall(function()
			local r = settings().Rendering
			if v then
				if origQuality == nil then origQuality = r.QualityLevel end
				r.QualityLevel = Enum.QualityLevel.Level01
			elseif origQuality ~= nil then
				r.QualityLevel = origQuality
				origQuality = nil
			end
		end)
		if not ok then note("Low graphics", "This executor does not allow changing the quality level", "warning") end
	end

	local perf = makeGroupCard(self, {
		Title = "Performance", Description = "FPS cap and graphics", Icon = "gauge", Side = "left",
		Keywords = "fps cap unlock quality graphics lag boost",
	})
	fpsSwitch = perf.Switch({
		Title = "FPS cap", Description = "Needs setfpscap", Flag = "world_fps_on",
		Callback = function(v)
			if v and type(setfpscap) ~= "function" then
				FPS.on = false
				note("FPS cap unavailable", "executor has no setfpscap", "error")
				if fpsSwitch and fpsSwitch:Get() then fpsSwitch:Set(false) end
				return
			end
			FPS.on = v
			if v then
				if origCap == nil then
					local ok, c = pcall(function() return type(getfpscap) == "function" and getfpscap() or nil end)
					origCap = (ok and type(c) == "number") and c or false
				end
				pcall(setfpscap, FPS.value)
			else
				restoreCap()
			end
		end,
	})
	perf.Slider({
		Title = "FPS cap value", Min = 30, Max = 360, Increment = 10, Default = FPS.value,
		Flag = "world_fps", Callback = function(v)
			FPS.value = v
			if FPS.on and type(setfpscap) == "function" then pcall(setfpscap, v) end
		end,
	})
	perf.Switch({
		Title = "Low graphics", Description = "Quality level 1", Divider = false, Flag = "world_lowgfx",
		Callback = function(v) setLowGfx(v) end,
	})
	perf.Finish()
	win:_onCleanup(function()
		if FPS.on then restoreCap() end
		FPS.on = false
		setLowGfx(false)
	end)

	local names = playerNames()
	target = names[1]
	local dd = self:AddDropdown({
		Title = "Player", Description = "For teleport and spectate", Icon = "Users", Side = "right",
		Options = names, Default = target, Callback = function(v) target = v end,
	})
	local function refreshList()
		local list = playerNames()
		dd:Refresh(list)
		local found = false
		for _, n in ipairs(list) do
			if n == target then found = true break end
		end
		if not found then
			target = list[1]
			dd:Set(target)
		end
	end
	win:_bind(Players.PlayerAdded, function() task.delay(0.1, refreshList) end)
	win:_bind(Players.PlayerRemoving, function() task.delay(0.2, refreshList) end)

	self:AddButton({
		Title = "Teleport to player", Description = "Goes behind the selected player", Icon = "map-pin", Side = "right",
		Callback = function()
			local plr = targetPlayer()
			local troot = plr and plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
			local root = rootPart()
			if not plr then
				note("Teleport", "Pick a player first", "warning")
			elseif not (troot and root) then
				note("Teleport", "No character to teleport to or from", "warning")
			else
				root.AssemblyLinearVelocity = Vector3.zero
				root.CFrame = troot.CFrame * CFrame.new(0, 0, 4)
			end
		end,
	})
	specToggle = self:AddToggle({
		Title = "Spectate player", Description = "Camera follows the selected player", Icon = "Eye", Simple = true,
		Side = "right", Callback = function(v)
			if v then
				if not targetPlayer() then
					note("Spectate", "Pick a player first", "warning")
					if specToggle and specToggle:Get() then specToggle:Set(false) end
					return
				end
				spectating = true
			else
				stopSpectate()
			end
		end,
	})

	return { Avatar = AV, Lighting = L }
end


----------------------------------------------------------------------
-- DEMO: generic placeholders only. Replace with your own features or delete this section.
----------------------------------------------------------------------
bootMark("define library")
local win = Library:CreateWindow({ Name = "xxx.com", ToggleKey = Enum.KeyCode.RightShift })
bootMark("window")

-- empty tabs, to be filled later (Combat and Visuals, Player and World are separate)
local homeTab = win:AddTab({ Name = "Home", Icon = "Home" })
homeTab:AddHomeCards()
bootMark("home")
local combatTab = win:AddTab({ Name = "Combat", Icon = "Combat" })
combatTab:AddSilentAimCards()
combatTab:AddAimAssistCards()
bootMark("combat")
local visualsTab = win:AddTab({ Name = "Visuals", Icon = "Eye" })
visualsTab:AddESPCards()
bootMark("esp")
local playerTab = win:AddTab({ Name = "Player", Icon = "User" })
playerTab:AddPlayerCards()
bootMark("player")
local worldTab = win:AddTab({ Name = "World", Icon = "World" })
worldTab:AddWorldCards()
bootMark("world")
local farmTab = win:AddTab({ Name = "Farm", Icon = "Farm" })
farmTab:AddFarmCards()
bootMark("farm")

-- everything else lives in one Settings tab: example elements first, then the built-in settings cards
local settings = win:AddTab({ Name = "Settings", Icon = "Settings" })
settings:AddPCClientCards()
settings:AddToggle({
	Title = "Example toggle", Description = "Toggle with keybind chip and bell", Icon = "Combat",
	Keybind = Enum.KeyCode.T, Notify = true,
	Flag = "example_toggle", Callback = function(v) print("example_toggle", v) end,
})
settings:AddToggle({
	Title = "Another toggle", Description = "No keybind assigned", Icon = "Eye", Flag = "another_toggle",
	Callback = function(v) print("another_toggle", v) end,
})
settings:AddDropdown({
	Title = "Mode", Description = "Dropdown example", Icon = "Spin",
	Options = { "Option A", "Option B", "Option C" }, Default = "Option A",
	Flag = "mode", Callback = function(v) print("mode", v) end,
})
settings:AddSlider({
	Title = "Amount", Description = "Slider example", Icon = "Input", Min = 0, Max = 100, Default = 40, Increment = 1, Suffix = "%",
	Flag = "amount", Callback = function(v) print("amount", v) end,
})
settings:AddLabel({
	Title = "Accent colour", Icon = "InfoFill",
	Text = "Change the accent below. It recolours switches, sliders and the dropdown highlight live.",
})
local types = { "info", "success", "warning", "error" }
local n = 0
settings:AddButton({
	Title = "Show notification", Description = "Cycles info / success / warning / error", Icon = "Bell",
	Callback = function()
		n = n % #types + 1
		Library:Notify({ Title = "xxx.com", Content = "This is a " .. types[n] .. " notification.", Type = types[n], Duration = 4 })
	end,
})
win:AddSettingsTab({ Tab = settings })
local aboutTab = win:AddTab({ Name = "About", Icon = "Info" }) -- last tab in the bar
aboutTab:AddAboutCards()

win:SelectTab(homeTab, true) -- open on the Home tab
bootMark("settings + about")
bootReport("built")
-- PC client: ask first (the Zenith script did the same), then open the menu. The prompt yields, so it gets its own thread.
task.spawn(function()
	if CONFIG.PCClientPromptOnStart and Library:IsPCClientAvailable() and Library.PCClientState == "off" then
		Library:PromptPCClient({ Hint = "Optional. You can enable it later in Settings." })
	end
	bootMark("pc prompt (waits for you)")
	if win._destroyed then return end
	win:Open()
	bootMark("open")
	bootReport("menu open")
	Library:Notify({ Title = "xxx.com", Content = "Loaded. Press RightShift to hide or show the menu.", Type = "success", Duration = 5 })
end)
