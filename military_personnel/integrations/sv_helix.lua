local m = ix.military
local plugin = PLUGIN

local function ensureProfile(client)
    if m.state ~= "ready" or not IsValid(client) then return end
    local character = client:GetCharacter()
    if not character then return end
    local ctx = m.session(client)
    if not ctx then return end
    m.track(ctx)
    m.personnel.Get(client, character:GetID(), function(profile, err)
        if profile and m.current(ctx) then
            m.dispatch(function()
                m.observe(ctx)
                return m.deliver(ctx)
            end, function() end)
        end
        if err and err ~= "SESSION_CHANGED" and err ~= "DENIED" then
            ErrorNoHalt("[MPS] Профиль недоступен (" .. err .. ").\n")
        end
    end)
end

function plugin:PlayerLoadedCharacter(client)
    m.invalidate(client)
    m.clearRank(client)
    ensureProfile(client)
end

function plugin:OnCharacterDisconnect(client)
    m.clearRank(client)
    m.invalidate(client)
end

function plugin:PlayerDisconnected(client)
    m.invalidate(client)
end

function plugin:CharacterDeleted(client, id)
    if type(id) == "number" then m.untrack(id) end
end

function plugin:CharacterVarChanged(character, key)
    if key ~= "faction" and key ~= "class" then return end
    local client = character:GetPlayer()
    if IsValid(client) then
        m.invalidate(client)
        if key == "faction" then m.clearRank(client) end
        timer.Simple(0, function()
            if ix.military == m and IsValid(client) and rawequal(client:GetCharacter(), character) then
                ensureProfile(client)
            end
        end)
    end
end

function m.start()
    if not m.connected or m.state == "starting" or m.state == "ready" or m.state == "off" then return end
    m.state, m.failure = "starting", nil
    m.dispatch(function()
        local ok, err = m.db.connect()
        if not ok then return nil, err end
        ok, err = m.migrate()
        if not ok then return nil, err end
        ok, err = m.loadRanks()
        if not ok then return nil, err end
        return m.rs.load()
    end, function(ok, err)
        if not ok then
            m.state, m.failure = "blocked", err
            ErrorNoHalt("[MPS] Запуск остановлен (" .. err .. ").\n")
            return
        end
        m.state = "ready"
        print("[MPS] Ядро запущено, адаптер " .. m.db.adapter)
        for _, client in ipairs(player.GetAll()) do ensureProfile(client) end
    end, true)
end

concommand.Add("mps_status", function(client)
    if IsValid(client) then return end
    print("[MPS] state=" .. m.state .. " adapter=" .. tostring(m.db.adapter) ..
        " provider=" .. tostring(m.providerReady()) .. " failure=" .. tostring(m.failure))
end)

concommand.Add("mps_retry", function(client)
    if IsValid(client) or m.state ~= "blocked" then return end
    m.registerPrivileges()
    if mysql:IsConnected() then plugin:DatabaseConnected() end
end)

function m.shutdown()
    m.stop("UNLOADED")
    for _, client in ipairs(player.GetAll()) do m.clearRank(client) end
    m.state = "off"
    concommand.Remove("mps_status")
    concommand.Remove("mps_retry")
end
