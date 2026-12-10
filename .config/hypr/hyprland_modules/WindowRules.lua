--╔══════════════════════════════════════╗--
--║   		    Window Rules   		 	 ║--
--╚══════════════════════════════════════╝--


-- See https://wiki.hypr.land/Configuring/Basics/Window-Rules/
-- and https://wiki.hypr.land/Configuring/Basics/Workspace-Rules/

-- Example window rules that are useful
package.path = package.path .. ";" .. debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") .. "?.lua"
local WS = require("Workspaces")

local suppressMaximizeRule = hl.window_rule({
	-- Ignore maximize requests from all apps. You'll probably like this.
	name = "suppress-maximize-events",
	match = { class = ".*" },

	suppress_event = "maximize",
})
-- suppressMaximizeRule:set_enabled(false)

hl.window_rule({
	-- Fix some dragging issues with XWayland
	name = "fix-xwayland-drags",
	match = {
		class = "^$",
		title = "^$",
		xwayland = true,
		float = true,
		fullscreen = false,
		pin = false,
	},

	no_focus = true,
})

-- Layer rules also return a handle.
-- local overlayLayerRule = hl.layer_rule({
--     name  = "no-anim-overlay",
--     match = { namespace = "^my-overlay$" },
--     no_anim = true,
-- })
-- overlayLayerRule:set_enabled(false)

-- Hyprland-run windowrule
hl.window_rule({
	name = "move-hyprland-run",
	match = { class = "hyprland-run" },

	move = "20 monitor_h-120",
	float = true,
})

-- Ref https://wiki.hypr.land/Configuring/Basics/Workspace-Rules/
-- "Smart gaps" / "No gaps when only"
-- uncomment all if you wish to use that.
hl.workspace_rule({ workspace = "w[tv1]", gaps_out = 0, gaps_in = 0 })
hl.workspace_rule({ workspace = "f[1]", gaps_out = 0, gaps_in = 0 })
hl.window_rule({
	name = "no-gaps-wtv1",
	match = { float = false, workspace = "w[tv1]" },
	border_size = 0,
	rounding = 0,
})
hl.window_rule({
	name = "no-gaps-f1",
	match = { float = false, workspace = "f[1]" },
	border_size = 0,
	rounding = 0,
})


-----------------------------
---- Custom Window Rules ----
-----------------------------

--#region STEAM TOASTS FIX HELL
local fixSteamToasts = hl.window_rule({
	name = "fix-Steam-Toasts",
	match = { class = "steam", title = "^notificationtoasts_.*", },
	float = true,
	--tile = true,
	pin = true,
	--move = {100, 100},
	no_focus = true,
	no_initial_focus = true,
	--size = {400, 400},
	suppress_event = "fullscreen maximize activate activatefocus fullscreenoutput x11configurerequest",
})

local steamToastTimers = {}

hl.on("window.open", function(w)
	if w.class ~= "steam" or not w.title
		or not w.title:match("^notificationtoasts_") then
		return
	end

	local address = w.address
	local delays = { 50, 200, 400, 900 }
	local timers = {}

	steamToastTimers[address] = timers

	for i, delay in ipairs(delays) do
		local isLast = i == #delays

		local timer = hl.timer(function()
			for _, toast in ipairs(hl.get_windows({ class = "steam" })) do
				if toast.address == address
					and toast.title
					and toast.title:match("^notificationtoasts_") then
					hl.dispatch(hl.dsp.window.move({
						window = toast,
						x = 1637,
						y = 980,
						relative = false,
					}))

					break
				end
			end

			if isLast then
				steamToastTimers[address] = nil
			end
		end, {
			timeout = delay,
			type = "oneshot",
		})

		table.insert(timers, timer)
	end
end)

--#endregion
--#region CustomVisibleWindowRules
-- window rules that visible does things


-- windows for firefox Profiles (workspaces 1 & 4, for main and kitty respectively)
local profileWs = { Main = WS.WEB, kitty = WS.WEB_KITTY }
local handled = {}

local function checkAndMove(w)
    if w.class ~= "firefox" or handled[w.address] then return end
    local target = profileWs[(w.title or ""):match("(%w+) — Mozilla Firefox$")]
    if target then
        handled[w.address] = true
        hl.dispatch(hl.dsp.window.move({ workspace = target, follow = true, window = w }))
    end
end

hl.on("window.open", checkAndMove)
hl.on("window.title", checkAndMove)

-- Block screen share section for privacy


-- 1. Unconditional class catch-all (comment out anything you want visible)
local censoredClasses = {
    -- Personal / custom rules
    "notepad\\+\\+\\.exe",
    "firefox-mhmhm",

    -- Password managers & 2FA
    "Bitwarden",
    "bitwarden",
    "org\\.keepassxc\\.KeePassXC",
    "KeePassXC",
    "1Password",
    "1password",
    "Proton Pass",
    "proton-pass",
    "com\\.belmoussaoui\\.Authenticator",

    -- System password / authentication prompts (Polkit & Keyrings)
    "hyprpolkitagent",
    "org\\.kde\\.polkit-kde-authentication-agent-1",
    "polkit-gnome-authentication-agent-1",
    "gcr-prompter",
    "pinentry-.*",
}

local sensoredCatchAll = hl.window_rule({
    name = "noscreenshare-apps-catchall",
    match = {
        class = "^(" .. table.concat(censoredClasses, "|") .. ")$",
    },
    no_screen_share = true,
})

-- 2. Sensitive popups inside otherwise visible apps (like Steam PagSeguro, Bitwarden, Private windows)
local sensoredPopups = hl.window_rule({
    name = "noscreenshare-sensitive-popups",
    match = {
        title = "(?i).*(pagseguro|pagbank|boacompra|extension: \\(bitwarden|private browsing).*",
    },
    no_screen_share = true,
})





local desktopCalculator = hl.window_rule({
	name = "set-calculator-widget",
	match = { class = "org.gnome.Calculator" },
	float = true,
	pin = true,
	size = { 360, 600 }
})


-- window rule for Workspace 2 (Code)
local moveVSCodeRule = hl.window_rule({
	name = "set-vscode-workspace",
	match = { class = "^(code|com\\.microsoft\\.VSCode)$" },
	workspace = WS.CODE,
})

-- window rules for Workspace 3 (Games)
--#region workspace-3

local moveSoberRule = hl.window_rule({
	name = "set-sober-workspace",
	match = { class = "org.vinegarhq.Sober" },
	workspace = WS.GAMES,
})

local moveWDRule = hl.window_rule({
	name = "set-WatchDogs-workspace",
	match = { class = "steam_app_447040" },
	workspace = WS.GAMES,
})

-- fixes deltarune window going off monitor, while also setting it to worspace Games
local moveDeltaruneRule = hl.window_rule({
	name = "fix-deltarune-position",
	match = { class = "steam_app_1690940" },
	workspace = WS.GAMES,
	float = true,
	size = "1280 960",
	center = true,
	move = { 100, 100 },
	suppress_event = "x11configurerequest fullscreen maximize",
})

--#endregion

-- window rule for Workspace 6 (Launchers)
--[[
local moveSteamRule = hl.window_rule({
	name = "set-steam-workspace",
	match = { class = "steam"},
	workspace = WS.LAUNCHERS .. " silent",
})
]]


-- window rule for Workspace 10 (discord)
local moveDiscordRule = hl.window_rule({
	name = "set-discord-workspace",
	match = { class = "discord" },
	workspace = WS.DISCORD,
})

--#endregion

--#region CustomInvisibleWindowRules
-- window rules that does invisible things

--currently empty


--#endregion


--#region SpecialWorkspaces
-- window rules for special workspaces

local movePermanentKitty = hl.window_rule({
	name = "set-kitty-SpecialWorkspace",
	match = { class = "kitty-permanent" },
	workspace = "special:kitty silent"
})

local movePermanentBtop = hl.window_rule({
	name = "set-btop-SpecialWorkspace",
	match = { class = "btop-permanent" },
	workspace = "special:btop silent",
	no_initial_focus = true
})

local moveTemporaryResources = hl.window_rule({
	name = "set-Resources-SpecialWorkspace",
	match = { class = "org.gnome.Resources" },
	workspace = "special:resources",
	no_initial_focus = true
})


--#endregion
