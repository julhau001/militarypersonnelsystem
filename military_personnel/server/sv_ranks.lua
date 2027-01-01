local m = ix.military
local ranks, store, text = m.ranks, m.store, m.db.text

-- Replicate only public insignia data, never the personnel record or its permissions.
local assigned = setmetatable({}, {__mode = "k"})
function m.clearRank(client)
    assigned[client] = nil
    if IsValid(client) and client:GetNetVar("mpsRank") then client:SetNetVar("mpsRank", nil) end
end

function m.publishRank(client, character, r)
    if not IsValid(client) or not rawequal(client:GetCharacter(), character) then return end
    if not r then return m.clearRank(client) end
    assigned[client] = r.id
    if not r.active then
        if client:GetNetVar("mpsRank") then client:SetNetVar("mpsRank", nil) end
        return
    end
    local old = client:GetNetVar("mpsRank")
    if old and old.character == character:GetID() and old.id == r.id and old.abbr == r.abbr
        and old.icon == r.icon and old.color == r.color and old.ru == r.ru then return end
    client:SetNetVar("mpsRank", {character = character:GetID(), id = r.id, abbr = r.abbr,
        icon = r.icon, color = r.color, ru = r.ru})
end

function m.refreshRanks(faction)
    for _, client in ipairs(player.GetAll()) do
        local char = client:GetCharacter()
        if char and ix.faction.indices[char:GetFaction()] and
            ix.faction.indices[char:GetFaction()].uniqueID == faction then
            local id = assigned[client]
            if id then m.publishRank(client, char, m.rankCatalog(faction).byID[id]) end
        end
    end
end

function m.rankTarget(id)
    local active = m.indexedPlayer(id)
    if active then return active, active:GetCharacter() end
    -- A character can already be selected before PlayerLoadedCharacter fires.
    for _, client in ipairs(player.GetAll()) do
        local character = client:GetCharacter()
        if character and character:GetID() == id then return client, character end
    end
end

local function profile(faction, id)
    return store.first("SELECT rank_id,revision,unit_id FROM ix_mps_personnel WHERE " ..
        store.scope() .. " AND character_id=" .. id .. " AND faction_id=" .. text(faction))
end

local function compatible(ctx, target, character)
    if target == ctx.offline and target then return target.isCurrent() end
    return m.current(ctx) and IsValid(target) and rawequal(target:GetCharacter(), character)
        and character:GetFaction() == ctx.character:GetFaction()
end

local function hasToken(csv, token)
    return ("," .. csv .. ","):find("," .. token .. ",", 1, true) ~= nil
end

local function eligible(rank, character)
    if rank.classes == "" then return true end
    local class = ix.class.list[character:GetClass()]
    return class and hasToken(rank.classes, class.uniqueID)
end

function ranks.Get(client, id, done)
    m.personnel.Get(client, id, function(record, err)
        if not record then return done(nil, err) end
        done({rank = record.rank, since = record.rankSince, revision = record.revision})
    end)
end

function ranks.Compare(client, left, right, done)
    m.authorized(client, "ranks.list", nil, function(ctx)
        local entries = m.rankCatalog(ctx.faction).byID
        local a, b = entries[left], entries[right]
        if not a or not b or not a.active or not b.active then return nil, "NOT_FOUND" end
        if a.level == b.level then return 0 end
        return a.level > b.level and 1 or -1
    end, done)
end

function m.permissions.HasGameplayAccess(client, action, resource, done)
    if type(action) ~= "string" or not action:match("^[a-z]+$") or #action > 32 or
        type(resource) ~= "string" or not resource:match("^[%w_%.%-]+$") or #resource > 64 then
        return done(nil, "INVALID")
    end
    local char = IsValid(client) and client:IsPlayer() and client:GetCharacter()
    if not char then return done(nil, "NO_CHARACTER") end
    m.authorized(client, "profile.self", char:GetID(), function(ctx)
        local row, err = profile(ctx.faction, ctx.id)
        if not row then return nil, err or "NO_PROFILE" end
        local rank = m.rankCatalog(ctx.faction).byID[row.rank_id]
        if not rank or not rank.active or not eligible(rank, ctx.character)
            or not hasToken(rank.permissions, action .. "." .. resource) then return nil, "DENIED" end
        return true
    end, done)
end

local function validID(id)
    return type(id) == "number" and id > 0 and id <= 4294967295 and id % 1 == 0
end

function ranks.Inspect(client, id, done)
    if not validID(id) then return done(nil, "INVALID") end
    m.authorized(client, "rank.assign", id, function(ctx, recheck)
        local target, character = ctx.rankSubject.player, ctx.rankSubject.char
        if not target or not compatible(ctx, target, character) then return nil, "DENIED" end
        local row, err = profile(ctx.faction, id)
        if not row then return nil, err or "NO_PROFILE" end
        local restore = m.adminAccess(client, "rank.restore", target)
        local override = m.adminAccess(client, "hierarchy.override", target)
        if not recheck() or not compatible(ctx, target, character) then return nil, "DENIED" end
        local catalog = m.rankCatalog(ctx.faction)
        return {characterID = id, name = character:GetName(), revision = tonumber(row.revision),
            rank = m.publicRank(catalog.byID[row.rank_id]), catalogRevision = catalog.revision,
            canRestore = restore, canOverride = override, initiator = ctx.character:GetName()}
    end, done)
end

local function direction(action, old, new)
    if action == "remove" then return old ~= nil end
    if not new or not new.active or (old and old.id == new.id) then return false end
    if action == "promote" then return old and new.level > old.level end
    if action == "demote" then return old and new.level < old.level end
    return action == "assign" or action == "restore"
end

local function allowed(ctx, target, action, old, new, actor, victim, override)
    local own = m.rankCatalog(ctx.faction).byID[actor.rank_id]
    -- A unit boundary, missing seniority or reaching the ceiling needs an audited exception.
    if override then
        if not m.adminAccess(ctx.player, "hierarchy.override", target) then return false end
    elseif not own or not own.active or not eligible(own, ctx.character)
        or (actor.unit_id ~= victim.unit_id and not m.rs.command(ctx, "rank", victim.unit_id))
        or (old and old.level >= own.level)
        or (new and new.level >= own.level) then
        return false
    end
    if target == ctx.player and new and (not old or new.level >= old.level)
        and not m.adminAccess(ctx.player, "rank.selfPromote", target) then return false end
    return action ~= "restore" or m.adminAccess(ctx.player, "rank.restore", target)
end

local function rankValue(rank)
    return rank and text(rank.id) or "NULL"
end

-- Build the same validated history write for a standalone change and for a transfer.
function m.prepareRank(ctx, target, character, victim, action, new, override, revision, request)
    local old = m.rankCatalog(ctx.faction).byID[victim.rank_id]
    if victim.rank_id and not old then return nil, "PROFILE_MISMATCH" end
    if not direction(action, old, new) then return nil, "INVALID_TRANSITION" end
    local actor, issue = profile(ctx.faction, ctx.id)
    if not actor then return nil, issue or "NO_PROFILE" end
    if not compatible(ctx, target, character)
        or not allowed(ctx, target, action, old, new, actor, victim, override)
        or not m.rs.can(ctx, "rank", victim.unit_id, target)
        or not compatible(ctx, target, character) then return nil, "DENIED" end
    if new and not eligible(new, character) then return nil, "CLASS_REQUIRED" end
    local id = character:GetID()
    local ok, veto = pcall(hook.Run, "MilitaryCanChangeRank", ctx.player, id, action, victim.rank_id, new and new.id)
    if not ok or veto == false or not compatible(ctx, target, character) then return nil, "DENIED" end
    local eventID = util.SHA256(ctx.id .. ":" .. request)
    return "INSERT INTO ix_mps_rank_history (schema_id,character_id,revision,faction_id,previous_rank,new_rank," ..
        "changed_at,event_id) VALUES (" .. m.db.scope .. "," .. id .. "," .. revision .. "," ..
        text(ctx.faction) .. "," .. rankValue(old) .. "," .. rankValue(new) .. "," .. os.time() .. "," .. text(eventID) .. ")"
end

local actions = {assign = true, promote = true, demote = true, remove = true, restore = true}

function ranks.Assign(client, id, plan, done)
    if not validID(id) or not m.validRankPlan(plan) then return done(nil, "INVALID") end
    local action, key, override = plan.action, plan.rankID, plan.override
    local request, expected, reason = plan.requestID, plan.expectedRevision, plan.reason
    local version = plan.catalogRevision
    if not actions[action] or (override ~= nil and type(override) ~= "boolean")
        or type(version) ~= "number" or version < 0 or version % 1 ~= 0
        or (action == "remove" and key ~= nil)
        or (action ~= "remove" and (type(key) ~= "string" or #key > 64 or not key:match("^[a-z][a-z0-9_%-]*$"))) then
        return done(nil, "INVALID")
    end

    m.authorized(client, "rank.assign", id, function(ctx, recheck)
        local target, character = ctx.rankSubject.player, ctx.rankSubject.char
        if not target or not compatible(ctx, target, character) then return nil, "DENIED" end
        local digest = util.SHA256(table.concat({"rank", ctx.faction, id, action, key or "",
            expected, version, tostring(override == true), reason}, "\n"))
        local replay, err = store.operation(ctx, request, digest)
        if replay or err then return replay, err end
        local catalog = m.rankCatalog(ctx.faction)
        local victim, failure = profile(ctx.faction, id)
        if not victim then return nil, failure or "NO_PROFILE" end
        if expected ~= tonumber(victim.revision) or version ~= catalog.revision then return nil, "STALE" end
        local old, new = catalog.byID[victim.rank_id], catalog.byID[key]
        if victim.rank_id and not old then return nil, "PROFILE_MISMATCH" end
        if not direction(action, old, new) then return nil, "INVALID_TRANSITION" end
        if action == "restore" then
            local history, problem = store.first("SELECT revision FROM ix_mps_rank_history WHERE " ..
                store.scope() .. " AND faction_id=" .. text(ctx.faction) .. " AND character_id=" .. id ..
                " AND previous_rank=" .. text(key) .. " LIMIT 1")
            if not history then return nil, problem or "NO_HISTORY" end
        end
        local revision = expected + 1
        local history, problem = m.prepareRank(ctx, target, character, victim, action, new, override, revision, request)
        if not history then return nil, problem end
        local now, eventID = os.time(), util.SHA256(ctx.id .. ":" .. request)
        local batch = {history,
            "UPDATE ix_mps_personnel SET revision=" .. revision .. ",rank_id=" .. rankValue(new) ..
                ",rank_since=" .. (new and now or "NULL") .. " WHERE " .. store.scope() .. " AND character_id=" .. id
        }
        local kind = "rank." .. action .. (override and ".override" or "")
        if not m.rs.verifyOffline(ctx) then return nil, "STALE" end
        for _, check in ipairs(ctx.guards) do if not check() then return nil, "STALE" end end
        if not m.current(ctx) then return nil, "SESSION_CHANGED" end
        local result, code = store.commit(ctx, request, digest, revision, batch,
            {kind = kind, subject = ctx.faction, target = id, name = character:GetName(), reason = reason,
                before = old and util.TableToJSON(m.publicRank(old)), after = new and util.TableToJSON(m.publicRank(new)) or "null"})
        if not result then return nil, code end
        if IsValid(target) and rawequal(target:GetCharacter(), character) and
            ix.faction.indices[character:GetFaction()] and
            ix.faction.indices[character:GetFaction()].uniqueID == ctx.faction then
            m.publishRank(target, character, new)
        end
        if not result.replay then
            pcall(hook.Run, "MilitaryRankChanged", {eventID = eventID, operationID = request,
                actorID = ctx.id, characterID = id, old = victim.rank_id, new = key, time = now, action = action})
        end
        return result
    end, done)
end
