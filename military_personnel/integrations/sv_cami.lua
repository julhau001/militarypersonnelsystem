local m = ix.military

local function register()
    if not CAMI or not CAMI.RegisterPrivilege or not CAMI.GetPrivilege then return false end
    for _, label in pairs(m.privileges) do
        local name = "MPS - " .. label
        if not CAMI.GetPrivilege(name) then
            CAMI.RegisterPrivilege({Name = name, MinAccess = "superadmin"})
        end
    end
    return true
end

function m.registerPrivileges()
    local ok, registered = pcall(register)
    return ok and registered == true
end

-- The server-side adapter must positively identify a working authorization provider.
-- A standalone CAMI fallback, including its superadmin default, is insufficient.
function m.providerReady()
    if not CAMI or not CAMI.PlayerHasAccess or not CAMI.GetPrivilege then return false end
    local ok, ready = pcall(hook.Run, "MilitaryAuthorizationReady", CAMI.Version)
    return ok and ready == true
end

function m.adminAccess(player, action, target)
    local label = m.privileges[action]
    if not label or not m.providerReady() then return false end
    local privilege = "MPS - " .. label
    local ok, registered = pcall(CAMI.GetPrivilege, privilege)
    if not ok or not registered then return false end
    -- An offline character has no Player. The provider must explicitly check
    -- immunity against its owner, even if another character is currently online.
    local offline = type(target) == "table" and target.owner and target.id and target.isCurrent
    if offline then
        local success, immuneOK = pcall(hook.Run, "MilitaryOfflineTargetAllowed",
            player, target.owner, target.id, action)
        if not success or immuneOK ~= true then return false end
        target = nil
    end
    local granted = m.await(function(finish)
        CAMI.PlayerHasAccess(player, privilege, function(allowed, reason)
            local fallback = type(reason) == "string" and reason:lower():find("fallback", 1, true)
            finish(allowed == true and not fallback)
        end, target)
    end, m.config.permissionTimeout, "DENIED")
    return granted == true and m.providerReady()
end
