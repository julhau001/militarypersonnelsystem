local m = ix.military
local db, text = m.db, m.db.text
m.personnel, m.settings, m.logs = {}, {}, {}

local function scope()
    return "schema_id=" .. db.scope
end

local function first(statement)
    local rows, err = db.query(statement)
    if not rows then return nil, err end
    return rows[1]
end

local function operation(ctx, request, digest)
    local row, err = first("SELECT payload_digest,result_revision FROM ix_mps_operations WHERE " ..
        scope() .. " AND actor_id=" .. ctx.id .. " AND request_id=" .. text(request))
    if not row then return nil, err end
    if row.payload_digest ~= digest then return nil, "REQUEST_CONFLICT" end
    return {revision = tonumber(row.result_revision), replay = true}
end

-- Reserve the operation first, then commit the change and its audit entry together.
local function commit(ctx, request, digest, revision, change, event)
    local now = os.time()
    local eventID = util.SHA256(ctx.id .. ":" .. request)
    local name = text(ctx.id == 0 and "MPS" or ctx.character:GetName())
    local target = event.self and (ctx.id .. "," .. name) or "NULL,NULL"
    if event.target then target = event.target .. "," .. text(event.name) end
    local batch = {
        "INSERT INTO ix_mps_operations (schema_id,actor_id,request_id,payload_digest,result_revision,created_at)" ..
            " VALUES (" .. db.scope .. "," .. ctx.id .. "," .. text(request) .. "," .. text(digest) ..
            "," .. revision .. "," .. now .. ")",
    }
    if type(change) == "string" then change = {change} end
    for _, statement in ipairs(change) do batch[#batch + 1] = statement end
    batch[#batch + 1] = "INSERT INTO ix_mps_events (schema_id,event_id,actor_id,actor_name,request_id,event_type,target_id," ..
            "target_name,subject,before_value,after_value,reason,occurred_at) VALUES (" ..
            db.scope .. "," .. text(eventID) .. "," .. ctx.id .. "," .. name .. "," .. text(request) ..
            "," .. text(event.kind) .. "," .. target .. "," .. text(event.subject) .. "," ..
            (event.before and text(event.before) or "NULL") .. "," .. text(event.after) .. "," ..
            text(event.reason) .. "," .. now .. ")"
    local notify = m.queueNotice(ctx, event, batch, now, eventID)
    local ok, err = db.transaction(batch)
    if not ok then
        -- A lost response or driver retry may mask an already successful commit.
        local recorded, lookup = operation(ctx, request, digest)
        if recorded then return recorded end
        if lookup == "REQUEST_CONFLICT" then return nil, lookup end
        if lookup or err == "COMMIT_UNKNOWN" then
            m.stop("COMMIT_UNKNOWN")
            return nil, "COMMIT_UNKNOWN"
        end
        return nil, err
    end
    if not pcall(hook.Run, "MilitaryCoreCommitted", eventID, event.kind, ctx.id, revision) then
        ErrorNoHalt("[MPS] Ошибка слушателя MilitaryCoreCommitted.\n")
    end
    if notify then
        local client = m.rankTarget(event.target)
        local recipient = client and m.session(client)
        if recipient and recipient.faction == ctx.faction then
            m.dispatch(function() return m.deliver(recipient) end, function() end)
        end
    end
    return {revision = revision, replay = false}
end

m.store = {commit = commit, operation = operation, first = first, scope = scope}

function m.personnel.Get(player, id, done)
    m.authorized(player, "profile.self", id, function(ctx)
        local row, err = first("SELECT faction_id,rank_id,unit_id,position_id,rank_since,joined_at,revision" ..
            " FROM ix_mps_personnel WHERE " .. scope() .. " AND character_id=" .. ctx.id)
        if err then return nil, err end
        if not m.current(ctx) then return nil, "SESSION_CHANGED" end
        if not row then
            local default = m.rankCatalog(ctx.faction).default
            local since = default and os.time()
            local initial = default and (text(default) .. "," .. since) or "NULL,NULL"
            local created, failure = commit(ctx, "init", util.SHA256(ctx.faction), 1,
                "INSERT INTO ix_mps_personnel (schema_id,character_id,faction_id,rank_id,rank_since,revision) VALUES (" ..
                    db.scope .. "," .. ctx.id .. "," .. text(ctx.faction) .. "," .. initial .. ",1)",
                {kind = "profile.created", subject = "faction", after = ctx.faction .. (default and ("/" .. default) or ""),
                    reason = "Создание кадрового профиля", self = true})
            if not created then return nil, failure end
            if created.replay then return nil, "PROFILE_RECHECK" end
            row = {faction_id = ctx.faction, rank_id = default, rank_since = since, revision = 1}
        end
        if row.faction_id ~= ctx.faction then return nil, "FACTION_MISMATCH" end
        local rank = m.rankCatalog(ctx.faction).byID[row.rank_id]
        m.publishRank(ctx.player, ctx.character, rank)
        return {
            rank = rank and m.publicRank(rank),
            characterID = ctx.id, name = ctx.character:GetName(), factionID = row.faction_id,
            classIndex = ctx.character:GetClass(), rankID = row.rank_id, unitID = row.unit_id,
            positionID = row.position_id, rankSince = tonumber(row.rank_since),
            joinedAt = tonumber(row.joined_at), revision = tonumber(row.revision)
        }
    end, done)
end

local function setting(key)
    local row, err = first("SELECT revision,setting_value FROM ix_mps_settings WHERE " .. scope() ..
        " AND setting_key=" .. text(key) .. " ORDER BY revision DESC LIMIT 1")
    if err then return nil, err end
    if not row then return {revision = 0, value = m.config.settings[key].default} end
    return {revision = tonumber(row.revision), value = tonumber(row.setting_value)}
end

m.store.setting = setting

function m.settings.Get(player, key, done)
    if not m.config.settings[key] then return done(nil, "INVALID") end
    m.authorized(player, "config.manage", nil, function(ctx, recheck)
        local result, err = setting(key)
        if not recheck() then return nil, "DENIED" end
        return result, err
    end, done)
end

local function integer(value, low, high)
    return type(value) == "number" and value >= low and value <= high and value % 1 == 0
end

function m.settings.Set(player, key, value, plan, done)
    local spec = m.config.settings[key]
    if not spec or not integer(value, spec.min, spec.max) or type(plan) ~= "table" then
        return done(nil, "INVALID")
    end
    local request, expected, reason = plan.requestID, plan.expectedRevision, plan.reason
    if type(request) ~= "string" or #request < 8 or #request > 64 or not request:match("^[%w_%-]+$")
        or not integer(expected, 0, 2147483646) or type(reason) ~= "string" or #reason > 512
        or not reason:find("%S") or reason:find("%c") or not utf8.len(reason) then
        return done(nil, "INVALID")
    end
    local digest = util.SHA256(table.concat({"config", key, value, expected, reason}, ":"))
    m.authorized(player, "config.manage", nil, function(ctx, recheck)
        local previous, err = operation(ctx, request, digest)
        if previous or err then return previous, err end
        if key == "unitDepth" and not m.rs.depthAllowed(value) then return nil, "DEPTH" end
        local old, failure = setting(key)
        if not old then return nil, failure end
        if old.revision ~= expected then return nil, "STALE" end
        if not recheck() then return nil, "DENIED" end
        local revision = expected + 1
        return commit(ctx, request, digest, revision,
            "INSERT INTO ix_mps_settings (schema_id,setting_key,revision,setting_value) VALUES (" ..
                db.scope .. "," .. text(key) .. "," .. revision .. "," .. value .. ")",
            {kind = "config.changed", subject = key, before = tostring(old.value),
                after = tostring(value), reason = reason})
    end, done)
end

function m.logs.List(player, opts, done)
    if type(opts) ~= "table" then return done(nil, "INVALID") end
    local limit, before, event = opts.limit, opts.beforeTime, opts.beforeID
    if limit == nil then limit = 25 end
    if not integer(limit, 1, 50) or ((before ~= nil or event ~= nil) and
        (not integer(before, 0, 9999999999) or type(event) ~= "string" or
        #event ~= 64 or not event:match("^%x+$"))) then return done(nil, "INVALID") end
    local id,kind,search,from,to=opts.characterID,opts.kind,opts.search,opts.from,opts.to
    if (id~=nil and not integer(id,1,4294967295)) or (kind~=nil and not m.rs.str(kind,64))
        or (search~=nil and not m.rs.str(search,96)) or (from~=nil and not integer(from,0,9999999999))
        or (to~=nil and not integer(to,0,9999999999)) or (from and to and from>=to) then
        return done(nil,"INVALID")
    end
    m.authorized(player, "logs.view", nil, function(ctx, recheck)
        local filter = ""
        if before then
            filter = " AND (occurred_at<" .. before .. " OR (occurred_at=" .. before ..
                " AND event_id<" .. text(event) .. "))"
        end
        if id then filter=filter .. " AND (actor_id=" .. id .. " OR target_id=" .. id .. ")" end
        if kind then filter=filter .. " AND event_type=" .. text(kind) end
        if from then filter=filter .. " AND occurred_at>=" .. from end
        if to then filter=filter .. " AND occurred_at<" .. to end
        if search then
            local value=text(search)
            filter=filter .. " AND (INSTR(LOWER(actor_name),LOWER(" .. value .. "))>0" ..
                " OR INSTR(LOWER(target_name),LOWER(" .. value .. "))>0" ..
                " OR INSTR(LOWER(reason),LOWER(" .. value .. "))>0)"
        end
        local rows, err = db.query("SELECT event_id,actor_id,actor_name,event_type,target_id,target_name," ..
            "subject,before_value,after_value,reason,occurred_at FROM ix_mps_events WHERE " .. scope() ..
            filter .. " ORDER BY occurred_at DESC,event_id DESC LIMIT " .. limit)
        if not recheck() then return nil, "DENIED" end
        return rows, err
    end, done)
end
