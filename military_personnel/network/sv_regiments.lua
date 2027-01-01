local m = ix.military
local channel = "ixMPS.Regiments"
util.AddNetworkString(channel)
local clients = setmetatable({}, {__mode="k"})

local function receive(client, id, raw)
    if not IsValid(client) or not client:GetCharacter() or client:GetCharacter():GetID() ~= id then return end
    local now = SysTime()
    local state = clients[client] or {time=now, tokens=6}
    clients[client] = state
    state.tokens, state.time = math.min(6, state.tokens+3*(now-state.time)), now
    if state.tokens < 1 then return end
    state.tokens = state.tokens-1
    if state.pending then return end
    local packet = type(raw) == "string" and util.JSONToTable(raw, false, true) or raw
    if type(packet) ~= "table" or type(packet.action) ~= "string" or #packet.action > 24 then return end
    local action = packet.action
    local function done(result, err)
        state.pending = false
        if ix.military ~= m or not IsValid(client) or not client:GetCharacter() or
            client:GetCharacter():GetID() ~= id then return end
        local json = util.TableToJSON({action=action, result=result, error=err, write=packet.write==true})
        if not json or #json > 60000 then json = '{"error":"RESPONSE_TOO_LARGE"}' end
        net.Start(channel)
        net.WriteUInt(id, 32)
        net.WriteString(json)
        net.Send(client)
    end
    state.pending = true
    if packet.write == true then m.regiments.Execute(client, action, packet.data, done)
    else m.regiments.Query(client, action, packet.data, done) end
end

function m.openRegiments(client, action)
    if client:GetCharacter() then receive(client, client:GetCharacter():GetID(), {action=action, data={}}) end
end

net.Receive(channel, function(bits, client)
    if bits < 48 or bits > 32768 or not IsValid(client) then return end
    local id = net.ReadUInt(32)
    local raw = net.ReadString()
    if #raw * 8 + 40 == bits then receive(client, id, raw) end
end)
