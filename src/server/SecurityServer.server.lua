--[[
	INA_SECURITY :: SERVER v2.1  - public release
	Where: ServerScriptService (regular Script)
	What: surveillance + sysops collector - NO CHAT.
	      v2.1: ADMINS LIST (panel + actions only for listed UserIds, not
	            "one creator"), heartbeat is SILENT unless something
	            suspicious happened (alerts, fps floor, memory ceiling),
	            dossier details ride the roster to the panel, GUI-scan
	            reports accepted from any player (rate-limited), and the
	            dev-connect API grew: other scripts can log to the feed
	            and register commands (Adonis bridge template included).
	      v2.0: open custom-command registry, warn/freeze/lock/announce,
	            per-player alert cooldown.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")
local MarketplaceService = game:GetService("MarketplaceService")
local DataStoreService = game:GetService("DataStoreService")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")
local StatsService = game:GetService("Stats")
local LocalizationService = game:GetService("LocalizationService")

--==========================================================================
-- CONFIG
--==========================================================================
-- WHO GETS THE PANEL / ACTIONS. Add a teammate's UserId on its own line.
-- Nothing here is "creator rank" anymore - this list IS the permission.
local ADMINS = {
	[7965514963] = true, -- pro2021gaming0 -- put your own UserId(s) here
	-- [1234567890] = true,  -- teammate
}

local NET_NAME = "INA_SECURITY_NET"
local MAX_HISTORY = 500
local SPEED_THRESHOLD = 92
local TP_THRESHOLD = 300
local NOCLIP_MIN_DIST = 16
local REMOTE_SPAM = 55
local HEARTBEAT_SECS = 60
local _ROSTER_SECS = 30
local STATS_SECS = 5
local ALERT_COOLDOWN = 10
local SCAN_REPORT_SECS = 5 -- max one GUI-scan log per player per 5s
local TZ_OFFSET_SECS = 5.5 * 3600 -- IST (UTC+05:30, no DST in India)

-- HEARTBEAT: silent unless suspicious. It surfaces ONLY when the last
-- window had alerts, or server stress crossed a line. A quiet healthy
-- server stays quiet.
local HEARTBEAT_SUSPICIOUS_ONLY = true
local FPS_FLOOR = 12 -- below this the server is struggling
local MEM_CEILING = 3000 -- MB; above this something is leaking

-- Countries mapped to a named timezone for the roster label.
local COUNTRY_TZ = {
	IN = "IST",
	-- BD = "BST", NP = "NPT",  -- extend if you like
}

-- Gamepasses to check on every join: [gamepassId] = "DisplayName"
local GAMEPASSES = {
	-- [123456789] = "VIP Access";
}
--==========================================================================

-- DataStore name kept from v1.4.1 ON PURPOSE: renaming it would orphan
-- every "lastPurchase" record already saved.
local store = nil
pcall(function()
	store = DataStoreService:GetDataStore("INA_WATCHDOG_STORE_v1")
end)

local net = Instance.new("RemoteEvent")
net.Name = NET_NAME
net.Parent = ReplicatedStorage

local history = {}
local startClock = os.clock()
local startWall = os.time()
local joinClock = {}
local remoteCounts = {}
local lastPos = {}
local lastFps = 0
local lastMem = 0
local countries = {}
local warnings = {}
local frozen = {}
local lastAlertAt = {}
local dossierData = {} -- [playerName] = { chat, premium, verified }
local lastScanAt = {} -- [player] = os.clock() of last GUI-scan log
local serverLocked = false
local alertsSinceHeartbeat = 0

local function isAdmin(plr)
	return plr ~= nil and ADMINS[plr.UserId] == true
end

local function stamp()
	local ok, s = pcall(function()
		return os.date("!%H:%M:%S", os.time() + TZ_OFFSET_SECS)
	end)
	return ok and s or "??:??:??"
end

local function log(kind, msg)
	local entry = { t = stamp(), k = kind, m = msg }
	table.insert(history, entry)
	if #history > MAX_HISTORY then
		table.remove(history, 1)
	end
	net:FireAllClients(entry)
end

-- DEV-CONNECT API #1: any server script can tap the feed with any kind.
-- Unknown kinds render in the panel as plain white - they still show.
--   shared.INA_SECURITY_LOG("GUN",  "M1 fired by pro2021gaming0")
--   shared.INA_SECURITY_LOG("WX",   "storm started over the map")
shared.INA_SECURITY_LOG = log

-- One rate-limit for every detector. Without it, a speed-runner prints
-- one ALERT line EVERY SECOND and buries the feed.
local function alert(plr, kind, msg)
	local now = os.clock()
	local bucket = lastAlertAt[plr]
	if bucket == nil then
		bucket = {}
		lastAlertAt[plr] = bucket
	end
	if bucket[kind] and (now - bucket[kind]) < ALERT_COOLDOWN then
		return
	end
	bucket[kind] = now
	alertsSinceHeartbeat += 1
	log("ALERT", msg)
end

local function fmtUp(secs)
	secs = math.floor(secs)
	local h = math.floor(secs / 3600)
	local m = math.floor((secs % 3600) / 60)
	local s = secs % 60
	if h > 0 then
		return ("%dh%02dm"):format(h, m)
	end
	return ("%dm%02ds"):format(m, s)
end

local function geoLabel(plr)
	local cc = countries[plr]
	if not cc then
		return "-"
	end
	return COUNTRY_TZ[cc] or cc
end

----------------------------------------------------------------------------
-- ROSTER (now carries dossier details for the panel's player cards)
----------------------------------------------------------------------------
local function fireRoster()
	local roster = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		local d = dossierData[plr.Name] or {}
		table.insert(roster, {
			n = plr.Name,
			t = plr.Team and plr.Team.Name or "-",
			m = joinClock[plr] and math.floor((os.clock() - joinClock[plr]) / 60) or 0,
			z = geoLabel(plr),
			id = plr.UserId,
			age = plr.AccountAge,
			chat = d.chat or "unknown",
			prem = d.premium or "unknown",
			ver = d.verified or "unknown",
		})
	end
	net:FireAllClients({ roster = roster })
end

----------------------------------------------------------------------------
-- GEO :: country lookup (LocalizationService, server-side)
----------------------------------------------------------------------------
local function geoLookup(plr)
	task.spawn(function()
		local ok, cc = pcall(function()
			return LocalizationService:GetCountryRegionForPlayerAsync(plr)
		end)
		if ok and type(cc) == "string" and #cc >= 2 then
			countries[plr] = cc
			local tzName = COUNTRY_TZ[cc]
			log("INTEL", ("GEO %s :: country=%s%s"):format(plr.Name, cc, tzName and (" (" .. tzName .. ")") or ""))
			fireRoster()
		end
	end)
end

----------------------------------------------------------------------------
-- DOSSIER (per-player intel on join)
-- Age group (13+/under-13) is NOT exposed by any Roblox API - account
-- age in days is the honest signal, everything else is guesswork.
----------------------------------------------------------------------------
local function yesno(v)
	if v == nil then
		return "unknown"
	end
	return v and "yes" or "no"
end

local function dossier(plr)
	local parts = {}

	local team = plr.Team and plr.Team.Name or "none"
	table.insert(parts, "team=" .. team)

	local ok, badge = pcall(function()
		return plr.HasVerifiedBadge
	end)
	local verified = ok and yesno(badge) or "unknown"
	table.insert(parts, "idVerified=" .. verified)

	local ok2, canChat = pcall(function()
		return TextChatService:CanUserChatAsync(plr.UserId)
	end)
	local chat = ok2 and yesno(canChat) or "unknown"
	table.insert(parts, "chatAllowed=" .. chat)

	local premium = yesno(plr.MembershipType == Enum.MembershipType.Premium)
	table.insert(parts, "premium=" .. premium)
	table.insert(parts, ("accountAge=%dd"):format(plr.AccountAge))

	if countries[plr] then
		table.insert(parts, ("country=%s (%s)"):format(countries[plr], geoLabel(plr)))
	end

	dossierData[plr.Name] = { chat = chat, premium = premium, verified = verified }

	if store then
		local ok3, data = pcall(function()
			return store:GetAsync("user_" .. plr.UserId)
		end)
		if ok3 and type(data) == "table" and data.lastPurchase then
			table.insert(
				parts,
				("lastPurchase=%s (%d R$)"):format(
					tostring(data.lastPurchase.name),
					tonumber(data.lastPurchase.robux) or 0
				)
			)
		else
			table.insert(parts, "lastPurchase=none")
		end
	end

	log("INTEL", ("DOSSIER %s :: %s"):format(plr.Name, table.concat(parts, " | ")))
	fireRoster()

	for id, label in pairs(GAMEPASSES) do
		task.spawn(function()
			local ok4, owns = pcall(function()
				return MarketplaceService:UserOwnsGamePassAsync(plr.UserId, id)
			end)
			if ok4 and owns then
				log("INTEL", ("OWNERSHIP %s :: owns gamepass %s"):format(plr.Name, label))
			end
		end)
	end
end

----------------------------------------------------------------------------
-- JOIN / LEAVE / TEAM CHANGES  (no chat)
----------------------------------------------------------------------------
local function hookPlayer(plr)
	if serverLocked and not isAdmin(plr) then
		log("SYS", ("LOCK :: refused join from %s (server locked)"):format(plr.Name))
		plr:Kick("[INA_Security] Server is locked - try again later")
		return
	end

	joinClock[plr] = os.clock()
	log("JOIN", ("CONNECT  %s | id=%d | accountAge=%dd"):format(plr.Name, plr.UserId, plr.AccountAge))

	geoLookup(plr)

	task.spawn(function()
		task.wait(3)
		dossier(plr)
	end)

	plr:GetPropertyChangedSignal("Team"):Connect(function()
		log("SYS", ("TEAM %s -> %s"):format(plr.Name, plr.Team and plr.Team.Name or "none"))
	end)
end

Players.PlayerAdded:Connect(hookPlayer)
for _, plr in ipairs(Players:GetPlayers()) do
	task.spawn(hookPlayer, plr)
end

Players.PlayerRemoving:Connect(function(plr)
	local mins = joinClock[plr] and math.floor((os.clock() - joinClock[plr]) / 60) or 0
	log("LEAVE", ("DISCONEC %s | id=%d | session=%dm"):format(plr.Name, plr.UserId, mins))
	joinClock[plr] = nil
	lastPos[plr] = nil
	lastAlertAt[plr] = nil
	lastScanAt[plr] = nil
	countries[plr] = nil
	dossierData[plr.Name] = nil
	frozen[plr.Name] = nil
end)

----------------------------------------------------------------------------
-- LIVE PURCHASES (developer products)
-- !! If your GUI shop already uses MarketplaceService.ProcessReceipt,
-- !! keep only ONE handler in the whole game - merge this into it.
----------------------------------------------------------------------------
MarketplaceService.ProcessReceipt = function(receiptInfo)
	local plr = Players:GetPlayerByUserId(receiptInfo.PlayerId)
	local name = "product " .. receiptInfo.ProductId
	local price = receiptInfo.CurrencySpent or 0

	pcall(function()
		local info = MarketplaceService:GetProductInfo(receiptInfo.ProductId, Enum.InfoType.Product)
		if info and info.Name then
			name = info.Name
		end
	end)

	log(
		"BUY",
		("PURCHASE %s bought %s (%d R$)"):format(
			plr and plr.Name or ("uid:" .. tostring(receiptInfo.PlayerId)),
			name,
			price
		)
	)

	if store then
		pcall(function()
			store:SetAsync("user_" .. receiptInfo.PlayerId, {
				lastPurchase = { name = name, robux = price, t = os.time() },
			})
		end)
	end

	return Enum.ProductPurchaseDecision.PurchaseGranted
end

----------------------------------------------------------------------------
-- MOVEMENT MONITOR (speed / teleport / noclip)
----------------------------------------------------------------------------
task.spawn(function()
	while true do
		task.wait(1)
		for _, plr in ipairs(Players:GetPlayers()) do
			if isAdmin(plr) then
				continue
			end
			local ch = plr.Character
			local root = ch and ch:FindFirstChild("HumanoidRootPart")
			local prev = lastPos[plr]
			if root and prev then
				local delta = root.Position - prev
				local dist = delta.Magnitude
				local humanoid = ch:FindFirstChildOfClass("Humanoid")
				local seated = humanoid and humanoid.SeatPart ~= nil

				if dist > TP_THRESHOLD then
					alert(plr, "teleport", ("[TELEPORT] %s jumped %.0f studs in one tick"):format(plr.Name, dist))
				elseif dist > SPEED_THRESHOLD and not seated then
					alert(plr, "speed", ("[SPEED]    %s moving %.0f studs/s (max legit ~24)"):format(plr.Name, dist))
				elseif dist > NOCLIP_MIN_DIST then
					local params = RaycastParams.new()
					params.FilterType = Enum.RaycastFilterType.Exclude
					params.FilterDescendantsInstances = { ch }
					local hit = workspace:Raycast(prev, delta, params)
					if hit then
						alert(
							plr,
							"noclip",
							("[NOCLIP?]  %s passed through %s"):format(plr.Name, hit.Instance:GetFullName())
						)
					end
				end
			end
			if root then
				lastPos[plr] = root.Position
			end
		end
	end
end)

----------------------------------------------------------------------------
-- REMOTE WATCH + SPAM
----------------------------------------------------------------------------
local function watchRemote(inst)
	if inst:IsA("RemoteEvent") then
		inst.OnServerEvent:Connect(function(plr)
			if isAdmin(plr) then
				return
			end
			remoteCounts[plr] = (remoteCounts[plr] or 0) + 1
		end)
	end
end

for _, inst in ipairs(game:GetDescendants()) do
	watchRemote(inst)
end
game.DescendantAdded:Connect(function(inst)
	if inst:IsA("RemoteEvent") then
		watchRemote(inst)
	end
end)

task.spawn(function()
	while true do
		task.wait(1)
		for plr, count in pairs(remoteCounts) do
			if count > REMOTE_SPAM then
				log("ALERT", ("[REMOTE-SPAM] %s fired remotes %d times/sec"):format(plr.Name, count))
			end
		end
		remoteCounts = {}
	end
end)

----------------------------------------------------------------------------
-- SYSOPS :: live server stats (fps / memory)
----------------------------------------------------------------------------
task.spawn(function()
	while true do
		local frames = 0
		local conn = RunService.Heartbeat:Connect(function()
			frames += 1
		end)
		task.wait(STATS_SECS)
		conn:Disconnect()

		lastFps = math.floor(frames / STATS_SECS + 0.5)
		local okM, mem = pcall(function()
			return math.floor(StatsService:GetTotalMemoryUsageMb())
		end)
		if okM and type(mem) == "number" then
			lastMem = mem
		end

		net:FireAllClients({ stats = {
			fps = lastFps,
			mem = lastMem,
			plrs = #Players:GetPlayers(),
		} })
	end
end)

----------------------------------------------------------------------------
-- HEARTBEAT :: SILENT unless suspicious.
-- Logs only when the last window produced alerts, or fps/mem crossed a
-- line. A healthy quiet server prints nothing.
----------------------------------------------------------------------------
task.spawn(function()
	while true do
		task.wait(HEARTBEAT_SECS)
		if
			not HEARTBEAT_SUSPICIOUS_ONLY
			or alertsSinceHeartbeat > 0
			or lastFps < FPS_FLOOR
			or lastMem > MEM_CEILING
		then
			local why = {}
			if alertsSinceHeartbeat > 0 then
				table.insert(why, ("%d alert(s)"):format(alertsSinceHeartbeat))
			end
			if lastFps < FPS_FLOOR then
				table.insert(why, ("low fps (%d)"):format(lastFps))
			end
			if lastMem > MEM_CEILING then
				table.insert(why, ("high memory (%dMB)"):format(lastMem))
			end
			log(
				"SYS",
				("HEARTBEAT :: %s | players=%d | uptime=%s | fps~%d | mem=%dMB"):format(
					table.concat(why, ", "),
					#Players:GetPlayers(),
					fmtUp(os.clock() - startClock),
					lastFps,
					lastMem
				)
			)
		end
		alertsSinceHeartbeat = 0
	end
end)

----------------------------------------------------------------------------
-- SYSOPS :: restart = teleport everyone to a fresh reserved server
----------------------------------------------------------------------------
local function restartServer()
	log("OPS", "RESTART :: spinning up a fresh server, teleporting everyone...")
	local players = Players:GetPlayers()
	if #players == 0 then
		log("OPS", "RESTART aborted :: nobody online (server dies on its own)")
		return
	end

	local ok, code = pcall(function()
		return TeleportService:ReserveServer(game.PlaceId)
	end)
	if not ok then
		log("OPS", ("RESTART failed :: %s (Studio cannot restart servers)"):format(tostring(code)))
		return
	end

	local opts = Instance.new("TeleportOptions")
	opts.ReservedServerAccessCode = code

	local ok2, err = pcall(function()
		TeleportService:TeleportAsync(game.PlaceId, players, opts)
	end)
	if not ok2 then
		log("OPS", ("RESTART teleport failed :: %s - kicking instead"):format(tostring(err)))
		for _, plr in ipairs(players) do
			plr:Kick("[INA_Security] Server restart - please rejoin the game")
		end
	else
		log("OPS", ("RESTART :: %d player(s) teleported - old server will shut down"):format(#players))
	end
end

--==========================================================================
-- DEV-CONNECT API #2  ::  CUSTOM COMMANDS + EXTERNAL SYSTEMS
--==========================================================================
-- Anyone who takes this panel from GitHub can wire OTHER systems in two
-- ways, without touching the code above:
--
--   1) FEED: shared.INA_SECURITY_LOG("GUN", "...")  (see API #1 above)
--   2) COMMANDS: register a console command:
--        shared.INA_SECURITY_REGISTER_COMMAND("mycmd", {
--            help = "mycmd <name> - does the thing",
--            run  = function(arg, speaker) return "ok" end,
--        })
--
-- ADONIS BRIDGE (sketch - put in a server script AFTER Adonis loads):
--   shared.INA_SECURITY_REGISTER_COMMAND("adon", {
--       help = "adon <adonis command> - forwards to Adonis",
--       run = function(arg, speaker)
--           -- Adonis exposes its server API on shared/require per setup;
--           -- call its command runner here with (arg, speaker) and
--           -- return a confirmation string.
--           return ("forwarded to Adonis :: %s"):format(tostring(arg))
--       end,
--   })
-- run() is pcall-wrapped: a broken external command gets logged, the
-- panel survives.
--==========================================================================
local CUSTOM_COMMANDS = {}

local function registerCommand(name, def)
	if type(name) ~= "string" or type(def) ~= "table" or type(def.run) ~= "function" then
		return false, "need a string name and a table with a run function"
	end
	if CUSTOM_COMMANDS[name:lower()] then
		return false, name .. " is already registered"
	end
	CUSTOM_COMMANDS[name:lower()] = def
	log("SYS", ("PLUGIN :: custom command %q registered"):format(name:lower()))
	return true
end

shared.INA_SECURITY_REGISTER_COMMAND = registerCommand

--[[  TEMPLATE - copy, change name / help / run, un-comment:
CUSTOM_COMMANDS["heal"] = {
	help = "heal <player> - refills the player's health",
	run = function(arg, speaker)
		local target = Players:FindFirstChild(arg)
		local hum = target and target.Character
			and target.Character:FindFirstChildOfClass("Humanoid")
		if not hum then return "no player named " .. tostring(arg) end
		hum.Health = hum.MaxHealth
		return ("healed %s (asked by %s)"):format(target.Name, speaker.Name)
	end,
}
--]]

----------------------------------------------------------------------------
-- SYSOPS :: command bar (ADMINS only)
----------------------------------------------------------------------------
local function handleCommand(text, speaker)
	text = tostring(text):gsub("^%s+", ""):gsub("%s+$", "")
	local cmd, arg = text:match("^(%S+)%s*(.*)$")
	if not cmd then
		return -- empty input: nothing to run
	end
	arg = arg or ""
	cmd = cmd:lower()

	if cmd == "help" then
		local extra = {}
		for name, def in pairs(CUSTOM_COMMANDS) do
			table.insert(extra, def.help or name)
		end
		log(
			"OPS",
			"CMDS :: status | uptime | mem | players | instances"
				.. " | warn <name> <reason> | kick <name> | freeze <name>"
				.. " | unfreeze <name> | lock | unlock | announce <text>"
				.. " | restart confirm"
				.. (#extra > 0 and ("  ||  CUSTOM :: " .. table.concat(extra, " | ")) or "")
		)
	elseif cmd == "status" then
		log(
			"OPS",
			("STATUS :: up=%s | players=%d | fps~%d | mem=%dMB | locked=%s"):format(
				fmtUp(os.clock() - startClock),
				#Players:GetPlayers(),
				lastFps,
				lastMem,
				tostring(serverLocked)
			)
		)
	elseif cmd == "uptime" then
		log(
			"OPS",
			("UPTIME %s :: server started %s (IST)"):format(
				fmtUp(os.clock() - startClock),
				os.date("!%Y-%m-%d %H:%M", startWall + TZ_OFFSET_SECS)
			)
		)
	elseif cmd == "mem" then
		local okM, mem = pcall(function()
			return math.floor(StatsService:GetTotalMemoryUsageMb())
		end)
		log("OPS", okM and ("MEMORY %d MB total"):format(mem) or "MEMORY unavailable")
	elseif cmd == "players" then
		local names = {}
		for _, plr in ipairs(Players:GetPlayers()) do
			table.insert(
				names,
				("%s(%dm, %s%s%s)"):format(
					plr.Name,
					joinClock[plr] and math.floor((os.clock() - joinClock[plr]) / 60) or 0,
					geoLabel(plr),
					frozen[plr.Name] and ", FROZEN" or "",
					warnings[plr.Name] and (", " .. warnings[plr.Name] .. " warns") or ""
				)
			)
		end
		log(
			"OPS",
			#names > 0 and ("PLAYERS %d :: %s"):format(#names, table.concat(names, ", ")) or "PLAYERS 0 :: empty server"
		)
	elseif cmd == "instances" then
		log("OPS", ("INSTANCES %d in game"):format(#game:GetDescendants()))
	elseif cmd == "warn" and arg ~= "" then
		local name, reason = arg:match("^(%S+)%s*(.*)$")
		if name then
			warnings[name] = (warnings[name] or 0) + 1
			local reasonTxt = reason ~= "" and reason or "(no reason given)"
			log("OPS", ("WARNING %d for %s :: %s"):format(warnings[name], name, reasonTxt))
			-- show the warned player the popup (the SCANNER script draws it)
			local target = Players:FindFirstChild(name)
			if target then
				net:FireClient(target, { warned = { n = warnings[name], reason = reasonTxt } })
			end
		end
	elseif cmd == "kick" and arg ~= "" then
		local target = Players:FindFirstChild(arg)
		if target then
			target:Kick("[INA_Security] Kicked via console")
			log("OPS", ("ACTION kick %s (console)"):format(arg))
		else
			log("OPS", ("kick failed :: no player named %q"):format(arg))
		end
	elseif cmd == "freeze" and arg ~= "" then
		local target = Players:FindFirstChild(arg)
		local root = target and target.Character and target.Character:FindFirstChild("HumanoidRootPart")
		if root then
			root.Anchored = true
			frozen[target.Name] = true
			log("OPS", ("ACTION freeze %s"):format(target.Name))
		else
			log("OPS", ("freeze failed :: no player named %q"):format(arg))
		end
	elseif cmd == "unfreeze" and arg ~= "" then
		local target = Players:FindFirstChild(arg)
		local root = target and target.Character and target.Character:FindFirstChild("HumanoidRootPart")
		if root then
			root.Anchored = false
			frozen[target.Name] = nil
			log("OPS", ("ACTION unfreeze %s"):format(target.Name))
		else
			log("OPS", ("unfreeze failed :: no player named %q"):format(arg))
		end
	elseif cmd == "lock" then
		serverLocked = true
		log("OPS", "SERVER LOCKED :: new joins (except admins) will be refused")
	elseif cmd == "unlock" then
		serverLocked = false
		log("OPS", "SERVER UNLOCKED :: joins open again")
	elseif cmd == "announce" and arg ~= "" then
		log("OPS", ("ANNOUNCE :: %s"):format(arg))
		net:FireAllClients({ announce = arg })
	elseif cmd == "restart" and arg == "confirm" then
		restartServer()
	elseif cmd == "restart" then
		log("OPS", "restart requires confirmation :: type  restart confirm")
	elseif CUSTOM_COMMANDS[cmd] then
		local def = CUSTOM_COMMANDS[cmd]
		local ok, result = pcall(def.run, arg, speaker)
		if ok then
			if type(result) == "string" and result ~= "" then
				log("OPS", ("CUSTOM %s :: %s"):format(cmd, result))
			end
		else
			log("OPS", ("CUSTOM %s errored :: %s"):format(cmd, tostring(result)))
		end
	elseif text ~= "" then
		log("OPS", ("unknown command %q - try  help"):format(text))
	end
end

----------------------------------------------------------------------------
-- INBOUND :: scan reports (any player, rate-limited) + admin actions
----------------------------------------------------------------------------
net.OnServerEvent:Connect(function(plr, action, a)
	-- GUI-scan tripwire reports: from ANY player, but max 1 log / 5s each
	-- so one noisy client can't flood the feed.
	if action == "scan_report" then
		local now = os.clock()
		if lastScanAt[plr] and (now - lastScanAt[plr]) < SCAN_REPORT_SECS then
			return
		end
		if type(a) == "string" and #a <= 200 then
			lastScanAt[plr] = now
			log("ALERT", ("[GUI-SCAN] %s :: %s"):format(plr.Name, a))
		end
		return
	end

	-- everything below is panel / admin territory
	if not isAdmin(plr) then
		return
	end

	local target = a and Players:FindFirstChild(a)
	if action == "history" then
		net:FireClient(plr, { history = history })
	elseif action == "cmd" then
		if type(a) == "string" and #a <= 120 then
			handleCommand(a, plr)
		end
	elseif action == "bring" and target and target.Character and plr.Character then
		local r1 = target.Character:FindFirstChild("HumanoidRootPart")
		local r2 = plr.Character:FindFirstChild("HumanoidRootPart")
		if r1 and r2 then
			r1.CFrame = r2.CFrame * CFrame.new(0, 0, -4)
		end
		log("SYS", ("ACTION bring %s -> %s"):format(a, plr.Name))
	elseif action == "goto" and target and target.Character and plr.Character then
		local r1 = target.Character:FindFirstChild("HumanoidRootPart")
		local r2 = plr.Character:FindFirstChild("HumanoidRootPart")
		if r1 and r2 then
			r2.CFrame = r1.CFrame * CFrame.new(0, 0, -4)
		end
		log("SYS", ("ACTION goto %s"):format(a))
	elseif action == "kick" and target then
		target:Kick("[INA_Security] Disconnected by administrator")
		log("SYS", ("ACTION kick %s"):format(a))
	end
end)

local n = 0
for _ in pairs(ADMINS) do
	n += 1
end
log(
	"SYS",
	("INA_Security v2.1 online :: %d admin(s) listed, heartbeat silent-unless-suspicious, plugin API armed"):format(n)
)
