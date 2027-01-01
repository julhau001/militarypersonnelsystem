PLUGIN.name = "Military Personnel System"
PLUGIN.author = "MPS"
PLUGIN.description = "Кадровое ядро и системы званий и подразделений Military RP."

ix.util.Include("commands/sh_menu.lua")
ix.util.Include("config/cl_theme.lua")
ix.util.Include("interface/cl_menu.lua")
ix.util.Include("interface/cl_ranks.lua")
ix.util.Include("integrations/sh_communications.lua")
ix.util.Include("interface/cl_regiments.lua")
ix.util.Include("interface/cl_dashboard.lua")
if CLIENT then return end

-- Helix reuses the plugin table on reload. Retire outstanding callbacks first.
local previous = ix.military
if previous and previous.shutdown then previous.shutdown() end

ix.military = {state = "waiting", connected = previous and previous.connected or false}
local m = ix.military
ix.util.Include("config/sv_config.lua")
ix.util.Include("config/sv_permissions.lua")
ix.util.Include("server/sv_dispatch.lua")
ix.util.Include("storage/sv_database.lua")
ix.util.Include("migrations/sv_001_core.lua")
ix.util.Include("migrations/sv_002_ranks.lua")
ix.util.Include("migrations/sv_003_regiments.lua")
ix.util.Include("migrations/sv_004_personnel.lua")
ix.util.Include("definitions/sv_ranks.lua")
ix.util.Include("definitions/sv_regiments.lua")
ix.util.Include("integrations/sv_cami.lua")
ix.util.Include("server/sv_authorization.lua")
ix.util.Include("server/sv_api.lua")
ix.util.Include("server/sv_catalog.lua")
ix.util.Include("server/sv_ranks.lua")
ix.util.Include("server/sv_regiments.lua")
ix.util.Include("server/sv_command.lua")
ix.util.Include("server/sv_transfers.lua")
ix.util.Include("server/sv_applications.lua")
ix.util.Include("server/sv_personnel.lua")
ix.util.Include("server/sv_communications.lua")
ix.util.Include("server/sv_menu.lua")
ix.util.Include("server/sv_regiment_queries.lua")
ix.util.Include("network/sv_menu.lua")
ix.util.Include("integrations/sv_helix.lua")

function PLUGIN:DatabaseConnected()
    m.connected = true
    m.start()
end

function PLUGIN:DatabaseConnectionFailed()
    m.connected = false
    m.stop("DB_UNAVAILABLE")
end

function PLUGIN:OnUnload()
    m.shutdown()
end

function PLUGIN:OnLoaded()
    m.registerPrivileges()
    if m.connected or (IX_RELOADED and ix.db.config.adapter == mysql.module) then
        if mysql and mysql:IsConnected() then self:DatabaseConnected() end
    end
end
