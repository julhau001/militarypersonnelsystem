local m = ix.military
local r, store, db, q = m.rs, m.store, m.db, m.db.text

function r.live(a)
    return a.status_code == "Pending" and (tonumber(a.expires_at) == 0 or tonumber(a.expires_at) > os.time())
end

-- Expiry is enforced even before the next sweep. Clear expired uniqueness slots on inbox access.
local function sweep()
    return db.query("UPDATE ix_mps_applications SET status_code='Expired',slot_key=NULL,revision=revision+1 " ..
        "WHERE " .. store.scope() .. " AND status_code='Pending' AND expires_at>0 AND expires_at<=" .. os.time())
end

function r.closeOther(ctx, id, batch, except)
    batch[#batch+1] = "UPDATE ix_mps_applications SET status_code='Withdrawn',slot_key=NULL,revision=revision+1," ..
        "decision=" .. q("Изменилось членство") .. ",decided_by=" .. ctx.id .. " WHERE " ..
        r.scope(ctx.faction) .. " AND character_id=" .. id .. " AND status_code='Pending'" ..
        (except and " AND application_id<>" .. q(except) or "")
end

function r.finish(ctx, a, batch, status, signatures)
    local rev = tonumber(a.revision)+1
    batch[#batch+1] = r.reserve(ctx, "request:" .. a.application_id, rev)
    local reviewed = a.reviewed and (",profile_revision=" .. a.reviewed.revision ..
        ",transfer_plan=" .. q(util.TableToJSON(a.reviewed.plan))) or ""
    batch[#batch+1] = "UPDATE ix_mps_applications SET status_code=" .. q(status) .. reviewed .. ",revision=" .. rev ..
        (status ~= "Pending" and ",slot_key=NULL" or "") .. ",decision=" .. q(ctx.plan.reason) ..
        ",decided_by=" .. ctx.id .. ",release_id=" .. (signatures.release or "NULL") ..
        ",accept_id=" .. (signatures.accept or "NULL") .. " WHERE " .. r.scope(ctx.faction) ..
        " AND application_id=" .. q(a.application_id)
end

function r.submit(ctx, target, plan, kind, signatures)
    local row = target.row
    local ok, err = sweep()
    if not ok then return nil, err end
    local slot = target.id .. ":" .. plan.destination
    local duplicate, issue = store.first("SELECT application_id FROM ix_mps_applications WHERE " ..
        store.scope() .. " AND slot_key=" .. q(slot))
    if duplicate or issue then return nil, issue or "DUPLICATE" end
    local owner = util.SHA256(target.owner)
    local days = r.config.transferDays
    if kind == "application" then
        local stats, problem = store.first("SELECT MAX(submitted_at) AS recent," ..
            " SUM(CASE WHEN status_code='Pending' THEN 1 ELSE 0 END) AS pending FROM ix_mps_applications WHERE " ..
            store.scope() .. " AND owner_key=" .. q(owner) .. " AND kind='application'")
        if not stats then return nil, problem end
        if (tonumber(stats.recent) or 0) + r.config.cooldown > os.time() or
            (tonumber(stats.pending) or 0) >= r.config.pendingLimit then return nil, "RATE_LIMIT" end
        local lifetime, failure = store.setting("applicationLifetimeDays")
        if not lifetime then return nil, failure end
        days = lifetime.value
    end
    local now, id = os.time(), r.eventID(ctx)
    local snap = {name=target.char:GetName(), rank=row.rank_id, class=r.class(target.char), unit=row.unit_id}
    local batch = {"INSERT INTO ix_mps_applications (schema_id,faction_id,application_id,character_id,owner_key," ..
        "origin_id,destination_id,status_code,slot_key,kind,submitted_at,expires_at,profile_revision,revision," ..
        "snapshot,body,release_id,accept_id,transfer_plan) VALUES (" ..
        db.scope .. "," .. q(ctx.faction) .. "," .. q(id) .. "," .. target.id .. "," .. q(owner) .. "," ..
        r.null(row.unit_id) .. "," .. q(plan.destination) .. ",'Pending'," .. q(slot) .. "," .. q(kind) ..
        "," .. now .. "," .. (days == 0 and 0 or now + days * 86400) .. "," .. row.revision .. ",1," ..
        q(util.TableToJSON(snap)) .. "," .. q(ctx.plan.reason) .. "," .. (signatures.release or "NULL") ..
        "," .. (signatures.accept or "NULL") .. "," .. q(util.TableToJSON(plan)) .. ")"}
    local result, code = r.commit(ctx, 1, batch, kind .. ".submitted", id, nil, plan, target.id, snap.name)
    if result then
        result.pending = true
        r.emit(ctx, "MilitaryApplicationSubmitted", target.id, nil, id, result)
    end
    return result, code
end

r.handlers.apply = function(ctx, p)
    local unit = ctx.graph.units[p.destination]
    if not unit or not unit.active or not unit.accepting then return nil, "CLOSED" end
    local target, err = r.target(ctx, ctx.id)
    if not target then return nil, err end
    if target.row.revision ~= p.expectedRevision or p.catalogRevision ~= ctx.graph.revision then
        return nil, "STALE"
    end
    local plan, issue = r.transferPlan(ctx, target, {destination=unit.id})
    if not plan then return nil, issue end
    return r.submit(ctx, target, plan, "application", {})
end

local function decision(ctx, a, status, signs)
    local batch = {}
    r.finish(ctx, a, batch, status, signs)
    local rev = tonumber(a.revision)+1
    local snap = util.JSONToTable(a.snapshot, false, true)
    local result, code = r.commit(ctx, rev, batch, "application." .. status, a.application_id,
        {status="Pending"}, {status=status, approvals=signs}, tonumber(a.character_id), snap.name)
    if result then
        result.pending = status == "Pending"
        if not result.pending then r.emit(ctx, "MilitaryApplicationResolved", tonumber(a.character_id), "Pending", status, result) end
    end
    return result, code
end

r.handlers.resolve = function(ctx, p)
    if not r.str(p.application, 64) then return nil, "INVALID" end
    local ok, err = sweep()
    if not ok then return nil, err end
    local a, failure = store.first("SELECT * FROM ix_mps_applications WHERE " ..
        r.scope(ctx.faction) .. " AND application_id=" .. q(p.application))
    if not a then return nil, failure or "NOT_FOUND" end
    if not r.live(a) then return nil, "CLOSED" end
    if tonumber(a.revision) ~= p.expectedRevision then return nil, "STALE" end
    local id = tonumber(a.character_id)
    local signs = {release=tonumber(a.release_id), accept=tonumber(a.accept_id)}
    if p.mode == "withdraw" then
        if ctx.id ~= id then return nil, "DENIED" end
        return decision(ctx, a, "Withdrawn", signs)
    end
    if ctx.id == id then return nil, "DENIED" end
    local dest = ctx.graph.units[a.destination_id]
    local client = m.rankTarget(id)
    local reviewer = a.kind == "transfer" or r.can(ctx, "review", a.destination_id, client)
    local accept = reviewer and (not a.origin_id or r.can(ctx, "accept", a.destination_id, client))
    local release = a.origin_id and r.can(ctx, "release", a.origin_id, client)
    if not accept and not release then return nil, "DENIED" end
    if p.mode == "reject" then return decision(ctx, a, "Rejected", signs) end
    if p.mode ~= "approve" or not dest or not dest.active or
        (a.kind == "application" and not dest.accepting) then return nil, "CLOSED" end
    local target, problem = r.target(ctx, id)
    if not target then return nil, problem end
    if target.row.unit_id ~= a.origin_id then return nil, "STALE" end
    local plan = util.JSONToTable(a.transfer_plan, false, true)
    if a.kind == "application" and not signs.accept and not signs.release then
        -- The first signature freezes the reviewed profile and current entry conditions.
        plan, problem = r.transferPlan(ctx, target, {destination=a.destination_id})
        if not plan then return nil, problem end
        a.reviewed = {revision=target.row.revision, plan=plan}
    elseif tonumber(a.profile_revision) ~= target.row.revision then return nil, "STALE" end
    if not a.origin_id then return r.move(ctx, target, plan, a, {accept=ctx.id}) end
    if not r.policy(ctx.faction, "dualApproval") then
        if not release or not accept then return nil, "APPROVAL_REQUIRED" end
        signs = {release=ctx.id, accept=ctx.id}
    elseif not signs.accept and accept then
        signs.accept = ctx.id
        if release and not r.policy(ctx.faction, "distinctSigners") and not signs.release then signs.release = ctx.id end
    elseif not signs.release and release and (signs.accept or a.kind == "transfer") then
        signs.release = ctx.id
    else return nil, "APPROVAL_REQUIRED" end
    if not signs.release or not signs.accept then
        if not r.live(a) then return nil, "CLOSED" end
        return decision(ctx, a, "Pending", signs)
    end
    return r.move(ctx, target, plan, a, signs)
end

function m.applications.Submit(client, plan, done)
    m.regiments.Execute(client, "apply", plan, done)
end

function m.applications.Resolve(client, application, plan, done)
    if type(plan) ~= "table" then return done(nil, "INVALID") end
    local data = table.Copy(plan)
    data.application = application
    m.regiments.Execute(client, "resolve", data, done)
end

function r.inbox(ctx, unit, page)
    local filter = "character_id=" .. ctx.id
    if unit then
        if not ctx.graph.units[unit] then return nil, "INVALID_UNIT" end
        local review = r.can(ctx, "review", unit)
        local accept = r.can(ctx, "accept", unit)
        local outgoing = r.can(ctx, "release", unit)
        if not review and not accept and not outgoing then return nil, "DENIED" end
        local sides = {}
        if review then sides[#sides+1] = "(destination_id=" .. q(unit) .. " AND kind='application')" end
        if accept then sides[#sides+1] = "(destination_id=" .. q(unit) .. " AND kind='transfer')" end
        if outgoing then
            sides[#sides+1] = "(origin_id=" .. q(unit) .. " AND (kind='transfer' OR accept_id IS NOT NULL))"
        end
        filter = "(" .. table.concat(sides, " OR ") .. ") AND status_code='Pending'"
    end
    local ok, err = sweep()
    if not ok then return nil, err end
    local rows, problem = db.query("SELECT application_id,kind,character_id,origin_id,destination_id," ..
        "status_code,revision,submitted_at,snapshot,body,decision,release_id,accept_id,transfer_plan " ..
        "FROM ix_mps_applications WHERE " .. r.scope(ctx.faction) .. " AND " .. filter ..
        " ORDER BY submitted_at DESC,application_id DESC LIMIT 10 OFFSET " .. (page-1)*10)
    if not rows then return nil, problem end
    for _, row in ipairs(rows) do
        row.snapshot = util.JSONToTable(row.snapshot, false, true)
        row.transfer_plan = util.JSONToTable(row.transfer_plan, false, true)
        row.revision, row.character_id = tonumber(row.revision), tonumber(row.character_id)
    end
    return {entries=rows}
end
