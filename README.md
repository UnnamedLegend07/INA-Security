# INA_Security

An admin panel + anti-exploit tripwire system for Roblox, written in Luau.
Built for my game, which is **still under development** - so this project is
**not final**: every time the game gets updated, these systems get updated
and improved too. Expect the code to change.

## What is in here

| File | Where it goes in Roblox Studio | Runs for |
|---|---|---|
| `src/server/SecurityServer.server.lua` | `ServerScriptService` (Script) | the server |
| `src/client/AdminPanel.client.lua` | `StarterPlayer > StarterPlayerScripts` (LocalScript) | admins only |
| `src/client/SecurityScanner.client.lua` | `StarterPlayer > StarterPlayerScripts` (LocalScript) | every player |

Both ADMINS tables (server + client) must contain the same UserId list.

## Features

- Blue admin panel (RightCtrl to toggle): server status, FPS / memory,
  player roster, live feed, and a command console
- Commands: `help, status, mem, players, instances, warn, kick,
  freeze/unfreeze, lock, unlock, announce, restart confirm`
- Full-screen warning popup shown to the warned player (reason + count)
- Behaviour monitoring: speed, teleport, noclip and remote-spam detection,
  all server-side
- Executor tripwire (scanner): a name sweep tuned to the current executor
  and script-hub landscape, plus a CoreGui input-leak counter
- Custom command registry: add your own commands without touching the core
  (see below)

## Adding your own commands

Register from any server script:

```lua
shared.INA_SECURITY_REGISTER_COMMAND("heal", {
	help = "heal <name> - set a player's health to 100",
	run = function(admin, target, args)
		-- your logic here
	end,
})
```

The command automatically appears in `help` and runs inside a pcall, so a
broken custom command cannot crash the panel. The server file also has a
commented sketch for bridging Adonis commands.

## Honest limits (read this before trusting any anti-cheat)

This is a **tripwire, not a wall**. Anyone who tells you a Roblox game can
"stop executors" is selling something:

- Executors themselves (their process, their menus, `getgenv()`) are
  invisible to game scripts. Roblox sandboxes us away from all of it.
- What the scanner actually catches is the *trail*: script-hub GUIs that
  touch PlayerGui, clicks eaten by UI layers the game cannot see, and
  behaviour the server can measure (speed, teleport, noclip, remote spam).
- A determined exploiter can delete the scanner LocalScript or hide their
  GUI. The behavioural layer is the one that survives contact.
- The values in this repo are illustrative defaults. The tuned numbers I
  actually run are kept private - publishing working thresholds just hands
  exploiters the tuning guide.

I kept these limits in the design rather than pretending they don't exist.
That trade-off is the interesting part of the project.

## Status

- v2.1 - panel redesign, settings tab, executor-based detection, warn popup
- v2.2 - scanner updated for the 2026 executor landscape, CoreGui input-leak counter

## License

MIT - see [LICENSE](LICENSE).
