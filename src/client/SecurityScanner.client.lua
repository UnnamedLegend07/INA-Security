--[[
	INA_SECURITY :: SCANNER v2.2  - public release
	Where: StarterPlayer > StarterPlayerScripts (LocalScript) - runs for
	       EVERY player, creator included.
	What: executor tripwire + warn popup + announce receiver.

	HONEST LIMITS - read this before trusting any anti-cheat claim:
	- Executors themselves (Delta, Hydrogen, Codex, Fluxus, Arceus X,
	  Xeno...) CANNOT be seen from a game script. They inject outside the
	  Lua VM and their menus hide in CoreGui, which no normal script can
	  read. Anyone selling "executor detection" is selling noise.
	- What IS catchable:
	  1. Script-hub GUIs that touch PlayerGui (sloppy loadstrings) - named
	     sweep below, tuned to the 2026 executor/hub landscape.
	  2. Input consumed by GUIs that are NOT in PlayerGui (CoreGui leak).
	     KNOWN FALSE POSITIVES (DevForum-confirmed): Roblox's own music,
	     party and avatar menus eat clicks with nothing under the cursor
	     in PlayerGui. So this is a COUNTER, not a per-click alarm: only a
	     sustained burst gets reported.
	  3. Behaviour (speed / teleport / noclip / remote spam) - server side
	     in the main script.
	- An exploiter can delete this LocalScript, rename their GUIs, or
	  parent everything to gethui(). Tripwire, not a wall.
	- NOTE FOR THE PUBLIC REPO: this file IS the detection logic. People
	  who read it can evade the name list. Keep the server thresholds
	  private (see README) and treat the name sweep as the weakest layer.
]]

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local Camera = workspace.CurrentCamera

local player = Players.LocalPlayer
local net = RS:WaitForChild("INA_SECURITY_NET", 30)
if not net then
	return
end

--==========================================================================
-- 1) NAME SWEEP :: script hubs + executor UIs that touch PlayerGui
-- Strong fragments only: a false alarm on a legit UI name poisons the
-- feed. Kept current for 2026: Delta / Hydrogen / Codex / Fluxus /
-- Arceus X (mobile), Xeno / Volt / Velocity (PC), plus the classic hubs.
-- Ones that could collide with normal words ("wave", "swift") are
-- commented - uncomment for your own game if your GUIs never use them.
--==========================================================================
local SUSPICIOUS = {
	-- executors / injector UIs
	"delta",
	"hydrogen",
	"codex",
	"fluxus",
	"arceus x",
	"arceusx",
	"xeno",
	"volt",
	"velocity",
	"solara",
	"nihon",
	"evon",
	"vega x",
	"trigon",
	"krnl",
	"jjsploit",
	"wearedevs",
	"synapse",
	"script-ware",
	"scriptware",
	"aviator",
	"cryptic",
	-- hubs & tooling
	"infinite yield",
	"dark dex",
	"dex explorer",
	"dexexplorer",
	"remote spy",
	"remotespy",
	"remote spy ui",
	"executor",
	"exploit gui",
	"cheat gui",
	"bypass gui",
	"aimbot",
	"wallhack",
	"fly gui",
	"esp gui",
	"hitbox expander",
	-- "wave", "swift", "volt ui",  -- risky words, uncomment if safe
}

local reported = {}

local function looksSuspicious(name)
	local n = name:lower()
	for _, frag in ipairs(SUSPICIOUS) do
		if n:find(frag, 1, true) then
			return true
		end
	end
	return false
end

local function report(label, inst)
	if reported[inst] then
		return
	end
	reported[inst] = true
	net:FireServer("scan_report", ("%s :: %q (%s)"):format(label, inst.Name, inst.ClassName))
end

local function watchPlayerGui()
	local pg = player:WaitForChild("PlayerGui", 30)
	if not pg then
		return
	end

	for _, inst in ipairs(pg:GetDescendants()) do
		if inst.Name and looksSuspicious(inst.Name) then
			report("sweep", inst)
		end
	end

	pg.DescendantAdded:Connect(function(inst)
		if inst.Name and looksSuspicious(inst.Name) then
			report("live", inst)
		end
	end)
end
task.spawn(watchPlayerGui)

--==========================================================================
-- 2) COREGUI INPUT LEAK :: clicks/touches the game cannot attribute
-- A click that Roblox marked "processed" (gameProcessed = true) but where
-- GetGuiObjectsAtPosition finds NOTHING in PlayerGui means some layer we
-- cannot see ate the click: executor menu, or Roblox's own music/party
-- menus (false positives, see header). So we COUNT, never alarm per
-- click, and only report a sustained burst. One honest number, one log.
--==========================================================================
local COREGUI_BURST = 30 -- hits inside the window before reporting
local COREGUI_WINDOW = 45 -- seconds
local coreGuiHits = 0

local function guiHitCount(x, y)
	local ok, objs = pcall(function()
		return Camera:GetGuiObjectsAtPosition(x, y)
	end)
	if not ok or type(objs) ~= "table" then
		return -1
	end
	return #objs
end

UIS.InputBegan:Connect(function(input, gameProcessed)
	if not gameProcessed then
		return
	end
	local pos = input.Position
	if not pos then
		return
	end
	-- -1 = the position query failed: stay silent rather than guess
	if guiHitCount(pos.X, pos.Y) == 0 then
		coreGuiHits += 1
	end
end)

task.spawn(function()
	while true do
		task.wait(COREGUI_WINDOW)
		if coreGuiHits >= COREGUI_BURST then
			net:FireServer(
				"scan_report",
				("coregui-input :: %d unattributed clicks in %ds (executor menu or Roblox menus)"):format(
					coreGuiHits,
					COREGUI_WINDOW
				)
			)
		end
		coreGuiHits = 0
	end
end)

--==========================================================================
-- 3) WARN POPUP + ANNOUNCEMENTS
-- The admin panel quits for non-admins, so THIS script is the receiver
-- every player has. `warn <name> <reason>` fires the popup at the target;
-- `announce <text>` shows a top banner for everyone (admins already get
-- the banner from their panel, so it's skipped there).
--==========================================================================
local TweenService = game:GetService("TweenService")

local function mk(class, props, parent)
	local inst = Instance.new(class)
	for k, v in pairs(props) do
		inst[k] = v
	end
	inst.Parent = parent
	return inst
end

local function showWarn(info)
	local n = tonumber(info.n) or 1
	local reason = tostring(info.reason or "(no reason given)")

	local wgui = mk("ScreenGui", {
		Name = "INA_SECURITY_WARN",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 1000,
	}, player:WaitForChild("PlayerGui"))

	local shade = mk("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
	}, wgui)

	local box = mk("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(430, 240),
		BackgroundColor3 = Color3.fromRGB(26, 10, 12),
		BorderSizePixel = 0,
	}, shade)
	mk("UICorner", { CornerRadius = UDim.new(0, 12) }, box)
	mk("UIStroke", { Color = Color3.fromRGB(255, 92, 92), Thickness = 2 }, box)

	mk("TextLabel", {
		Size = UDim2.new(1, -24, 0, 34),
		Position = UDim2.fromOffset(12, 10),
		BackgroundTransparency = 1,
		TextColor3 = Color3.fromRGB(255, 92, 92),
		Font = Enum.Font.GothamBold,
		TextSize = 22,
		TextXAlignment = Enum.TextXAlignment.Center,
		Text = "OFFICIAL WARNING",
	}, box)

	mk("TextLabel", {
		Size = UDim2.new(1, -48, 0, 100),
		Position = UDim2.fromOffset(24, 52),
		BackgroundTransparency = 1,
		TextColor3 = Color3.fromRGB(240, 235, 235),
		Font = Enum.Font.GothamMedium,
		TextSize = 16,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		Text = ("Warning #%d issued by the server administration.\n\nReason: %s"):format(n, reason),
	}, box)

	mk("TextLabel", {
		Size = UDim2.new(1, -48, 0, 30),
		Position = UDim2.fromOffset(24, 150),
		BackgroundTransparency = 1,
		TextColor3 = Color3.fromRGB(170, 150, 150),
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		Text = "Repeated rule-breaking can lead to a kick or ban.",
	}, box)

	local ok = mk("TextButton", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -14),
		Size = UDim2.fromOffset(130, 34),
		BackgroundColor3 = Color3.fromRGB(255, 92, 92),
		TextColor3 = Color3.new(1, 1, 1),
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		Text = "I UNDERSTAND",
		BorderSizePixel = 0,
	}, box)
	mk("UICorner", { CornerRadius = UDim.new(0, 8) }, ok)

	local ping = Instance.new("Sound")
	ping.SoundId = "rbxasset://sounds/electronicpingshort.wav"
	ping.Volume = 0.5
	ping.Parent = wgui
	ping:Play()

	local function dismiss()
		wgui:Destroy()
	end
	ok.MouseButton1Click:Connect(dismiss)
	task.delay(20, function()
		if wgui.Parent then
			wgui:Destroy()
		end
	end)
end

local function showAnnounce(text)
	local pg = player:FindFirstChild("PlayerGui")
	if not pg then
		return
	end
	if pg:FindFirstChild("INA_SECURITY") then
		return
	end -- panel already shows it

	local agui = mk("ScreenGui", {
		Name = "INA_SECURITY_ANNOUNCE",
		ResetOnSpawn = false,
		DisplayOrder = 900,
	}, pg)

	local bar = mk("TextLabel", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 12),
		Size = UDim2.new(0, 520, 0, 34),
		BackgroundColor3 = Color3.fromRGB(18, 45, 92),
		TextColor3 = Color3.new(1, 1, 1),
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Center,
		Text = tostring(text),
		BorderSizePixel = 0,
	}, agui)
	mk("UICorner", { CornerRadius = UDim.new(0, 8) }, bar)

	task.delay(6, function()
		if agui.Parent then
			local t = TweenService:Create(bar, TweenInfo.new(0.6), { TextTransparency = 1, BackgroundTransparency = 1 })
			t.Completed:Connect(function()
				agui:Destroy()
			end)
			t:Play()
		end
	end)
end

net.OnClientEvent:Connect(function(payload)
	if typeof(payload) ~= "table" then
		return
	end
	if payload.warned then
		showWarn(payload.warned)
	end
	if payload.announce then
		showAnnounce(payload.announce)
	end
end)
