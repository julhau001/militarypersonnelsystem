local m = ix.military
local db, r, q = m.db, m.rs, m.db.text

-- Derive both notices and the limited service history from whitelisted fields.
-- Never forward the serialized audit payload, application text or signatures.
function m.serviceChanges(kind, subject, before, after)
    local changes = {}
    local function add(key, old, new)
        changes[#changes+1] = {key=key, old=old, new=new}
    end
    local function position(old, new)
        if new == "" then new = nil end
        if old ~= new then add(new and "Position" or "Relieve", old, new) end
    end
    local rank = kind:match("^rank%.(%a+)")
    if rank and (rank=="assign" or rank=="restore" or rank=="promote" or rank=="demote" or rank=="remove") then
        local keys = {promote="Promote", demote="Demote", remove="Remove"}
        add(keys[rank] or "Rank", before.id, after.id)
    elseif kind=="unit.join" or kind=="unit.transfer" then
        if after.application then add("Approved") end
        add(before.unit and "Transfer" or "Unit", before.unit, after.unit)
        if before.commander then add("Dismiss", before.unit) end
        if before.rank ~= after.rank then add(after.rank and "Rank" or "Remove", before.rank, after.rank) end
        position(before.position, after.position)
    elseif kind=="personnel.position" then position(before.position, after.value)
    elseif kind=="personnel.appoint" then add("Appoint", nil, subject)
    elseif kind=="personnel.dismiss" then add("Dismiss", subject)
    elseif kind=="personnel.exclude" then
        add("Exclude", subject)
        position(before.position)
        if before.commander then add("Dismiss", subject) end
    elseif kind=="application.Rejected" then add("Rejected") end
    return changes
end

local function unpackChanges(event)
    local function decode(raw)
        if not raw or raw == "null" then return {} end
        return util.JSONToTable(raw, false, true) or {}
    end
    return m.serviceChanges(event.kind, event.subject, decode(event.before), decode(event.after))
end
m.unpackChanges = unpackChanges

local lastTimestamp = 0
function m.queueNotice(ctx, event, batch, now, eventID)
    if not event.target then return end
    local changes = unpackChanges(event)
    if #changes == 0 then return end
    -- Preserve commit order when several orders arrive in one second.
    lastTimestamp = math.max(now * 1000, lastTimestamp + 1)
    batch[#batch+1] = "INSERT INTO ix_mps_notices (schema_id,character_id,created_at,event_id,faction_id,messages)" ..
        " VALUES (" .. db.scope .. "," .. event.target .. "," .. lastTimestamp .. "," .. q(eventID) .. "," ..
        q(ctx.faction) .. "," .. q(util.TableToJSON(changes)) .. ")"
    return true
end

local rankKeys = {Rank=true, Promote=true, Demote=true, Remove=true}
local function localizedValue(ctx, msg)
    local id = msg.new or msg.old
    if not id then return "" end
    local russian = ix.option.Get(ctx.player,"language","english") == "russian"
    if rankKeys[msg.key] then
        local rank = m.rankCatalog(ctx.faction).byID[id]
        return rank and (russian and rank.ru or rank.en) or id
    end
    local graph = r.graphs[ctx.faction]
    if not graph then return id end
    if msg.key=="Position" or msg.key=="Relieve" then
        local pos = graph.positions[id]
        return pos and (russian and pos.name or pos.en) or id
    end
    return graph.units[id] and graph.units[id].name or id
end

function m.deliver(ctx)
    local filter = r.scope(ctx.faction) .. " AND character_id=" .. ctx.id
    while m.current(ctx) do
        local rows, err = db.query("SELECT event_id,messages FROM ix_mps_notices WHERE " .. filter ..
            " ORDER BY created_at,event_id LIMIT 10")
        if not rows then return nil, err end
        local sent = {}
        for _, row in ipairs(rows) do
            for _, msg in ipairs(util.JSONToTable(row.messages, false, true)) do
                if not m.current(ctx) then return end
                local ok = pcall(ctx.player.NotifyLocalized, ctx.player, "mps" .. msg.key, localizedValue(ctx, msg))
                if not ok then return nil, "NOTICE_FAILED" end
            end
            sent[#sent+1] = q(row.event_id)
        end
        if #sent == 0 then return true end
        local ok, issue = db.query("DELETE FROM ix_mps_notices WHERE " .. filter ..
            " AND event_id IN (" .. table.concat(sent,",") .. ")")
        if not ok then return nil, issue end
        if #sent < 10 then return true end
    end
end

local cooldown = setmetatable({}, {__mode="k"})
local function channel(ctx, mode, send)
    local config = m.config.chat[mode]
    if not config.enabled or not m.current(ctx) or not ctx.player:Alive() then return end
    local graph = r.graphs[ctx.faction]
    if not graph then return end
    local candidates, ids = {}, {}
    for _, client in ipairs(player.GetAll()) do
        local session = m.session(client)
        if session and session.faction == ctx.faction then
            candidates[session.id] = session
            ids[#ids+1] = session.id
        end
    end
    if not candidates[ctx.id] then return end
    local rows = db.query("SELECT p.character_id,p.unit_id,p.position_id,p.rank_id,c.character_id AS commander" ..
        " FROM ix_mps_personnel p LEFT JOIN ix_mps_commanders c ON p.schema_id=c.schema_id AND" ..
        " p.faction_id=c.faction_id AND p.unit_id=c.unit_id WHERE p.schema_id=" .. db.scope ..
        " AND p.faction_id=" .. q(ctx.faction) .. " AND p.character_id IN (" .. table.concat(ids,",") .. ")")
    if not rows or not m.current(ctx) or not ctx.player:Alive() then return end
    if mode == "command" and not m.providerReady() then return end
    local members = {}
    for _, row in ipairs(rows) do
        local id = tonumber(row.character_id)
        local peer, unit, pos = candidates[id], graph.units[row.unit_id], graph.positions[row.position_id]
        if peer and m.current(peer) and unit and unit.active and (mode=="unit" or
            (tonumber(row.commander)==id and r.has(unit.actions,"chat")) or
            (r.matches(pos,unit) and r.has(pos.actions,"chat") and r.eligible(ctx.faction,pos,peer.character,row.rank_id))) then
            members[id] = row
        end
    end
    local own = members[ctx.id]
    if not own then return end
    local unit = graph.units[own.unit_id]
    local receivers = {}
    for id, row in pairs(members) do
        if row.unit_id == unit.id or (config.descendants and (mode=="unit" or unit.inherit)
            and r.contains(graph, unit.id, row.unit_id)) then
            receivers[#receivers+1] = candidates[id].player
        end
    end
    if #receivers == 0 then return end
    local rank = m.rankCatalog(ctx.faction).byID[own.rank_id]
    send(receivers, {unit=unit.abbr, color=unit.color, id=ctx.id,
        rank=rank and rank.active and (rank.abbr .. " ") or ""})
    return true
end

function m.routeChat(client, mode, message, send)
    local ctx, cfg, now = m.session(client), m.config.chat, SysTime()
    if not ctx or not cfg[mode] then return end
    if (cooldown[client] or 0) > now then return end
    cooldown[client] = now + cfg.cooldown
    if not r.str(message, cfg.maxLength*4) or utf8.len(message) > cfg.maxLength then
        return client:NotifyLocalized("mpsChatLimit")
    end
    m.dispatch(function() return channel(ctx, mode, send) end, function(ok)
        if not ok and m.current(ctx) then client:NotifyLocalized("mpsChatDenied") end
    end)
end
