--[[
	INA_SECURITY :: CLIENT v2.1  - public release
	Where: StarterPlayer > StarterPlayerScripts (LocalScript)
	What: surveillance panel + sysops console. Runs ONLY for UserIds in
	      the ADMINS list below - keep it in sync with the server's list.
	      v2.1: ALERTS tab removed (alerts flow into FEED), search/filter
	      removed, job id removed - status shows fps + mem only, player
	      cards now carry the dossier details (id / account age / chat /
	      premium / verified badge / country / team / session).
	      SETTINGS kept: alert ping, auto-scroll, timestamps, hide
	      JOIN/LEAVE, clear feed. RightCtrl toggles the window.
]]

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")

-- KEEP IN SYNC with ADMINS in the server script.
local ADMINS = {
	[7965514963] = true, -- pro2021gaming0 -- must match the server ADMINS table
	-- [1234567890] = true,  -- teammate
}

local player = Players.LocalPlayer
if not ADMINS[player.UserId] then
	return
end

local net = RS:WaitForChild("INA_SECURITY_NET", 30)
if not net then
	return
end

--==========================================================================
-- THEME
--==========================================================================
local C = {
	BG = Color3.fromRGB(10, 18, 34),
	PANEL = Color3.fromRGB(16, 30, 54),
	TOPBAR = Color3.fromRGB(18, 45, 92),
	BLUE = Color3.fromRGB(0, 132, 255),
	LBLUE = Color3.fromRGB(120, 190, 255),
	WHITE = Color3.fromRGB(235, 242, 250),
	GRAY = Color3.fromRGB(145, 165, 190),
	RED = Color3.fromRGB(255, 92, 92),
	AMBER = Color3.fromRGB(255, 184, 77),
	GOLD = Color3.fromRGB(255, 205, 90),
	GREEN = Color3.fromRGB(80, 220, 140),
}
local F_HEAD = Enum.Font.GothamBold
local F_BODY = Enum.Font.GothamMedium
local F_MONO = Enum.Font.Code

local function mk(class, props, parent)
	local inst = Instance.new(class)
	for k, v in pairs(props) do
		inst[k] = v
	end
	inst.Parent = parent
	return inst
end

local KIND_COLOR = {
	SYS = C.GRAY,
	JOIN = C.GREEN,
	LEAVE = C.GRAY,
	ALERT = C.RED,
	INTEL = C.LBLUE,
	BUY = C.GOLD,
	OPS = C.AMBER,
}

-- SETTINGS: flipped by the toggle rows in the SETTINGS tab
local SETTINGS = {
	alertSound = true,
	autoScroll = true,
	timestamps = true,
	showJoins = true,
}

-- alert ping: rbxasset:// sounds ship with the client, so this never 404s
local beep = Instance.new("Sound")
beep.SoundId = "rbxasset://sounds/electronicpingshort.wav"
beep.Volume = 0.4

--==========================================================================
-- BUTTON STYLING + HOVER
--==========================================================================
local function styleBtn(b, accent)
	mk("UICorner", { CornerRadius = UDim.new(0, 8) }, b)
	mk("UIStroke", { Color = accent, Thickness = 1, Transparency = 0.35 }, b)
	local base = b.BackgroundColor3
	local hover = TweenInfo.new(0.12)
	b.MouseEnter:Connect(function()
		TweenService:Create(b, hover, { BackgroundColor3 = accent, TextColor3 = C.WHITE }):Play()
	end)
	b.MouseLeave:Connect(function()
		TweenService:Create(b, hover, { BackgroundColor3 = base }):Play()
	end)
	return b
end

--==========================================================================
-- GUI SHELL
--==========================================================================
local gui = mk("ScreenGui", {
	Name = "INA_SECURITY",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, player:WaitForChild("PlayerGui"))

local main = mk("Frame", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Size = UDim2.new(0.7, 0, 0.7, 0),
	Position = UDim2.new(0.5, 0, 0.55, 0),
	BackgroundColor3 = C.BG,
	BackgroundTransparency = 0.25,
	BorderSizePixel = 0,
}, gui)
mk("UICorner", { CornerRadius = UDim.new(0, 10) }, main)
mk("UIStroke", { Color = C.BLUE, Thickness = 1.5, Transparency = 0.2 }, main)

local titleBar = mk("Frame", {
	Size = UDim2.new(1, 0, 0, 38),
	BackgroundColor3 = C.TOPBAR,
	BackgroundTransparency = 0,
	BorderSizePixel = 0,
}, main)
mk("UICorner", { CornerRadius = UDim.new(0, 10) }, titleBar)
mk("UIStroke", { Color = C.BLUE, Thickness = 1, Transparency = 0.4 }, titleBar)

mk("TextLabel", {
	Size = UDim2.new(1, -80, 1, 0),
	Position = UDim2.fromOffset(14, 0),
	BackgroundTransparency = 1,
	TextColor3 = C.WHITE,
	Font = F_HEAD,
	TextSize = 16,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "INA_Security System  v2.1",
}, titleBar)
mk("TextLabel", {
	Size = UDim2.new(0, 200, 1, 0),
	Position = UDim2.new(1, -280, 0, 0),
	BackgroundTransparency = 1,
	TextColor3 = C.LBLUE,
	Font = F_BODY,
	TextSize = 12,
	TextXAlignment = Enum.TextXAlignment.Right,
	Text = "INA_Security admin console",
}, titleBar)

local btnMin = mk("TextButton", {
	Size = UDim2.fromOffset(28, 26),
	Position = UDim2.new(1, -36, 0, 6),
	BackgroundColor3 = C.PANEL,
	TextColor3 = C.WHITE,
	Font = F_BODY,
	TextSize = 16,
	Text = "-",
	BorderSizePixel = 0,
}, titleBar)
styleBtn(btnMin, C.BLUE)

local body = mk("Frame", {
	Size = UDim2.new(1, 0, 1, -38),
	Position = UDim2.new(0, 0, 0, 38),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
}, main)

-- announcement banner (server "announce <text>" command)
local banner = mk("TextLabel", {
	Size = UDim2.new(1, -16, 0, 30),
	Position = UDim2.new(0, 8, 0, 8),
	BackgroundColor3 = C.TOPBAR,
	BackgroundTransparency = 0,
	TextColor3 = C.WHITE,
	Font = F_HEAD,
	TextSize = 15,
	TextXAlignment = Enum.TextXAlignment.Center,
	Text = "",
	Visible = false,
	BorderSizePixel = 0,
}, body)
mk("UICorner", { CornerRadius = UDim.new(0, 8) }, banner)

-- status strip: fps + mem only (job id + uptime removed in v2.1)
local status = mk("Frame", {
	Size = UDim2.new(1, 0, 0, 22),
	BackgroundColor3 = C.BG,
	BorderSizePixel = 0,
	BackgroundTransparency = 1,
}, body)
local statsLbl = mk("TextLabel", {
	Size = UDim2.new(1, -16, 0, 18),
	Position = UDim2.fromOffset(8, 0),
	BackgroundTransparency = 1,
	TextColor3 = C.WHITE,
	Font = F_BODY,
	TextSize = 12,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "fps -- | mem --MB | plrs 0 | alerts 0",
}, status)

-- tabs: FEED / PLAYERS / SETTINGS  (ALERTS removed - alerts flow in FEED)
local tabRow = mk("Frame", {
	Size = UDim2.new(1, 0, 0, 30),
	Position = UDim2.new(0, 0, 0, 24),
	BackgroundColor3 = C.BG,
	BackgroundTransparency = 1,
}, body)
local tabNames = { "FEED", "PLAYERS", "SETTINGS" }
local tabs = {}
for i, name in ipairs(tabNames) do
	local b = mk("TextButton", {
		Size = UDim2.new(1 / #tabNames, -6, 1, -6),
		Position = UDim2.new((i - 1) / #tabNames, 4, 0, 2),
		BackgroundColor3 = C.PANEL,
		TextColor3 = C.GRAY,
		Font = F_BODY,
		TextSize = 13,
		Text = name,
		BorderSizePixel = 0,
	}, tabRow)
	styleBtn(b, C.BLUE)
	tabs[name] = b
end

local pages = {}
for _, name in ipairs(tabNames) do
	local sf = mk("ScrollingFrame", {
		Size = UDim2.new(1, -8, 1, -100),
		Position = UDim2.new(0, 4, 0, 58),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		ScrollBarImageColor3 = C.BLUE,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Visible = (name == "FEED"),
	}, body)
	pages[name] = sf
end

-- sysops prompt
local prompt = mk("Frame", {
	Size = UDim2.new(1, -30, 0, 28),
	Position = UDim2.new(0, 4, 1, -32),
	BackgroundColor3 = C.PANEL,
	BorderSizePixel = 0,
}, body)
mk("UICorner", { CornerRadius = UDim.new(0, 8) }, prompt)
mk("UIStroke", { Color = C.BLUE, Thickness = 1, Transparency = 0.3 }, prompt)
mk("TextLabel", {
	Size = UDim2.new(0, 66, 1, 0),
	Position = UDim2.fromOffset(10, 0),
	BackgroundTransparency = 1,
	TextColor3 = C.BLUE,
	Font = F_HEAD,
	TextSize = 13,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "sysops >",
}, prompt)
local cmdBar = mk("TextBox", {
	Size = UDim2.new(1, -92, 1, 0),
	Position = UDim2.fromOffset(80, 0),
	BackgroundTransparency = 1,
	TextColor3 = C.WHITE,
	Font = F_MONO,
	TextSize = 13,
	PlaceholderText = "type  help  for commands",
	PlaceholderColor3 = C.GRAY,
	Text = "",
	ClearTextOnFocus = false,
	TextXAlignment = Enum.TextXAlignment.Left,
}, prompt)

local function ensureLayout(sf)
	if not sf:FindFirstChildOfClass("UIListLayout") then
		mk("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }, sf)
	end
end
for _, sf in pairs(pages) do
	ensureLayout(sf)
end

-- forward declaration: SETTINGS tab's clear button calls this, and the
-- function body arrives in BEHAVIOR below
local addLine

--==========================================================================
-- SETTINGS TAB
--==========================================================================
local settingsOrder = 0
local function settingsRow(parent, height)
	settingsOrder += 1
	local row = mk("Frame", {
		Size = UDim2.new(1, -8, 0, height or 36),
		BackgroundColor3 = C.PANEL,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		LayoutOrder = settingsOrder,
	}, parent)
	mk("UICorner", { CornerRadius = UDim.new(0, 8) }, row)
	mk("UIStroke", { Color = C.BLUE, Thickness = 1, Transparency = 0.6 }, row)
	return row
end

local function makeToggle(parent, label, key)
	local row = settingsRow(parent)
	mk("TextLabel", {
		Size = UDim2.new(1, -90, 1, 0),
		Position = UDim2.fromOffset(12, 0),
		BackgroundTransparency = 1,
		TextColor3 = C.WHITE,
		Font = F_BODY,
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = label,
	}, row)
	local btn = mk("TextButton", {
		Size = UDim2.fromOffset(56, 22),
		Position = UDim2.new(1, -66, 0.5, -11),
		BackgroundColor3 = C.GREEN,
		TextColor3 = C.BG,
		Font = F_HEAD,
		TextSize = 12,
		Text = "ON",
		BorderSizePixel = 0,
	}, row)
	styleBtn(btn, C.BLUE)
	local function refresh()
		local on = SETTINGS[key]
		btn.Text = on and "ON" or "OFF"
		btn.BackgroundColor3 = on and C.GREEN or C.GRAY
	end
	btn.MouseButton1Click:Connect(function()
		SETTINGS[key] = not SETTINGS[key]
		refresh()
	end)
	refresh()
	return row
end

do
	local page = pages.SETTINGS
	mk("TextLabel", {
		Size = UDim2.new(1, -8, 0, 24),
		BackgroundTransparency = 1,
		TextColor3 = C.LBLUE,
		Font = F_BODY,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		LayoutOrder = 0,
		Text = "Panel preferences - saved for this session",
	}, page)

	makeToggle(page, "Alert ping sound", "alertSound")
	makeToggle(page, "Auto-scroll the feed", "autoScroll")
	makeToggle(page, "Show timestamps", "timestamps")
	makeToggle(page, "Show JOIN / LEAVE lines", "showJoins")

	local row = settingsRow(page)
	local btn = mk("TextButton", {
		Size = UDim2.fromOffset(110, 24),
		Position = UDim2.new(1, -122, 0.5, -12),
		BackgroundColor3 = C.RED,
		TextColor3 = C.WHITE,
		Font = F_HEAD,
		TextSize = 12,
		Text = "CLEAR FEED",
		BorderSizePixel = 0,
	}, row)
	styleBtn(btn, C.RED)
	btn.MouseButton1Click:Connect(function()
		pages.FEED:ClearAllChildren()
		ensureLayout(pages.FEED)
		addLine(pages.FEED, "[sys] feed cleared", C.GRAY)
	end)
	mk("TextLabel", {
		Size = UDim2.new(1, -140, 1, 0),
		Position = UDim2.fromOffset(12, 0),
		BackgroundTransparency = 1,
		TextColor3 = C.WHITE,
		Font = F_BODY,
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "Wipe the feed on this screen",
	}, row)

	mk("TextLabel", {
		Size = UDim2.new(1, -8, 0, 40),
		BackgroundTransparency = 1,
		TextColor3 = C.GRAY,
		Font = F_BODY,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = true,
		LayoutOrder = settingsOrder + 10,
		Text = "RightCtrl toggles this window. Console: 'clear' or 'cls' also wipes "
			.. "the feed. External systems register feed kinds and commands via the "
			.. "server's shared.* plugin API - they appear here automatically.",
	}, page)
end

--==========================================================================
-- BEHAVIOR
--==========================================================================
local alertCount = 0
local lastFpsShown, lastMemShown = 0, 0
local rowLabels = {} -- [playerName] = { main = lbl, detail = lbl }
local rosterInfo = {} -- [playerName] = latest roster row

local function selectTab(name)
	for n, sf in pairs(pages) do
		sf.Visible = (n == name)
	end
	for n, b in pairs(tabs) do
		b.TextColor3 = (n == name) and C.WHITE or C.GRAY
	end
end
for n, b in pairs(tabs) do
	b.MouseButton1Click:Connect(function()
		selectTab(n)
	end)
end
selectTab("FEED")

local function showBanner(text)
	banner.Text = tostring(text)
	banner.Visible = true
	banner.TextTransparency = 0
	banner.BackgroundTransparency = 0
	task.delay(4, function()
		local t = TweenService:Create(banner, TweenInfo.new(0.6), { TextTransparency = 1, BackgroundTransparency = 1 })
		t.Completed:Connect(function()
			banner.Visible = false
		end)
		t:Play()
	end)
end

local function nearBottom(sf)
	return sf.CanvasPosition.Y + sf.AbsoluteSize.Y >= (sf.AbsoluteCanvasSize.Y - 60)
end

addLine = function(sf, text, color)
	if #sf:GetChildren() > 400 then
		sf:ClearAllChildren()
		ensureLayout(sf)
	end
	local stick = nearBottom(sf)
	if not SETTINGS.autoScroll then
		stick = false
	end
	mk("TextLabel", {
		Size = UDim2.new(1, -8, 0, 16),
		BackgroundTransparency = 1,
		TextColor3 = color or C.WHITE,
		Font = F_MONO,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Text = text,
	}, sf)
	if stick then
		task.defer(function()
			sf.CanvasPosition = Vector2.new(0, math.max(0, sf.AbsoluteCanvasSize.Y))
		end)
	end
end

local function renderEntry(entry)
	local color = KIND_COLOR[entry.k] or C.WHITE
	if (entry.k == "JOIN" or entry.k == "LEAVE") and not SETTINGS.showJoins then
		return
	end
	local line
	if SETTINGS.timestamps then
		line = ("[%s][%-5s] %s"):format(entry.t, entry.k, entry.m)
	else
		line = ("[%-5s] %s"):format(entry.k, entry.m)
	end
	addLine(pages.FEED, line, color)
	if entry.k == "ALERT" then
		alertCount += 1
		statsLbl.Text = ("fps %d | mem %dMB | plrs %d | alerts %d"):format(
			lastFpsShown or 0,
			lastMemShown or 0,
			#Players:GetPlayers(),
			alertCount
		)
		if SETTINGS.alertSound then
			SoundService:PlayLocalSound(beep)
		end
	end
end

--==========================================================================
-- PLAYER CARDS (dossier details in the boxed row)
--==========================================================================
local function playerRow(plr)
	local row = mk("Frame", {
		Size = UDim2.new(1, -8, 0, 66),
		BackgroundColor3 = C.PANEL,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
	}, pages.PLAYERS)
	mk("UICorner", { CornerRadius = UDim.new(0, 8) }, row)
	mk("UIStroke", { Color = C.BLUE, Thickness = 1, Transparency = 0.6 }, row)

	mk("TextLabel", {
		Size = UDim2.new(0, 300, 0, 18),
		Position = UDim2.fromOffset(10, 3),
		BackgroundTransparency = 1,
		TextColor3 = C.WHITE,
		Font = F_BODY,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = ("%s"):format(plr.Name),
	}, row)

	local mainLbl = mk("TextLabel", {
		Size = UDim2.new(1, -320, 0, 16),
		Position = UDim2.fromOffset(10, 22),
		BackgroundTransparency = 1,
		TextColor3 = C.LBLUE,
		Font = F_MONO,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Text = ("id %d | 0m"):format(plr.UserId),
	}, row)
	local detailLbl = mk("TextLabel", {
		Size = UDim2.new(1, -20, 0, 16),
		Position = UDim2.fromOffset(10, 42),
		BackgroundTransparency = 1,
		TextColor3 = C.GRAY,
		Font = F_MONO,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Text = "chat ? | premium ? | badge ? | age ?d",
	}, row)
	rowLabels[plr.Name] = { main = mainLbl, detail = detailLbl }

	local function act(label, action, accent, xOff, yOff)
		local b = mk("TextButton", {
			Size = UDim2.fromOffset(54, 19),
			BackgroundColor3 = C.BG,
			TextColor3 = accent,
			Font = F_BODY,
			TextSize = 11,
			Text = label,
			BorderSizePixel = 0,
			Position = UDim2.new(1, xOff, 0, yOff),
		}, row)
		styleBtn(b, accent)
		b.MouseButton1Click:Connect(function()
			net:FireServer(action, plr.Name)
		end)
		return b
	end
	act("BRING", "bring", C.GREEN, -62, 3)
	act("GOTO", "goto", C.AMBER, -122, 3)
	act("KICK", "kick", C.RED, -62, 25)

	local specBtn = act("SPEC", "spec", C.LBLUE, -122, 25)
	specBtn.MouseButton1Click:Connect(function()
		local hum = plr.Character and plr.Character:FindFirstChildOfClass("Humanoid")
		local myHum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		if not hum or not workspace.CurrentCamera then
			return
		end
		if specBtn.Text == "SPEC" then
			workspace.CurrentCamera.CameraSubject = hum
			specBtn.Text = "UNSPEC"
		else
			if myHum then
				workspace.CurrentCamera.CameraSubject = myHum
			end
			specBtn.Text = "SPEC"
		end
	end)
end

local function refreshCard(name)
	local card = rowLabels[name]
	local r = rosterInfo[name]
	if not card or not r then
		return
	end
	card.main.Text = ("id %d | team %s | %dm | %s"):format(
		tonumber(r.id) or 0,
		tostring(r.t),
		tonumber(r.m) or 0,
		tostring(r.z or "-")
	)
	card.detail.Text = ("chat %s | premium %s | badge %s | age %dd"):format(
		tostring(r.chat),
		tostring(r.prem),
		tostring(r.ver),
		tonumber(r.age) or 0
	)
end

local function rebuildPlayers()
	pages.PLAYERS:ClearAllChildren()
	ensureLayout(pages.PLAYERS)
	rowLabels = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		playerRow(plr)
	end
	for name in pairs(rosterInfo) do
		refreshCard(name)
	end
end
Players.PlayerAdded:Connect(rebuildPlayers)
Players.PlayerRemoving:Connect(rebuildPlayers)
task.spawn(rebuildPlayers)

-- boot sequence
task.spawn(function()
	local boot = {
		"INA_Security v2.1 :: initializing panel...",
		"hooking player events ..................... OK",
		"hooking remotes ........................... OK",
		"dossier builder (chat/premium/badge) ...... OK",
		"purchase monitor + DataStore .............. OK",
		"movement anomaly detector ................ ARMED",
		"remote spam detector ..................... ARMED",
		"sysops stats tap (fps/mem) ............... ARMED",
		"GUI-scan tripwire (all clients) .......... ARMED",
		"heartbeat ................. SILENT unless suspicious",
		"plugin API (feed kinds + commands) ........ OPEN",
		"clock .............................. IST (+05:30)",
		"panel locked to ADMINS list ............. LOCKED",
	}
	for _, b in ipairs(boot) do
		addLine(pages.FEED, "[boot] " .. b, C.GRAY)
		task.wait(0.1)
	end
	net:FireServer("history")
end)

--==========================================================================
-- NETWORK
--==========================================================================

net.OnClientEvent:Connect(function(payload)
	if typeof(payload) ~= "table" then
		return
	end

	if payload.history then
		for _, entry in ipairs(payload.history) do
			renderEntry(entry)
		end
		addLine(pages.FEED, "[boot] history replayed :: " .. tostring(#payload.history) .. " lines", C.GRAY)
	elseif payload.k then
		renderEntry(payload)
	elseif payload.roster then
		rosterInfo = {}
		for _, r in ipairs(payload.roster) do
			rosterInfo[r.n] = r
			refreshCard(r.n)
		end
	elseif payload.stats then
		lastFpsShown = tonumber(payload.stats.fps) or 0
		lastMemShown = tonumber(payload.stats.mem) or 0
		statsLbl.Text = ("fps %d | mem %dMB | plrs %d | alerts %d"):format(
			lastFpsShown,
			lastMemShown,
			tonumber(payload.stats.plrs) or #Players:GetPlayers(),
			alertCount
		)
	elseif payload.announce then
		showBanner(payload.announce)
	end
end)

--==========================================================================
-- SYSOPS COMMAND BAR
--==========================================================================
cmdBar.FocusLost:Connect(function(enterPressed)
	if not enterPressed then
		return
	end
	local text = cmdBar.Text:gsub("^%s+", ""):gsub("%s+$", "")
	cmdBar.Text = ""
	if text == "" then
		return
	end

	local lowered = text:lower()
	if lowered == "clear" or lowered == "cls" then
		pages.FEED:ClearAllChildren()
		ensureLayout(pages.FEED)
		addLine(pages.FEED, "[sys] feed cleared", C.GRAY)
		return
	end

	addLine(pages.FEED, ("[OPS  ] > %s"):format(text), C.AMBER)
	net:FireServer("cmd", text)
end)

--==========================================================================
-- WINDOW CHROME: drag + resize + minimize + hotkey
--==========================================================================
local dragging, dragStart, startPos
titleBar.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = true
		dragStart = input.Position
		startPos = main.Position
	end
end)
titleBar.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = false
	end
end)

local grip = mk("TextButton", {
	Size = UDim2.fromOffset(18, 18),
	Position = UDim2.new(1, -24, 1, -24),
	BackgroundColor3 = C.BLUE,
	BackgroundTransparency = 0.35,
	TextColor3 = C.WHITE,
	Font = F_BODY,
	TextSize = 11,
	Text = "◢",
	BorderSizePixel = 0,
	Active = true,
}, main)
mk("UICorner", { CornerRadius = UDim.new(0, 4) }, grip)

local resizing, resizeStart, startSizePx
grip.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		resizing = true
		resizeStart = input.Position
		startSizePx = main.AbsoluteSize
	end
end)
grip.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		resizing = false
	end
end)

local MIN_W, MIN_H = 420, 300
local prevSize = main.Size
local minimized = false

UIS.InputChanged:Connect(function(input)
	local isMove = input.UserInputType == Enum.UserInputType.MouseMovement
		or input.UserInputType == Enum.UserInputType.Touch
	if not isMove then
		return
	end

	if dragging then
		local delta = input.Position - dragStart
		main.Position =
			UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
	elseif resizing and not minimized then
		local delta = input.Position - resizeStart
		local w = math.clamp(startSizePx.X + delta.X, MIN_W, 1600)
		local h = math.clamp(startSizePx.Y + delta.Y, MIN_H, 1000)
		main.Size = UDim2.fromOffset(w, h)
	end
end)

btnMin.Activated:Connect(function()
	minimized = not minimized
	body.Visible = not minimized
	grip.Visible = not minimized
	if minimized then
		prevSize = main.Size
		main.Size = UDim2.fromOffset(320, 38)
	else
		main.Size = prevSize
	end
	btnMin.Text = minimized and "+" or "-"
end)

UIS.InputBegan:Connect(function(input, gameProcessed)
	if not gameProcessed and input.KeyCode == Enum.KeyCode.RightControl then
		gui.Enabled = not gui.Enabled
	end
end)
