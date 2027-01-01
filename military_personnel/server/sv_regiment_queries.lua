local m = ix.military
local r, q = m.rs, m.db.text

local function collection(ctx, pos, parent, page)
    local key = pos and "positions" or "units"
    local manage = m.adminAccess(ctx.player, key .. ".manage")
    local result, rows = {manage=manage, entries={}}, {}
    if parent and not ctx.graph.units[parent] then return nil, "INVALID_UNIT" end
    for _, d in pairs(ctx.graph[key]) do
        if (d.active or manage) and (not parent or (pos and r.matches(d, ctx.graph.units[parent]))
            or (not pos and d.parent == parent)) then rows[#rows+1] = d end
    end
    table.sort(rows, function(a, b) return a.id < b.id end)
    result.pages = math.max(1, math.ceil(#rows/10))
    for i = (page-1)*10+1, math.min(page*10, #rows) do
        local d = table.Copy(rows[i])
        if not manage then d.actions = nil end
        result.entries[#result.entries+1] = d
    end
    if not pos then
        local commanders, err = m.db.query("SELECT unit_id,character_id FROM ix_mps_commanders WHERE " ..
            r.scope(ctx.faction))
        if not commanders then return nil, err end
        local map = {}
        for _, row in ipairs(commanders) do map[row.unit_id] = tonumber(row.character_id) end
        for _, entry in ipairs(result.entries) do entry.commander = map[entry.id] end
    end
    return result
end

local function members(ctx, unit, page, descendants)
    if not ctx.graph.units[unit] or not r.can(ctx, "roster", unit) then return nil, "DENIED" end
    local ids = {q(unit)}
    if descendants and (ctx.graph.units[unit].inherit or m.adminAccess(ctx.player, "personnel.manage")) then
        for id in pairs(ctx.graph.units) do
            if id ~= unit and r.contains(ctx.graph, unit, id) then ids[#ids+1] = q(id) end
        end
    end
    local rows, err = m.db.query("SELECT character_id,unit_id,rank_id,position_id,revision FROM ix_mps_personnel WHERE " ..
        r.scope(ctx.faction) .. " AND unit_id IN (" .. table.concat(ids, ",") ..
        ") ORDER BY character_id LIMIT 10 OFFSET " .. (page-1)*10)
    if not rows then return nil, err end
    for _, row in ipairs(rows) do
        row.character_id = tonumber(row.character_id)
        local _, char = m.rankTarget(row.character_id)
        if char and char:GetFaction() == ctx.character:GetFaction() then row.name = char:GetName() end
    end
    return {entries=rows}
end

local function inspect(ctx, id)
    local target, err = r.target(ctx, id)
    if not target then return nil, err end
    local row = target.row
    local rights = {}
    local visible = id == ctx.id
    for _, action in ipairs({"roster","release","position","exclude"}) do
        rights[action] = r.can(ctx, action, row.unit_id, target.player)
        visible = visible or rights[action]
    end
    rights.transfer = rights.release or m.adminAccess(ctx.player, "transfer.manage", target.player)
    rights.override = m.adminAccess(ctx.player, "hierarchy.override", target.player)
    rights.appoint = m.adminAccess(ctx.player, "command.assign", target.player)
    rights.delegate = row.unit_id and r.command(ctx, "delegate", row.unit_id) and
        r.commander(ctx.faction, row.unit_id) == ctx.id or false
    if not visible and not rights.transfer and not rights.appoint and not rights.delegate then return nil, "DENIED" end
    local commander, issue
    if row.unit_id then commander, issue = r.commander(ctx.faction, row.unit_id) end
    if issue then return nil, issue end
    return {profile=row, name=target.char:GetName(), rights=rights, commander=commander==id}
end

function m.regiments.Query(client, query, opts, done)
    if type(opts) ~= "table" then return done(nil, "INVALID") end
    local page, unit, id, tree = opts.page or 1, opts.unit, opts.target, opts.descendants == true
    if not r.number(page,1,100000) or (unit ~= nil and not r.id(unit)) then return done(nil, "INVALID") end
    m.authorized(client, "regiments", nil, function(ctx)
        ctx.graph, ctx.guards = r.graphs[ctx.faction], {}
        if not ctx.graph then return nil, "INVALID_FACTION" end
        local result, err
        if query == "units" or query == "positions" then
            result, err = collection(ctx, query == "positions", unit, page)
        elseif query == "details" then
            local d = ctx.graph.units[unit]
            local manage = m.adminAccess(client, "units.manage")
            if not d or (not d.active and not manage) then return nil, "INVALID_UNIT" end
            result = {entry=table.Copy(d), manage=manage, roster=r.can(ctx, "roster", unit),
                inbox=r.can(ctx, "review", unit) or r.can(ctx, "release", unit) or r.can(ctx, "accept", unit)}
            if not manage then result.entry.actions = nil end
        elseif query == "members" then result, err = members(ctx, unit, page, tree)
        elseif query == "applications" then result, err = r.inbox(ctx, unit, page)
        elseif query == "inspect" then result, err = inspect(ctx, id)
        else return nil, "INVALID" end
        if not result then return nil, err end
        for _, check in ipairs(ctx.guards) do if not check() then return nil, "STALE" end end
        local own, failure = r.profile(ctx.faction, ctx.id)
        if not own then return nil, failure end
        result.page, result.unit, result.faction = page, unit, ctx.faction
        result.catalogRevision = ctx.graph.revision
        result.rankRevision = m.rankCatalog(ctx.faction).revision
        result.own = {name=ctx.character:GetName(), class=r.class(ctx.character), rank=own.rank_id,
            unit=own.unit_id, position=own.position_id, revision=own.revision}
        return result
    end, done)
end

function m.regiments.Children(client, unit, page, done)
    m.regiments.Query(client, "units", {unit=unit, page=page}, done)
end

function m.positions.Assign(client, id, plan, done)
    if type(plan) ~= "table" then return done(nil, "INVALID") end
    local p = table.Copy(plan)
    p.mode, p.target = "position", id
    m.regiments.Execute(client, "personnel", p, done)
end

local function currentAssignment(client, id, key, field, done)
    m.personnel.Get(client, id, function(profile, err)
        if not profile then return done(nil, err) end
        local entry = r.graphs[profile.factionID][key][profile[field]]
        local result = {revision=profile.revision}
        if entry then
            result.entry = table.Copy(entry)
            result.entry.actions = nil
        end
        done(result)
    end)
end

function m.regiments.Get(client, id, done)
    currentAssignment(client, id, "units", "unitID", done)
end

function m.positions.Get(client, id, done)
    currentAssignment(client, id, "positions", "positionID", done)
end
