local m, r = ix.military, ix.military.rs

-- Navigation is a snapshot for display. Writes always pass through the original
-- rank, regiment or settings API and its target-specific checks.
function r.dashboard(ctx)
    local own, err = r.profile(ctx.faction, ctx.id)
    if not own then return nil,err end
    local graph = ctx.graph
    local unit, pos = graph.units[own.unit_id], graph.positions[own.position_id]
    local rank = m.rankCatalog(ctx.faction).byID[own.rank_id]
    local flags = {}
    local function admin(key)
        return m.current(ctx) and m.adminAccess(ctx.player,key)
    end
    flags.settings = admin("config.manage")
    flags.audit = admin("logs.view")
    flags.units = admin("units.manage")
    flags.ranks = admin("ranks.manage")
    flags.positions = admin("positions.manage")
    flags.appoint = admin("command.assign")
    local people, transfer = admin("personnel.manage"), admin("transfer.manage")
    local assign,review=admin("rank.assign"),admin("application.review")
    flags.administration = people or transfer or flags.appoint or flags.units or flags.ranks or flags.positions
        or flags.settings or flags.audit or assign or review
    local function scoped(action)
        return unit and r.command(ctx,action,unit.id) or false
    end
    flags.roster = people or scoped("roster")
    flags.position = people or scoped("position")
    flags.exclude = people or scoped("exclude")
    flags.delegate = scoped("delegate")
    flags.transfer = transfer or scoped("release") or scoped("accept")
    flags.review = review or scoped("review") or flags.transfer
    flags.rank = assign or scoped("rank")
    local pending, failure = m.store.first("SELECT COUNT(*) AS n FROM ix_mps_applications WHERE " ..
        r.scope(ctx.faction) .. " AND character_id=" .. ctx.id .. " AND status_code='Pending'" ..
        " AND (expires_at=0 OR expires_at>" .. os.time() .. ")")
    if not pending then return nil,failure end
    return {access=flags, pending=tonumber(pending.n), characterID=ctx.id,
        rankName=rank and rank.ru, icon=rank and rank.icon, unitName=unit and unit.name,
        positionName=pos and pos.name, joined=tonumber(own.joined_at), since=tonumber(own.rank_since)}
end

-- Construct one ordered page of the expanded branches. Never serialize the
-- server graph, hidden units, or permission lists for a read-only viewer.
function r.tree(ctx, opts, page)
    local manage = m.adminAccess(ctx.player,"units.manage")
    local open, children, rows = {},{},{}
    if opts.expanded ~= nil then
        if type(opts.expanded) ~= "table" or #opts.expanded>96 then return nil,"INVALID" end
        for _,id in ipairs(opts.expanded) do
            if not r.id(id) then return nil,"INVALID" end
            open[id]=true
        end
    end
    local search = opts.search
    if search~=nil and not r.str(search,96) then return nil,"INVALID" end
    if search then search=search:lower() end
    for _,entry in pairs(ctx.graph.units) do
        if entry.active or manage then
            local parent=entry.parent or ""
            children[parent]=children[parent] or {}
            table.insert(children[parent],entry)
        end
    end
    local function visit(parent,depth)
        local branch=children[parent]
        if not branch then return end
        table.sort(branch,function(a,b) return a.id<b.id end)
        for _,unit in ipairs(branch) do
            if not search or (unit.name .. " " .. unit.abbr .. " " .. unit.id):lower():find(search,1,true) then
                rows[#rows+1]={unit=unit,depth=depth}
            end
            if search or open[unit.id] then visit(unit.id,depth+1) end
        end
    end
    visit("",0)
    local entries,ids={},{}
    for i=(page-1)*10+1,math.min(page*10,#rows) do
        local entry=table.Copy(rows[i].unit)
        if not manage then entry.actions=nil end
        entry.depth,entry.branch=rows[i].depth,children[entry.id]~=nil
        entries[#entries+1]=entry
        ids[#ids+1]=m.db.text(entry.id)
    end
    if #ids>0 then
        local commanders,err=m.db.query("SELECT character_id,unit_id FROM ix_mps_commanders WHERE " ..
            r.scope(ctx.faction) .. " AND unit_id IN (" .. table.concat(ids,",") .. ")")
        if not commanders then return nil,err end
        local byUnit={}
        for _,c in ipairs(commanders) do byUnit[c.unit_id]=tonumber(c.character_id) end
        for _,entry in ipairs(entries) do entry.commander=byUnit[entry.id] end
    end
    return {entries=entries,manage=manage,pages=math.max(1,math.ceil(#rows/10)),total=#rows}
end

function m.menuSettings(client,done)
    m.authorized(client,"config.manage",nil,function(ctx,recheck)
        local result = {}
        for key,spec in pairs(m.config.settings) do
            local row,err=m.store.setting(key)
            if not row then return nil,err end
            result[key]={value=row.value,revision=row.revision,min=spec.min,max=spec.max}
        end
        if not recheck() then return nil,"DENIED" end
        return result
    end,done)
end

function m.menuAudit(client,opts,done)
    if type(opts)~="table" then return done(nil,"INVALID") end
    opts.limit=11
    m.logs.List(client,opts,function(rows,err)
        if not rows then return done(nil,err) end
        local more=#rows>10
        if more then rows[11]=nil end
        for _,row in ipairs(rows) do
            -- Large import snapshots belong in server audit storage only.
            for _,key in ipairs({"before_value","after_value"}) do
                if row[key] and #row[key]>768 then row[key]="[Полная запись в журнале сервера]" end
            end
        end
        done({entries=rows,more=more})
    end)
end
