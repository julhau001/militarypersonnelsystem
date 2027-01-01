local m = ix.military
local r, store, q = m.rs, m.store, m.db.text

function r.profile(faction, id)
    if not r.number(id, 1, 4294967295) then return nil, "INVALID" end
    local row, err = store.first("SELECT character_id,unit_id,position_id,rank_id,rank_since,joined_at,revision" ..
        " FROM ix_mps_personnel WHERE " .. r.scope(faction) .. " AND character_id=" .. id)
    if not row then return nil, err or "NO_PROFILE" end
    row.character_id, row.revision = tonumber(row.character_id), tonumber(row.revision)
    return row
end

function r.class(char)
    local class = ix.class.list[char:GetClass()]
    return class and class.uniqueID or ""
end

function r.eligible(faction, rule, char, rankID)
    if not rule or not rule.active then return false end
    local rank = m.rankCatalog(faction).byID[rankID]
    if rule.minLevel > 0 and (not rank or not rank.active or rank.level < rule.minLevel) then return false end
    if rule.classes == "" then return true end
    local class = r.class(char)
    return class ~= "" and r.has(rule.classes, class)
end

function r.target(ctx, id)
    if not r.number(id, 1, 4294967295) then return nil, "INVALID" end
    local client, char = m.rankTarget(id)
    if not char then
        local target, err = r.offlineTarget(ctx, id)
        if not target then return nil, err end
        if ctx.plan and not r.offlineAccess(ctx, target.player, target.row.unit_id) then return nil, "DENIED" end
        return target
    end
    if not m.current(ctx) or char:GetFaction() ~= ctx.character:GetFaction() then
        return nil, "TARGET_UNAVAILABLE"
    end
    local class = char:GetClass()
    local owner = client:SteamID64()
    local session = m.session(client)
    local function valid()
        return session and m.current(session) and IsValid(client) and rawequal(client:GetCharacter(), char) and char:GetClass() == class
            and char:GetFaction() == ctx.character:GetFaction()
    end
    ctx.guards[#ctx.guards + 1] = valid
    local row, err = r.profile(ctx.faction, id)
    if not row then return nil, err end
    if not valid() then return nil, "TARGET_UNAVAILABLE" end
    return {player=client, char=char, row=row, id=id, owner=owner}
end

local admin = {roster="personnel.manage", position="personnel.manage", exclude="personnel.manage",
    review="application.review", release="transfer.manage", accept="transfer.manage", rank="rank.assign"}

function r.commander(faction, unit)
    local row, err = store.first("SELECT character_id FROM ix_mps_commanders WHERE " ..
        r.scope(faction) .. " AND unit_id=" .. q(unit))
    return row and tonumber(row.character_id), err
end

-- Bounds always derive from the actor's current membership. Delegates cannot re-delegate.
function r.command(ctx, action, unitID)
    if not m.current(ctx) or not m.providerReady() then return false end
    local g = r.graphs[ctx.faction]
    local row = r.profile(ctx.faction, ctx.id)
    if not row or not g then return false end
    local base = g.units[row.unit_id]
    if not base or not base.active then return false end
    unitID = unitID or base.id
    if unitID ~= base.id and (not base.inherit or not r.contains(g, base.id, unitID)) then return false end
    local pos = g.positions[row.position_id]
    if action ~= "delegate" and r.matches(pos, base) and r.eligible(ctx.faction, pos, ctx.character, row.rank_id)
        and r.has(pos.actions, action) then return true end
    if not r.has(base.actions, action) then return false end
    local commander = r.commander(ctx.faction, base.id)
    if not commander then return false end
    if commander == ctx.id then return true end
    if action == "delegate" or not r.has(base.actions, "delegate") then return false end
    local grant = store.first("SELECT expires_at FROM ix_mps_delegations WHERE " .. r.scope(ctx.faction) ..
        " AND unit_id=" .. q(base.id) .. " AND recipient_id=" .. ctx.id .. " AND grantor_id=" .. commander ..
        " AND action_name=" .. q(action) .. " AND expires_at>" .. os.time())
    if not grant then return false end
    if ctx.guards then ctx.guards[#ctx.guards+1] = function() return tonumber(grant.expires_at) > os.time() end end
    return true
end

function r.can(ctx, action, unit, target)
    if not admin[action] or not m.current(ctx) or not m.providerReady() then return false end
    if type(target) == "table" and target.owner and target.isCurrent and action ~= "roster"
        and not r.offlineAccess(ctx, target, unit) then return false end
    if m.adminAccess(ctx.player, admin[action], target) then return m.current(ctx) end
    if not unit or target == ctx.player then return false end
    return r.command(ctx, action, unit) and m.current(ctx)
end

function m.permissions.CanCommand(client, action, unit, done)
    if not r.id(unit) or not admin[action] then return done(nil, "INVALID") end
    m.authorized(client, "regiments", nil, function(ctx)
        if r.command(ctx, action, unit) then return true end
        return nil, "DENIED"
    end, done)
end

function r.clearOffice(ctx, row, batch)
    local filter = r.scope(ctx.faction)
    local id = row.character_id
    batch[#batch+1] = "DELETE FROM ix_mps_commanders WHERE " .. filter .. " AND character_id=" .. id
    batch[#batch+1] = "DELETE FROM ix_mps_delegations WHERE " .. filter ..
        " AND (recipient_id=" .. id .. " OR grantor_id=" .. id .. ")"
end

function r.profileBatch(ctx, row, fields)
    local rev = row.revision + 1
    return {r.reserve(ctx, "profile:" .. row.character_id, rev),
        "UPDATE ix_mps_personnel SET revision=" .. rev .. "," .. fields ..
        " WHERE " .. r.scope(ctx.faction) .. " AND character_id=" .. row.character_id}
end

function r.emit(ctx, hookName, id, old, new, result)
    if not result or result.replay then return end
    pcall(hook.Run, hookName, {eventID=r.eventID(ctx), operationID=ctx.plan.requestID,
        actorID=ctx.id, characterID=id, old=old, new=new, time=os.time()})
end

local function change(ctx, p)
    local target, err = r.target(ctx, p.target)
    if not target then return nil, err end
    local row = target.row
    local unit = ctx.graph.units[row.unit_id]
    if not unit or not unit.active then return nil, "INVALID_UNIT" end
    if row.revision ~= p.expectedRevision or ctx.graph.revision ~= p.catalogRevision then return nil, "STALE" end
    local mode, id = p.mode, row.character_id
    local batch = r.profileBatch(ctx, row, "unit_id=" .. q(unit.id))
    local filter = r.scope(ctx.faction) .. " AND unit_id=" .. q(unit.id)
    local old, new, hookName, removedCommander
    if mode == "appoint" or mode == "dismiss" then
        if not m.adminAccess(ctx.player, "command.assign", target.player) then return nil, "DENIED" end
        local commander, failure = r.commander(ctx.faction, unit.id)
        if failure then return nil, failure end
        if (mode == "appoint" and commander) or (mode == "dismiss" and commander ~= id) then
            return nil, "COMMAND_CONFLICT"
        end
        hookName = "MilitaryCommanderChanged"
        if mode == "appoint" then
            batch[#batch+1] = "INSERT INTO ix_mps_commanders (schema_id,faction_id,unit_id,character_id) VALUES (" ..
                m.db.scope .. "," .. q(ctx.faction) .. "," .. q(unit.id) .. "," .. id .. ")"
            new = id
        else
            old = id
            r.clearOffice(ctx, row, batch)
        end
    elseif mode == "delegate" or mode == "revoke" then
        if not admin[p.action] or ctx.id == id or not r.has(unit.actions, p.action)
            or not r.command(ctx, "delegate", unit.id) or r.commander(ctx.faction, unit.id) ~= ctx.id then
            return nil, "DENIED"
        end
        batch[#batch+1] = "DELETE FROM ix_mps_delegations WHERE " .. filter ..
            " AND recipient_id=" .. id .. " AND action_name=" .. q(p.action)
        if mode == "delegate" then
            new = {action=p.action, expires=os.time()+3600*r.config.delegationHours}
            batch[#batch+1] = "INSERT INTO ix_mps_delegations (schema_id,faction_id,unit_id,recipient_id," ..
                "grantor_id,action_name,expires_at) VALUES (" .. m.db.scope .. "," .. q(ctx.faction) ..
                "," .. q(unit.id) .. "," .. id .. "," .. ctx.id .. "," .. q(p.action) .. "," .. new.expires .. ")"
        else old = p.action end
    elseif mode == "position" then
        local pos = ctx.graph.positions[p.position]
        if target.offline and pos and pos.classes ~= "" then return nil, "CLASS_REQUIRED" end
        if p.position ~= "" and (not r.matches(pos, unit) or
            not r.eligible(ctx.faction, pos, target.char, row.rank_id)) then return nil, "INVALID_POSITION" end
        if not r.can(ctx, "position", unit.id, target.player) then return nil, "DENIED" end
        local previous = ctx.graph.positions[row.position_id]
        if ((pos and pos.actions ~= "") or (previous and previous.actions ~= ""))
            and not m.adminAccess(ctx.player, "personnel.manage", target.player) then return nil, "DENIED" end
        old, new, hookName = row.position_id, pos and pos.id, "MilitaryPositionChanged"
        if old == new then return nil, "UNCHANGED" end
        batch = r.profileBatch(ctx, row, "position_id=" .. r.null(new))
    elseif mode == "exclude" then
        if not r.can(ctx, "exclude", unit.id, target.player) then return nil, "DENIED" end
        local commander, issue = r.commander(ctx.faction, unit.id)
        if issue then return nil, issue end
        removedCommander = commander == id
        if removedCommander and not m.adminAccess(ctx.player, "command.assign", target.player) then
            return nil, "DENIED"
        end
        old, hookName = unit.id, "MilitaryRegimentChanged"
        batch = r.profileBatch(ctx, row, "unit_id=NULL,position_id=NULL,joined_at=NULL")
        r.clearOffice(ctx, row, batch)
        r.closeOther(ctx, id, batch)
    else return nil, "INVALID" end
    local result, code = r.commit(ctx, row.revision+1, batch, "personnel." .. mode, unit.id,
        {value=old,position=row.position_id,commander=removedCommander}, {value=new}, id, target.char:GetName())
    if removedCommander then r.emit(ctx, "MilitaryCommanderChanged", id, id, nil, result) end
    if mode == "exclude" and row.position_id then
        r.emit(ctx, "MilitaryPositionChanged", id, row.position_id, nil, result)
    end
    if hookName then r.emit(ctx, hookName, id, old, new, result) end
    return result, code
end

r.handlers.personnel = change
