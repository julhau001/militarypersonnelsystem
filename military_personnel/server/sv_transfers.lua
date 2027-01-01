local m = ix.military
local r, q = m.rs, m.db.text

-- Approval witnesses are live characters. An old signature is not a permanent capability.
function r.signer(ctx, id)
    if id == ctx.id then return ctx end
    local client = m.rankTarget(id)
    local witness = client and m.session(client)
    if not witness or witness.faction ~= ctx.faction then return end
    witness.guards = ctx.guards
    ctx.guards[#ctx.guards+1] = function() return m.current(witness) end
    return witness
end

function r.transferPlan(ctx, target, p)
    local row = target.row
    local unit = ctx.graph.units[p.destination]
    if not unit or not unit.active or row.unit_id == p.destination then return nil, "INVALID_UNIT" end
    local mode = p.rankMode or "keep"
    local rankID = row.rank_id
    if mode == "set" then
        if not r.id(p.rank) or rankID == p.rank then return nil, "INVALID_RANK" end
        rankID = p.rank
    elseif mode == "remove" then
        if not rankID or not r.policy(ctx.faction, "allowRankRemoval") then return nil, "INVALID_RANK" end
        rankID = nil
    elseif mode ~= "keep" then return nil, "INVALID_RANK" end
    if mode == "keep" and p.override then return nil, "INVALID" end
    if target.offline and unit.classes ~= "" then return nil, "CLASS_REQUIRED" end
    if not r.eligible(ctx.faction, unit, target.char, rankID) then return nil, "REQUIREMENTS" end
    local posID = p.position
    if posID == nil then posID = row.position_id end
    local pos = ctx.graph.positions[posID]
    if target.offline and pos and pos.classes ~= "" and r.matches(pos, unit) then return nil, "CLASS_REQUIRED" end
    if not r.matches(pos, unit) or not r.eligible(ctx.faction, pos, target.char, rankID) then
        if p.position ~= nil and p.position ~= "" then return nil, "INVALID_POSITION" end
        posID = nil
    end
    return {destination=unit.id, rankMode=mode, rank=rankID, position=posID or "",
        override=p.override == true, catalogRevision=ctx.graph.revision,
        rankRevision=m.rankCatalog(ctx.faction).revision}
end

local function movement(ctx, target, plan)
    local row, id = target.row, target.id
    local unit = ctx.graph.units[plan.destination]
    local posID = plan.position ~= "" and plan.position or nil
    local rank = m.rankCatalog(ctx.faction).byID[plan.rank]
    local fields = "unit_id=" .. q(unit.id) .. ",joined_at=" .. os.time() .. ",position_id=" .. r.null(posID)
    local history
    if posID and posID ~= row.position_id then
        if not r.can(ctx, "position", unit.id, target.player) then return nil, "DENIED" end
        if ctx.graph.positions[posID].actions ~= "" and
            not m.adminAccess(ctx.player, "personnel.manage", target.player) then return nil, "DENIED" end
    end
    if plan.rankMode ~= "keep" then
        local issue
        history, issue = m.prepareRank(ctx, target.player, target.char, row,
            plan.rankMode == "remove" and "remove" or "assign", rank, plan.override,
            row.revision + 1, ctx.plan.requestID)
        if not history then return nil, issue end
        fields = fields .. ",rank_id=" .. r.null(plan.rank) .. ",rank_since=" .. (rank and os.time() or "NULL")
    end
    local batch = r.profileBatch(ctx, row, fields)
    if history then batch[#batch+1] = history end
    r.clearOffice(ctx, row, batch)
    return batch
end

-- The only path from an accepted application or a transfer to changed membership.
function r.move(ctx, target, plan, application, signatures)
    local row, id = target.row, target.id
    if plan.catalogRevision ~= ctx.graph.revision or plan.rankRevision ~= m.rankCatalog(ctx.faction).revision then
        return nil, "STALE"
    end
    local fresh, err = r.transferPlan(ctx, target, plan)
    if not fresh then return nil, err end
    if fresh.position ~= plan.position then return nil, "STALE" end
    local batch, failure = movement(ctx, target, fresh)
    if not batch then return nil, failure end
    local dest = fresh.destination
    local oldCommander
    if row.unit_id then
        oldCommander, failure = r.commander(ctx.faction, row.unit_id)
        if failure then return nil, failure end
        local source = r.signer(ctx, signatures.release)
        local receiver = r.signer(ctx, signatures.accept)
        if not source or not receiver or (r.policy(ctx.faction, "distinctSigners") and source.id == receiver.id)
            or not r.can(source, "release", row.unit_id, target.player)
            or not r.can(receiver, "accept", dest, target.player) then return nil, "APPROVAL_REQUIRED" end
        if application and application.kind == "application"
            and not r.can(receiver, "review", dest, target.player) then return nil, "DENIED" end
    elseif not r.can(ctx, application and "review" or "accept", dest, target.player) then
        return nil, "DENIED"
    end
    if application then
        if not r.live(application) then return nil, "CLOSED" end
        r.finish(ctx, application, batch, "Approved", signatures)
    end
    r.closeOther(ctx, id, batch, application and application.application_id)
    local after = {unit=dest, position=fresh.position, rank=fresh.rank, approvals=signatures,
        override=fresh.override, application=application and application.application_id}
    local before = {unit=row.unit_id, rank=row.rank_id, position=row.position_id, commander=oldCommander==id}
    local result, code = r.commit(ctx, row.revision+1, batch, row.unit_id and "unit.transfer" or "unit.join",
        dest, before, after, id, target.char:GetName())
    if not result then return nil, code end
    r.emit(ctx, "MilitaryRegimentChanged", id, row.unit_id, dest, result)
    if oldCommander == id then r.emit(ctx, "MilitaryCommanderChanged", id, id, nil, result) end
    if row.position_id ~= fresh.position and (row.position_id or fresh.position ~= "") then
        r.emit(ctx, "MilitaryPositionChanged", id, row.position_id, fresh.position, result)
    end
    if fresh.rankMode ~= "keep" then
        if IsValid(target.player) and rawequal(target.player:GetCharacter(), target.char) then
            m.publishRank(target.player, target.char, m.rankCatalog(ctx.faction).byID[fresh.rank])
        end
        r.emit(ctx, "MilitaryRankChanged", id, row.rank_id, fresh.rank, result)
    end
    if application then r.emit(ctx, "MilitaryApplicationResolved", id, "Pending", "Approved", result) end
    return result
end

r.handlers.transfer = function(ctx, p)
    local target, err = r.target(ctx, p.target)
    if not target then return nil, err end
    local row = target.row
    local release = row.unit_id and r.can(ctx, "release", row.unit_id, target.player)
    local accept = r.can(ctx, "accept", p.destination, target.player)
    if not release and not accept then return nil, "DENIED" end
    if p.expectedRevision ~= row.revision or p.catalogRevision ~= ctx.graph.revision
        or p.rankRevision ~= m.rankCatalog(ctx.faction).revision then return nil, "STALE" end
    local plan, problem = r.transferPlan(ctx, target, p)
    if not plan then return nil, problem end
    if not row.unit_id or (release and accept and not r.policy(ctx.faction, "distinctSigners")) then
        return r.move(ctx, target, plan, nil, {release=release and ctx.id or nil, accept=ctx.id})
    end
    if not r.policy(ctx.faction, "dualApproval") then return nil, "APPROVAL_REQUIRED" end
    -- Rank and position changes require authority at proposal and at final commit.
    if plan.rankMode ~= "keep" or plan.position ~= "" then
        local verified, issue = movement(ctx, target, plan)
        if not verified then return nil, issue end
    end
    return r.submit(ctx, target, plan, "transfer", release and {release=ctx.id} or {accept=ctx.id})
end

function m.regiments.Transfer(client, id, plan, done)
    if type(plan) ~= "table" then return done(nil, "INVALID") end
    local data = table.Copy(plan)
    data.target = id
    m.regiments.Execute(client, "transfer", data, done)
end
