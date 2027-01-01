local m = ix.military
local db, store, text = m.db, m.store, m.db.text
local ranks, catalogs = {}, {}
m.ranks = ranks

function m.rankCatalog(faction)
    catalogs[faction] = catalogs[faction] or {revision = 0, byID = {}, retired = {}}
    return catalogs[faction]
end

local function validString(value, limit, optional)
    return type(value) == "string" and #value <= limit and not value:find("%c")
        and utf8.len(value) and ((optional and value == "") or value:find("%S"))
end

local function identifier(s)
    return type(s) == "string" and #s <= 64 and s:match("^[a-z][a-z0-9_%-]*$")
end

function m.validRankPlan(plan)
    if type(plan) ~= "table" or not validString(plan.reason, 512) then return false end
    local rev, key = plan.expectedRevision, plan.requestID
    return type(rev) == "number" and rev >= 0 and rev < 2147483647 and rev % 1 == 0
        and type(key) == "string" and #key >= 8 and #key <= 64 and key:match("^[%w_%-]+$")
end

local function csv(value, grants)
    if value == nil or value == "" then return "" end
    if not validString(value, 512) then return end
    local seen, tokens = {}, {}
    for token in value:gmatch("[^,]+") do
        token = token:match("^%s*(.-)%s*$")
        if #token > 96 or not token:match("^[%w_%-%.]+$") then return end
        if grants and not token:match("^[a-z]+%.[%w_%-%.]+$") then return end
        if not seen[token] then tokens[#tokens + 1], seen[token] = token, true end
    end
    if #tokens == 0 then return end
    table.sort(tokens)
    return table.concat(tokens, ",")
end

local function normalize(input)
    if type(input) ~= "table" then return end
    local r = {id = input.id, level = input.level, abbr = input.abbr, ru = input.ru,
        en = input.en, category = input.category, description = input.description or "",
        color = input.color or "#ABC18A", icon = input.icon or "", active = input.active ~= false,
        classes = csv(input.classes), permissions = csv(input.permissions, true)}
    if not identifier(r.id) or not validString(r.ru, 160) or not validString(r.en, 160)
        or not validString(r.abbr, 16) or not validString(r.category, 96)
        or not validString(r.description, 512, true) or not validString(r.icon, 192, true)
        or not validString(r.color, 7) or not r.color:match("^#%x%x%x%x%x%x$")
        or type(r.level) ~= "number" or r.level % 1 ~= 0 or r.level < 0 or r.level > 65535
        or (input.active ~= nil and type(input.active) ~= "boolean")
        or not r.classes or not r.permissions then return end
    if r.icon ~= "" and (not r.icon:match("^[%w_%-/]+%.png$") or
        not (r.icon:match("^mps/") or r.icon:match("^icon16/"))) then return end
    return r
end

function m.publicRank(r)
    if not r then return end
    return {id = r.id, abbr = r.abbr, ru = r.ru, en = r.en, level = r.level, category = r.category,
        description = r.description, color = r.color, icon = r.icon, active = r.active}
end

local function scope(faction)
    return store.scope() .. " AND faction_id=" .. text(faction)
end

local function record(faction, revision, default)
    return "INSERT INTO ix_mps_rank_catalog (schema_id,faction_id,revision,default_rank) VALUES (" ..
        db.scope .. "," .. text(faction) .. "," .. revision .. "," .. (default and text(default) or "NULL") .. ")"
end

local function writeRank(faction, r, exists)
    local columns = {"schema_id","faction_id","rank_id","name_ru","name_en","abbreviation","seniority",
        "category","description","material","color_hex","permissions","class_ids","status_code"}
    local values = {db.scope, text(faction), text(r.id), text(r.ru), text(r.en), text(r.abbr), r.level,
        text(r.category), text(r.description), text(r.icon), text(r.color), text(r.permissions),
        text(r.classes), r.active and 1 or 0}
    if not exists then
        return "INSERT INTO ix_mps_ranks (" .. table.concat(columns, ",") .. ") VALUES (" ..
            table.concat(values, ",") .. ")"
    end
    local updates = {}
    for i = 4, #values do updates[#updates + 1] = columns[i] .. "=" .. values[i] end
    return "UPDATE ix_mps_ranks SET " .. table.concat(updates, ",") ..
        " WHERE " .. scope(faction) .. " AND rank_id=" .. text(r.id)
end

local function validDefault(byID, id)
    return not id or (byID[id] and byID[id].active and byID[id].classes == "")
end

local function prepareSeed(faction, catalog)
    local seed = m.rankSeeds[faction]
    if not seed or type(seed.ranks) ~= "table" or #seed.ranks == 0 or #seed.ranks > 128 then return end
    local list, seen = {}, {}
    for _, input in ipairs(seed.ranks) do
        local r = normalize(input)
        if not r or seen[r.id] or catalog.retired[r.id] then return end
        seen[r.id], list[#list + 1] = r, r
    end
    if not validDefault(seen, seed.default) then return end
    return list, seed.default
end

-- Stable encoding for retries, independent of Lua table iteration order.
local function fingerprint(records)
    local keys = {}
    for _, r in ipairs(records) do
        keys[#keys + 1] = table.concat({r.id, r.ru, r.en, r.abbr, r.level, r.category,
            r.description, r.icon, r.color, r.permissions, r.classes, tostring(r.active)}, "\t")
    end
    return util.SHA256(table.concat(keys, "\n"))
end

function m.loadRanks()
    catalogs = {}
    for _, faction in pairs(ix.faction.indices) do
        local id = faction.uniqueID
        local catalog = m.rankCatalog(id)
        local header, err = store.first("SELECT revision,default_rank FROM ix_mps_rank_catalog WHERE " ..
            scope(id) .. " ORDER BY revision DESC LIMIT 1")
        if err then return nil, err end
        if header then
            catalog.revision, catalog.default = tonumber(header.revision), header.default_rank
            local rows, failure = db.query("SELECT * FROM ix_mps_ranks WHERE " .. scope(id))
            if not rows then return nil, failure end
            for _, row in ipairs(rows) do
                local status = tonumber(row.status_code)
                if status == 2 then
                    catalog.retired[row.rank_id] = true
                else
                    local rank = normalize({id = row.rank_id, ru = row.name_ru, en = row.name_en,
                        abbr = row.abbreviation, level = tonumber(row.seniority), category = row.category,
                        description = row.description, icon = row.material, color = row.color_hex,
                        permissions = row.permissions, classes = row.class_ids, active = status == 1})
                    if not rank or (status ~= 1 and status ~= 0) then return nil, "INVALID_RANK" end
                    catalog.byID[rank.id] = rank
                end
            end
            if not validDefault(catalog.byID, catalog.default) then return nil, "INVALID_DEFAULT" end
        elseif m.rankSeeds[id] then
            local list, default = prepareSeed(id, catalog)
            if not list then return nil, "INVALID_SEED" end
            local batch = {record(id, 1, default)}
            for _, r in ipairs(list) do batch[#batch + 1] = writeRank(id, r) end
            local snapshot = util.TableToJSON({default = default, ranks = list})
            if #snapshot > 60000 then return nil, "IMPORT_TOO_LARGE" end
            local ok, failure = store.commit({id = 0}, util.SHA256("seed:" .. id), fingerprint(list), 1, batch,
                {kind = "catalog.seed", subject = id, after = snapshot, reason = "Начальный импорт Lua"})
            if not ok then return nil, failure end
            for _, r in ipairs(list) do catalog.byID[r.id] = r end
            catalog.revision, catalog.default = 1, default
        end
    end
    return true
end

local function preview(faction, catalog)
    local list, default = prepareSeed(faction, catalog)
    if not list then return end
    local lines = {}
    for _, r in ipairs(list) do
        local old = catalog.byID[r.id]
        if not old or fingerprint({old}) ~= fingerprint({r}) then
            lines[#lines + 1] = (old and "~ " or "+ ") .. r.id
        end
    end
    if catalog.default ~= default then lines[#lines + 1] = "По умолчанию → " .. (default or "нет") end
    return {changes = lines, token = util.SHA256(fingerprint(list) .. ":" .. (default or "") ..
        ":" .. catalog.revision .. ":" .. faction)}
end

function ranks.List(client, page, done)
    if type(page) ~= "number" or page % 1 ~= 0 or page < 1 or page > 10000 then return done(nil, "INVALID") end
    m.authorized(client, "ranks.list", nil, function(ctx)
        local catalog, ordered = m.rankCatalog(ctx.faction), {}
        local assign = m.adminAccess(client, "rank.assign") or m.rs.command(ctx, "rank")
        local manage = m.adminAccess(client, "ranks.manage")
        for _, r in pairs(catalog.byID) do
            if r.active or manage then ordered[#ordered + 1] = r end
        end
        table.sort(ordered, function(a, b)
            if a.level == b.level then return a.id < b.id end
            return a.level > b.level
        end)
        local result = {page = page, pages = math.max(1, math.ceil(#ordered / 10)), entries = {},
            revision = catalog.revision, default = catalog.default, faction = ctx.faction,
            manage = manage, assign = assign, preview = manage and preview(ctx.faction, catalog) or nil}
        for i = (page - 1) * 10 + 1, math.min(page * 10, #ordered) do
            local r = ordered[i]
            result.entries[#result.entries + 1] = manage and table.Copy(r) or m.publicRank(r)
        end
        return result
    end, done)
end

local actions = {create = true, edit = true, archive = true, delete = true, default = true, import = true}
function ranks.Manage(client, action, input, plan, done)
    if not actions[action] or not m.validRankPlan(plan) then return done(nil, "INVALID") end
    local expected, request, reason = plan.expectedRevision, plan.requestID, plan.reason
    local definition, id, token
    if action == "create" or action == "edit" then
        definition = normalize(input)
        if not definition then return done(nil, "INVALID_RANK") end
        id = definition.id
    elseif action == "import" then
        if type(input) ~= "string" or #input ~= 64 then return done(nil, "INVALID") end
        token = input
    elseif action ~= "default" or input ~= "" then
        if not identifier(input) then return done(nil, "INVALID") end
        id = input
    end

    m.authorized(client, "ranks.manage", nil, function(ctx, recheck)
        local faction = ctx.faction
        local catalog = m.rankCatalog(faction)
        local digest = util.SHA256(table.concat({"catalog", faction, action, expected,
            token or id or "", definition and fingerprint({definition}) or "", reason}, "\n"))
        local replay, err = store.operation(ctx, request, digest)
        if replay or err then return replay, err end
        if catalog.revision ~= expected then return nil, "STALE" end
        local old = catalog.byID[id]
        local changes, default = {}, catalog.default
        if action == "import" then
            local diff = preview(faction, catalog)
            if not diff or token ~= diff.token then return nil, "STALE" end
            changes, default = prepareSeed(faction, catalog)
        elseif action == "default" then
            default = id
        elseif action == "create" then
            if old or catalog.retired[id] then return nil, "ID_TAKEN" end
            changes[1] = definition
        elseif not old then
            return nil, "NOT_FOUND"
        elseif action == "delete" then
            local used, failure = store.first("SELECT character_id FROM ix_mps_personnel WHERE " ..
                scope(faction) .. " AND rank_id=" .. text(id) .. " LIMIT 1")
            if failure then return nil, failure end
            if used or default == id then return nil, "IN_USE" end
        elseif action == "archive" then
            changes[1] = table.Copy(old)
            changes[1].active = false
        else
            changes[1] = definition
        end
        local nextRows, before = {}, {}
        for key, r in pairs(catalog.byID) do nextRows[key] = r end
        local batch = {record(faction, expected + 1, default)}
        for _, r in ipairs(changes) do
            local existing = catalog.byID[r.id]
            if existing then before[#before + 1] = existing end
            batch[#batch + 1] = writeRank(faction, r, existing)
            nextRows[r.id] = r
        end
        if action == "delete" then
            batch[#batch + 1] = "UPDATE ix_mps_ranks SET status_code=2 WHERE " .. scope(faction) ..
                " AND rank_id=" .. text(id)
            before[1], nextRows[id] = old, nil
        end
        if not validDefault(nextRows, default) then return nil, "INVALID_DEFAULT" end
        local snapshot = util.TableToJSON({default = default, ranks = changes})
        local prior = util.TableToJSON({default = catalog.default, ranks = before})
        if #snapshot > 60000 or #prior > 60000 then return nil, "IMPORT_TOO_LARGE" end
        if not recheck() then return nil, "DENIED" end
        local result, failure = store.commit(ctx, request, digest, expected + 1, batch,
            {kind = "catalog." .. action, subject = faction, reason = reason, before = prior, after = snapshot})
        if not result then return nil, failure end
        catalog.byID, catalog.default, catalog.revision = nextRows, default, expected + 1
        if action == "delete" then catalog.retired[id] = true end
        m.refreshRanks(faction)
        return result
    end, done)
end
