local m = ix.military
local channel = "ixMPS.Ranks"
util.AddNetworkString(channel)
local clients = setmetatable({}, {__mode = "k"})

local function send(client, id, action, result, err)
    if not IsValid(client) or not client:GetCharacter() or client:GetCharacter():GetID() ~= id then return end
    local message = util.TableToJSON({action = action, result = result, error = err})
    if not message or #message > 60000 then message = '{"error":"RESPONSE_TOO_LARGE"}' end
    net.Start(channel)
    net.WriteUInt(id, 32)
    net.WriteString(message)
    net.Send(client)
end

local function budget(client)
    local state = clients[client] or {tokens = 5, time = SysTime()}
    clients[client] = state
    local now = SysTime()
    state.tokens, state.time = math.min(5, state.tokens + (now - state.time) * 3), now
    if state.tokens < 1 then return end
    state.tokens = state.tokens - 1
    return state
end

local function request(client, payload, state)
    local char = client:GetCharacter()
    if not state or not char or type(payload) ~= "table" then return end
    local id = char:GetID()
    if state.pending then return send(client, id, nil, nil, "BUSY") end
    local action = payload.action
    if action ~= "list" and action ~= "inspect" and action ~= "assign" and action ~= "manage" then return end
    state.pending = true
    local function done(result, err)
        state.pending = false
        if ix.military == m then send(client, id, action, result, err) end
    end
    if action == "list" then
        m.ranks.List(client, payload.page, done)
    elseif action == "inspect" then
        m.ranks.Inspect(client, payload.target, done)
    elseif action == "assign" then
        m.ranks.Assign(client, payload.target, payload.plan, done)
    elseif action == "manage" then
        m.ranks.Manage(client, payload.operation, payload.input, payload.plan, done)
    end
end

function m.openRanks(client)
    request(client, {action = "list", page = 1}, budget(client))
end

net.Receive(channel, function(bits, client)
    if bits < 48 or bits > 4096 * 8 or not IsValid(client) then return end
    local character = client:GetCharacter()
    if not character or net.ReadUInt(32) ~= character:GetID() then return end
    local state = budget(client)
    if not state then return end
    local raw = net.ReadString()
    if #raw * 8 + 40 ~= bits then return end
    request(client, util.JSONToTable(raw, false, true), state)
end)
