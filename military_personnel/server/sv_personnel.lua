local m = ix.military
local db, r, q = m.db, m.rs, m.db.text

-- Never restore a character into another session. Helix owns identity and faction.
local function identity(faction, id)
    return m.store.first("SELECT c.name,c.model,c.steamid,o.class_id,o.observed_at FROM ix_characters c" ..
        " LEFT JOIN ix_mps_observations o ON o.schema_id=c.`schema` AND o.character_id=c.id AND o.faction_id=c.faction" ..
        " WHERE c.`schema`=" .. db.scope .. " AND c.id=" .. id .. " AND c.faction=" .. q(faction))
end

function m.observe(ctx)
    if not m.current(ctx) then return end
    local class = r.class(ctx.character)
    if #class > 128 then return end
    return db.query("REPLACE INTO ix_mps_observations (schema_id,character_id,faction_id,class_id,observed_at)" ..
        " VALUES (" .. db.scope .. "," .. ctx.id .. "," .. q(ctx.faction) .. "," .. q(class) .. "," .. os.time() .. ")")
end

function r.offlineTarget(ctx, id)
    local unchanged = m.watchOffline(id)
    local data, err = identity(ctx.faction, id)
    if not data or not data.steamid or not data.name then return nil, err or "TARGET_UNAVAILABLE" end
    local faction = ctx.character:GetFaction()
    local char = {
        GetName=function() return data.name end, GetID=function() return id end,
        GetFaction=function() return faction end, GetClass=function() return nil end,
        GetModel=function() return data.model end
    }
    local function valid()
        return unchanged() and m.current(ctx) and not m.rankTarget(id)
    end
    if not valid() then return nil, "STALE" end
    ctx.guards[#ctx.guards+1] = valid
    ctx.offline = {id=id, owner=tostring(data.steamid), isCurrent=valid}
    local row, failure = r.profile(ctx.faction, id)
    if not row then return nil, failure end
    return {player=ctx.offline, char=char, id=id, owner=ctx.offline.owner, row=row,
        offline=true, lastClass=data.class_id, observed=tonumber(data.observed_at)}
end

function r.verifyOffline(ctx)
    local offline = ctx.offline
    if not offline then return true end
    local data = identity(ctx.faction, offline.id)
    return data and tostring(data.steamid) == offline.owner and offline.isCurrent()
end

function r.offlineAccess(ctx, target, unit)
    return m.adminAccess(ctx.player, "personnel.offline", target)
        or (unit and r.command(ctx, "offline", unit))
end

local function summary(ctx, row, name, class, online)
    local unit = ctx.graph.units[row.unit_id]
    local position = ctx.graph.positions[row.position_id]
    local rank = m.rankCatalog(ctx.faction).byID[row.rank_id]
    return {character_id=tonumber(row.character_id), name=name, online=online, class=class,
        rank_id=row.rank_id, rank=rank and rank.abbr, icon=rank and rank.icon, unit_id=row.unit_id,
        unit=unit and unit.name, position_id=row.position_id, position=position and position.name}
end

local function serviceHistory(id, page, admin)
    local rows, err = db.query("SELECT event_type AS kind,subject,before_value AS old_data,after_value AS new_data," ..
        "occurred_at" .. (admin and ",actor_name,reason" or "") .. " FROM ix_mps_events WHERE " ..
        m.store.scope() .. " AND target_id=" .. id .. " AND (event_type LIKE 'rank.%' OR event_type IN (" ..
        "'unit.transfer','unit.join','personnel.appoint','personnel.dismiss','personnel.position','personnel.exclude'))" ..
        " ORDER BY occurred_at DESC,event_id DESC LIMIT 11 OFFSET " .. (page-1)*10)
    if not rows then return nil, err end
    local entries = {}
    for i, row in ipairs(rows) do
        if i > 10 then break end
        local changes = m.unpackChanges({kind=row.kind,subject=row.subject,before=row.old_data,after=row.new_data})
        entries[i] = {time=tonumber(row.occurred_at), changes=changes, actor=row.actor_name, reason=row.reason}
    end
    return entries, nil, #rows > 10
end

function r.card(ctx, id, page)
    local target = r.target(ctx, id)
    if not target then return nil, "DENIED" end
    local row, own = target.row, id == ctx.id
    local admin = not own and m.adminAccess(ctx.player, "record.history", target.player)
    local command = not own and not admin and row.unit_id and r.command(ctx, "history", row.unit_id)
    local roster = not own and (admin or command or r.can(ctx,"roster",row.unit_id,target.player))
    local recognized = not target.offline and ctx.character.DoesRecognize and ctx.character:DoesRecognize(id)
    if not own and not roster and not recognized then return nil, "DENIED" end
    local card = summary(ctx,row,target.char:GetName(),target.lastClass or r.class(target.char),not target.offline)
    card.model = target.char:GetModel()
    local unit = ctx.graph.units[row.unit_id]
    local rank = m.rankCatalog(ctx.faction).byID[row.rank_id]
    card.emblem, card.title = unit and unit.icon, rank and rank.ru
    if own or roster then
        card.observed, card.revision = target.observed, row.revision
        card.rankSince, card.joinedAt = tonumber(row.rank_since), tonumber(row.joined_at)
        card.management = roster or nil
    else
        card.class = nil
    end
    if own or admin or command then
        local entries, err, more = serviceHistory(id, page, admin)
        if not entries then return nil, err end
        card.history, card.more = entries, more
    end
    if not r.verifyOffline(ctx) then return nil, "STALE" end
    return {card=card}
end

-- Merge live values for the bounded set of connected players with Helix's
-- persisted identities. Never treat another character of the same account as online.
local function liveFields(ctx)
    local names, classes, online, foreign = {}, {}, {}, {}
    for _, client in ipairs(player.GetAll()) do
        local peer = m.session(client)
        if peer then
            local function current() return m.current(peer) end
            ctx.guards[#ctx.guards+1] = current
            if peer.faction == ctx.faction then
                local when = " WHEN " .. peer.id .. " THEN "
                names[#names+1] = when .. q(peer.character:GetName())
                classes[#classes+1] = when .. q(r.class(peer.character))
                online[#online+1] = peer.id
            else
                foreign[#foreign+1] = peer.id
            end
        end
    end
    if #online == 0 then return end
    return "CASE p.character_id" .. table.concat(names) .. " ELSE c.name END",
        "CASE p.character_id" .. table.concat(classes) .. " ELSE o.class_id END",
        "p.character_id IN (" .. table.concat(online,",") .. ")",
        #foreign > 0 and (" AND p.character_id NOT IN (" .. table.concat(foreign,",") .. ")") or ""
end

function r.roster(ctx, opts, legacy)
    local unit = opts.unit
    if not unit then
        local own, err = r.profile(ctx.faction,ctx.id)
        if not own then return nil, err end
        unit = own.unit_id
    end
    if not unit and not legacy and m.adminAccess(ctx.player,"personnel.manage") then
        local choices = {}
        for id, entry in pairs(ctx.graph.units) do
            if entry.active and not entry.parent then choices[#choices+1] = id end
        end
        table.sort(choices)
        unit = choices[1]
    end
    local root = ctx.graph.units[unit]
    if not root or not r.can(ctx,"roster",unit) then return nil,"DENIED" end
    local ids = {q(unit)}
    if opts.descendants == true and (root.inherit or m.adminAccess(ctx.player,"personnel.manage")) then
        for id in pairs(ctx.graph.units) do
            if id ~= unit and r.contains(ctx.graph,unit,id) then ids[#ids+1] = q(id) end
        end
    end
    local setting, issue = m.store.setting("pageSize")
    if not setting then return nil, issue end
    local limit = legacy and 10 or opts.limit or math.min(20,setting.value)
    if not r.number(limit,1,50) or (opts.sort and opts.sort~="name" and opts.sort~="level") then
        return nil,"INVALID"
    end
    limit = math.min(limit,setting.value)
    local name, class, active, exclude = liveFields(ctx)
    if not name then return nil,"STALE" end
    local source = "SELECT p.character_id,p.unit_id,p.position_id,p.rank_id,p.revision," .. name ..
        " AS full_name," .. class .. " AS class_id, CASE WHEN " .. active .. " THEN 1 ELSE 0 END AS online_now," ..
        "COALESCE(k.seniority,-1) AS seniority FROM ix_mps_personnel p" ..
        " LEFT JOIN ix_characters c ON c.id=p.character_id AND c.`schema`=p.schema_id AND c.faction=p.faction_id" ..
        " LEFT JOIN ix_mps_observations o ON o.schema_id=p.schema_id AND o.character_id=p.character_id AND o.faction_id=p.faction_id" ..
        " LEFT JOIN ix_mps_ranks k ON k.schema_id=p.schema_id AND k.rank_id=p.rank_id AND k.faction_id=p.faction_id" ..
        " WHERE p.schema_id=" .. db.scope .. " AND p.faction_id=" .. q(ctx.faction) ..
        " AND p.unit_id IN (" .. table.concat(ids,",") .. ")" .. exclude
    local filters = {"full_name IS NOT NULL"}
    for _, key in ipairs({"rank","position","class"}) do
        if opts[key] ~= nil then
            if not r.str(opts[key],128) then return nil,"INVALID" end
            filters[#filters+1] = key .. "_id=" .. q(opts[key])
        end
    end
    if opts.online ~= nil then
        if type(opts.online) ~= "boolean" then return nil,"INVALID" end
        filters[#filters+1] = "online_now=" .. (opts.online and 1 or 0)
    end
    if opts.search ~= nil then
        if not r.str(opts.search,128) then return nil,"INVALID" end
        local number = opts.search:match("^#?(%d+)$")
        local search = "INSTR(LOWER(full_name),LOWER(" .. q(opts.search) .. "))>0"
        if number and r.number(tonumber(number),1,4294967295) then search = "character_id=" .. tonumber(number) end
        filters[#filters+1] = search
    end
    local byLevel = opts.sort=="level"
    local key = byLevel and "seniority" or "LOWER(full_name)"
    local cursor = opts.cursor
    if cursor then
        if type(cursor)~="table" or not r.number(cursor.id,1,4294967295) or
            (byLevel and not r.number(cursor.value,-1,65535)) or
            (not byLevel and not r.str(cursor.value,1024)) then return nil,"INVALID" end
        local value = byLevel and cursor.value or q(cursor.value)
        filters[#filters+1] = "(" .. key .. (byLevel and "<" or ">") .. value .. " OR (" .. key ..
            "=" .. value .. " AND character_id>" .. cursor.id .. "))"
    end
    local rows, err = db.query("SELECT roster.*," .. key .. " AS sort_value FROM (" .. source ..
        ") roster WHERE " .. table.concat(filters," AND ") .. " ORDER BY " .. key ..
        (byLevel and " DESC" or "") .. ",character_id LIMIT " .. (limit+1) ..
        (legacy and (" OFFSET " .. ((opts.page or 1)-1)*limit) or ""))
    if not rows then return nil,err end
    local result = {entries={},unit=unit}
    for i, row in ipairs(rows) do
        if i>limit then
            local last = rows[limit]
            result.cursor = {id=tonumber(last.character_id),value=byLevel and tonumber(last.sort_value) or last.sort_value}
            break
        end
        local entry = summary(ctx,row,row.full_name,row.class_id,tonumber(row.online_now)==1)
        if legacy then entry.revision=tonumber(row.revision) end
        result.entries[i] = entry
    end
    return result
end

function m.personnel.List(client, unit, opts, done)
    if type(opts)~="table" then return done(nil,"INVALID") end
    local query = table.Copy(opts)
    query.unit = unit
    m.regiments.Query(client,"roster",query,done)
end

function m.personnel.Card(client, id, page, done)
    m.regiments.Query(client,"profile",{target=id,page=page},done)
end
