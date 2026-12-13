--╔══════════════════════════════════════╗--
--║   		     Workspaces   		     ║--
--╚══════════════════════════════════════╝--


-- Primary Monitor (PRIMARY_MONITOR / MONITOR1): Workspaces 1 to 6 (workspace 1 being default one)
for i = 1, 6 do
    local rule = { workspace = tostring(i), monitor = PRIMARY_MONITOR }
    if i == 1 then rule.default = true end
    hl.workspace_rule(rule)
end

-- Secondary Monitor  (MONITOR2): Workspaces 7 to 10 (workspace 10 being the default one)
for i = 7, 10 do
    local rule = { workspace = tostring(i), monitor = MONITOR2 }
    if i == 10 then rule.default = true end
    hl.workspace_rule(rule)
end

-- ── Privacy Shutter empty workspaces ──
hl.workspace_rule({ workspace = "99", monitor = PRIMARY_MONITOR })
hl.workspace_rule({ workspace = "98", monitor = MONITOR2 })


-- Custom Workspaces names for specific workspaces
-- generally used for windowrules on certain apps startups, these are not set rules, and any workspace can be used in any way
local WS = {
    WEB = "1",
    CODE = "2",
    GAMES = "3",
    WEB_KITTY = "4",
    LAUNCHERS = "6",
    DISCORD = "10",
}

return WS