local m = ix.military
local db, q, store = m.db, m.db.text, m.store
local r = {graphs = {}, handlers = {}, config = m.config.regiments}
m.rs, m.regiments, m.positions, m.applications = r, {}, {}, {}

function r.policy(faction, setting)
    local overrides = r.config.factions[faction]
    if overrides and overrides[setting] ~= nil then return overrides[setting] end
    return r.config[setting]
end

function r.scope(faction)
    return store.scope() .. " AND faction_id=" .. q(faction)
end

function r.id(s)
    return type(s) == "string" and #s <= 64 and s:match("^[a-z][a-z0-9_%-]*$")
end

function r.number(n, low, high)
    return type(n) == "number" and n % 1 == 0 and n >= low and n <= high
end

function r.str(s, length, optional)
    return type(s) == "string" and #s <= length and not s:find("%c") and utf8.len(s)
        and ((optional and s == "") or s:find("%S"))
end

function r.null(s)
    return s and q(s) or "NULL"
end

function r.has(csv, action)
    return ("," .. csv .. ","):find("," .. action .. ",", 1, true) ~= nil
end

function r.reserve(ctx, key, revision)
    return "INSERT INTO ix_mps_rs_versions (schema_id,faction_id,object_key,revision) VALUES (" ..
        db.scope .. "," .. q(ctx.faction) .. "," .. q(key) .. "," .. revision .. ")"
end

function r.eventID(ctx)
    return util.SHA256(ctx.id .. ":" .. ctx.plan.requestID)
end

function r.commit(ctx, revision, batch, kind, subject, before, after, target, name)
    if not r.verifyOffline(ctx) then return nil, "STALE" end
    if not m.current(ctx) then return nil, "SESSION_CHANGED" end
    for _, check in ipairs(ctx.guards) do
        if not check() then return nil, "STALE" end
    end
    local result, err = store.commit(ctx, ctx.plan.requestID, ctx.digest, revision, batch,
        {kind=kind, subject=subject, reason=ctx.plan.reason, target=target, name=name,
            before=before and util.TableToJSON(before), after=util.TableToJSON(after)})
    if result then result.eventID = r.eventID(ctx) end
    return result, err
end

-- Flat DTOs only. Copy scalars before queueing and hash in deterministic field order.
function m.regiments.Execute(client, operation, input, done)
    local handler = r.handlers[operation]
    if not handler or not m.validRankPlan(input) then return done(nil, "INVALID") end
    local plan, keys = {}, {}
    for key, value in pairs(input) do
        if type(key) ~= "string" or not key:match("^[%a]+$") or #key > 32 or #keys >= 32 then
            return done(nil, "INVALID")
        end
        local t = type(value)
        if not ((t == "string" and r.str(value, 1024, true)) or t == "boolean"
            or r.number(value, 0, 4294967295)) then return done(nil, "INVALID") end
        keys[#keys + 1], plan[key] = key, value
    end
    table.sort(keys)
    local fields = {operation}
    for _, k in ipairs(keys) do fields[#fields + 1] = k .. "=" .. type(plan[k]) .. ":" .. tostring(plan[k]) end
    m.authorized(client, "regiments", nil, function(ctx)
        ctx.plan, ctx.graph, ctx.guards = plan, r.graphs[ctx.faction], {}
        if not ctx.graph then return nil, "INVALID_FACTION" end
        ctx.digest = util.SHA256(ctx.faction .. "\n" .. table.concat(fields, "\n"))
        local replay, err = store.operation(ctx, plan.requestID, ctx.digest)
        if replay then replay.eventID = r.eventID(ctx) end
        if replay or err then return replay, err end
        return handler(ctx, plan)
    end, done)
end

local function labels(p, position)
    local out = {name=p.name, abbr=p.abbr, description=p.description or "", icon=p.icon or "",
        color=p.color or "#ABC18A", short=p.short or p.abbr, en=p.en or ""}
    if not r.str(out.name, 160) or not r.str(out.abbr, 16) or not r.str(out.short, 80)
        or not r.str(out.description, 512, true) or not r.str(out.en, 160, not position)
        or not r.str(out.color, 7) or not out.color:match("^#%x%x%x%x%x%x$")
        or not r.str(out.icon, 192, true) or (out.icon ~= "" and not out.icon:match("^mps/[%w_%-/]+%.png$")) then return end
    return out
end

local known = {roster=true, review=true, release=true, accept=true, position=true,
    exclude=true, delegate=true, rank=true, offline=true, history=true, chat=true}
local function normalize(p, position)
    if not r.id(p.id) then return end
    local d = labels(p, position)
    if not d then return end
    d.id, d.actions, d.classes = p.id, p.actions or "", p.classes or ""
    d.minLevel, d.active = p.minLevel or 0, p.active ~= false
    if not r.number(d.minLevel, 0, 65535) or not r.str(d.actions, 192, true)
        or not r.str(d.classes, 256, true) or d.classes:find("[^%w_%,%-]") then return end
    for action in d.actions:gmatch("[^,]+") do if not known[action] then return end end
    for _, key in ipairs({"active","accepting","inherit"}) do
        if p[key] ~= nil and type(p[key]) ~= "boolean" then return end
    end
    d.kind = p.kind ~= "" and p.kind or nil
    if d.kind and not r.str(d.kind, 64) then return end
    if position then
        d.unit = p.unit ~= "" and p.unit or nil
        if d.unit and (not r.id(d.unit) or d.kind) or (not d.unit and not d.kind) then return end
    else
        d.parent = p.parent ~= "" and p.parent or nil
        if not d.kind or (d.parent and not r.id(d.parent)) then return end
        d.accepting, d.inherit = p.accepting == true, p.inherit == true
    end
    return d
end

function r.matches(pos, unit)
    return pos and unit and pos.active and unit.active and
        (pos.unit == unit.id or (not pos.unit and pos.kind == unit.kind))
end

local function validate(g, limit)
    for _, unit in pairs(g.units) do
        local current, seen, depth = unit, {}, 0
        while current do
            if seen[current.id] then return nil, "CYCLE" end
            seen[current.id], depth = true, depth + 1
            if depth > limit then return nil, "DEPTH" end
            if not current.parent then break end
            current = g.units[current.parent]
            if not current or (unit.active and not current.active) then return nil, "INVALID_PARENT" end
        end
    end
    for _, pos in pairs(g.positions) do
        if pos.unit and not g.units[pos.unit] then return nil, "INVALID_UNIT" end
    end
    return true
end

function r.depthAllowed(value)
    for _, graph in pairs(r.graphs) do if not validate(graph, value) then return false end end
    return true
end

function r.contains(g, root, id)
    local node = g.units[id]
    while node do
        if node.id == root then return true end
        node = g.units[node.parent]
    end
    return false
end

local function insert(faction, d, pos)
    local values = db.scope .. "," .. q(faction) .. "," .. q(d.id) .. ","
    local common = (d.active and 1 or 0) .. "," .. d.minLevel .. "," .. q(d.classes) .. "," ..
        q(d.actions) .. "," .. q(util.TableToJSON(labels(d, pos))) .. ")"
    if pos then
        return "INSERT INTO ix_mps_positions (schema_id,faction_id,position_id,unit_id,unit_type,active," ..
            "min_level,classes,actions,labels) VALUES (" .. values .. r.null(d.unit) .. "," .. r.null(d.kind) .. "," .. common
    end
    return "INSERT INTO ix_mps_units (schema_id,faction_id,unit_id,parent_id,unit_type,accepting,inherit_scope," ..
        "active,min_level,classes,actions,labels) VALUES (" .. values .. r.null(d.parent) .. "," .. q(d.kind) ..
        "," .. (d.accepting and 1 or 0) .. "," .. (d.inherit and 1 or 0) .. "," .. common
end

local function loadCollection(faction, g, pos)
    local collection = pos and g.positions or g.units
    local rows, err = db.query("SELECT * FROM ix_mps_" .. (pos and "positions" or "units") ..
        " WHERE " .. r.scope(faction))
    if not rows then return nil, err end
    for _, row in ipairs(rows) do
        local p = util.JSONToTable(row.labels, false, true)
        if not p then return nil, "INVALID_DEFINITION" end
        p.id, p.parent, p.kind = row.position_id or row.unit_id, row.parent_id, row.unit_type
        if pos then p.unit = row.unit_id end
        p.active, p.inherit, p.accepting = tonumber(row.active)==1, tonumber(row.inherit_scope)==1, tonumber(row.accepting)==1
        p.minLevel, p.actions, p.classes = tonumber(row.min_level), row.actions, row.classes
        local d = normalize(p, pos)
        if not d then return nil, "INVALID_DEFINITION" end
        collection[d.id] = d
    end
    return true
end

function r.load()
    local limit, err = store.setting("unitDepth")
    if not limit then return nil, err end
    for _, f in pairs(ix.faction.indices) do
        local id = f.uniqueID
        if r.policy(id, "distinctSigners") and not r.policy(id, "dualApproval") then
            return nil, "INVALID_APPROVAL_POLICY"
        end
        local head, failure = store.first("SELECT revision FROM ix_mps_rs_versions WHERE " ..
            r.scope(id) .. " AND object_key='catalog' ORDER BY revision DESC LIMIT 1")
        if failure then return nil, failure end
        local g = {units={}, positions={}, revision=head and tonumber(head.revision) or 0}
        local seed = m.regimentSeeds[id]
        if head then
            for _, pos in ipairs({false,true}) do
                local ok, issue = loadCollection(id, g, pos)
                if not ok then return nil, issue end
            end
        elseif seed then
            local batch = {r.reserve({faction=id}, "catalog", 1)}
            for _, key in ipairs({"units", "positions"}) do
                for _, input in ipairs(seed[key] or {}) do
                    local d = normalize(input, key == "positions")
                    if not d or g[key][d.id] then return nil, "INVALID_SEED" end
                    g[key][d.id] = d
                    batch[#batch+1] = insert(id, d, key == "positions")
                end
            end
            local ok, issue = validate(g, limit.value)
            if not ok then return nil, issue end
            local snapshot = util.TableToJSON(seed)
            if #snapshot > 60000 then return nil, "SEED_TOO_LARGE" end
            ok, issue = store.commit({id=0}, util.SHA256("regiments:" .. id), util.SHA256(snapshot), 1, batch,
                {kind="units.seed", subject=id, reason="Инициализация структуры", after=snapshot})
            if not ok then return nil, issue end
            g.revision = 1
        end
        local valid, problem = validate(g, limit.value)
        if not valid then return nil, problem end
        r.graphs[id] = g
    end
    return true
end

local function manage(ctx, p, pos)
    local g, key = ctx.graph, pos and "positions" or "units"
    local privilege = key .. ".manage"
    if not m.adminAccess(ctx.player, privilege) then return nil, "DENIED" end
    if p.expectedRevision ~= g.revision then return nil, "STALE" end
    if not r.id(p.id) then return nil, "INVALID" end
    local old, nextRow = g[key][p.id]
    if p.mode == "create" or p.mode == "edit" then
        if (p.mode == "create") == (old ~= nil) then return nil, "ID_CONFLICT" end
        nextRow = normalize(p, pos)
        if not nextRow then return nil, "INVALID_DEFINITION" end
    elseif old and p.mode == "archive" then
        nextRow = table.Copy(old)
        nextRow.active = false
    elseif not old or p.mode ~= "delete" then return nil, "INVALID" end

    local test = table.Copy(g)
    test[key][p.id] = nextRow
    local limit, err = store.setting("unitDepth")
    if not limit then return nil, err end
    local ok, issue = validate(test, limit.value)
    if not ok then return nil, issue end
    local column = pos and "position_id" or "unit_id"
    local filter = r.scope(ctx.faction) .. " AND " .. column .. "=" .. q(p.id)
    if old then
        local used, failure = store.first("SELECT character_id FROM ix_mps_personnel WHERE " .. filter .. " LIMIT 1")
        if failure then return nil, failure end
        if used and (not nextRow or not nextRow.active or old.kind ~= nextRow.kind or old.unit ~= nextRow.unit
            or (pos and (old.classes ~= nextRow.classes or old.minLevel ~= nextRow.minLevel))) then return nil, "IN_USE" end
        if not pos and (not nextRow or not nextRow.active) then
            local open, problem = store.first("SELECT application_id FROM ix_mps_applications WHERE " ..
                r.scope(ctx.faction) .. " AND destination_id=" .. q(p.id) ..
                " AND status_code='Pending' AND (expires_at=0 OR expires_at>" .. os.time() .. ") LIMIT 1")
            if problem or open then return nil, problem or "IN_USE" end
        end
    end
    local revision = g.revision + 1
    local batch = {r.reserve(ctx, "catalog", revision)}
    if p.mode == "create" then
        local retired, problem = store.first("SELECT revision FROM ix_mps_rs_versions WHERE " .. r.scope(ctx.faction) ..
            " AND object_key=" .. q(key .. ":" .. p.id) .. " LIMIT 1")
        if retired or problem then return nil, problem or "ID_RETIRED" end
    end
    if old then batch[#batch+1] = "DELETE FROM ix_mps_" .. key .. " WHERE " .. filter end
    if nextRow then batch[#batch+1] = insert(ctx.faction, nextRow, pos)
    else batch[#batch+1] = r.reserve(ctx, key .. ":" .. p.id, 1) end
    if not m.adminAccess(ctx.player, privilege) then return nil, "DENIED" end
    local result, code = r.commit(ctx, revision, batch, key .. "." .. p.mode, p.id, old, nextRow or {})
    if result then test.revision = revision r.graphs[ctx.faction] = test end
    return result, code
end

r.handlers.unit = function(ctx, p) return manage(ctx, p, false) end
r.handlers.position = function(ctx, p) return manage(ctx, p, true) end
