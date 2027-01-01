local m = ix.military
local db = m.db
local definitions = {
    -- DDL versions are global to a database. All application data is schema-scoped.
    {"migrations", "version", "version INT NOT NULL, checksum VARCHAR(64) NOT NULL, applied_at BIGINT NOT NULL"},
    {"operations", "schema_id,actor_id,request_id", [[
        schema_id VARCHAR(64) NOT NULL, actor_id BIGINT NOT NULL,
        request_id VARCHAR(64) NOT NULL, payload_digest VARCHAR(64) NOT NULL,
        result_revision BIGINT NOT NULL, created_at BIGINT NOT NULL]]},
    -- The primary key also guards the next version against concurrent edits.
    {"settings", "schema_id,setting_key,revision", [[
        schema_id VARCHAR(64) NOT NULL, setting_key VARCHAR(64) NOT NULL,
        revision BIGINT NOT NULL, setting_value INT NOT NULL]]},
    {"personnel", "schema_id,character_id", [[
        schema_id VARCHAR(64) NOT NULL, character_id BIGINT NOT NULL,
        faction_id VARCHAR(128) NOT NULL, rank_id VARCHAR(64), unit_id VARCHAR(64),
        position_id VARCHAR(64), rank_since BIGINT, joined_at BIGINT,
        revision BIGINT NOT NULL, CHECK (position_id IS NULL OR unit_id IS NOT NULL)]]},
    {"events", "schema_id,event_id", [[
        schema_id VARCHAR(64) NOT NULL, event_id VARCHAR(64) NOT NULL,
        actor_id BIGINT NOT NULL, actor_name VARCHAR(255) NOT NULL,
        request_id VARCHAR(64) NOT NULL, event_type VARCHAR(64) NOT NULL,
        target_id BIGINT, target_name VARCHAR(255), subject VARCHAR(128) NOT NULL,
        before_value TEXT, after_value TEXT, reason TEXT NOT NULL, occurred_at BIGINT NOT NULL]]}
}

local function ddl(def)
    local suffix = db.remote and " ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin" or ""
    local extra = ""
    if db.remote and def[1] == "events" then
        extra = ", INDEX ix_mps_event_time (schema_id,occurred_at,event_id)"
    end
    return "CREATE TABLE IF NOT EXISTS ix_mps_" .. def[1] .. " (" .. def[3] ..
        ", PRIMARY KEY (" .. def[2] .. ")" .. extra .. ")" .. suffix
end

local function verify(def)
    local name = "ix_mps_" .. def[1]
    local rows, err
    if db.remote then
        rows, err = db.query("SELECT ENGINE AS driver, TABLE_COLLATION AS coll FROM information_schema.tables " ..
            "WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='" .. name .. "'")
        if not rows then return nil, err end
        if not rows[1] or rows[1].driver ~= "InnoDB" or rows[1].coll ~= "utf8mb4_bin" then
            return nil, "TABLE_MISMATCH"
        end
        rows, err = db.query("SELECT COLUMN_NAME AS cname, SEQ_IN_INDEX AS seq FROM information_schema.statistics " ..
            "WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='" .. name .. "' AND INDEX_NAME='PRIMARY'")
    else
        rows, err = db.query("PRAGMA table_info(" .. name .. ")")
    end
    if not rows then return nil, err end
    local parts = {}
    for _, row in ipairs(rows) do
        local index = tonumber(row.seq or row.pk)
        if index and index > 0 then parts[index] = row.cname or row.name end
    end
    if table.concat(parts, ",") ~= def[2] then return nil, "KEY_MISMATCH" end
    local columns = {}
    for field in def[3]:gmatch("[^,]+") do
        local column = field:match("^%s*([a-z_]+)%s")
        if column then columns[#columns + 1] = column end
    end
    return db.query("SELECT " .. table.concat(columns, ",") .. " FROM " .. name .. " WHERE 1=0")
end

m.migrationDDL = ddl
m.verifyTable = verify

function m.migrateCore()
    local statements = {}
    for i, def in ipairs(definitions) do statements[i] = ddl(def) end
    local sqliteIndex = "CREATE INDEX IF NOT EXISTS ix_mps_event_time ON ix_mps_events (schema_id,occurred_at,event_id)"
    local checksum = util.SHA256(table.concat(statements, "\n") .. (db.remote and "" or sqliteIndex))
    local ok, err = db.query(statements[1])
    if not ok then return nil, err end
    ok, err = verify(definitions[1])
    if not ok then return nil, err end
    local rows
    rows, err = db.query("SELECT version, checksum FROM ix_mps_migrations ORDER BY version ASC LIMIT 1")
    if not rows then return nil, err end
    if rows[1] and (tonumber(rows[1].version) ~= 1 or rows[1].checksum ~= checksum) then
        return nil, "MIGRATION_MISMATCH"
    end

    -- MySQL DDL commits implicitly. Resume incomplete DDL, never recreate lost data silently.
    for i = 2, #definitions do
        if not rows[1] then
            ok, err = db.query(statements[i])
            if not ok then return nil, err end
        end
        ok, err = verify(definitions[i])
        if not ok then return nil, err end
    end
    if not db.remote then
        ok, err = db.query(sqliteIndex)
        if not ok then return nil, err end
    end
    if not rows[1] then
        ok, err = db.query("INSERT INTO ix_mps_migrations (version,checksum,applied_at) VALUES (1," ..
            db.text(checksum) .. "," .. os.time() .. ")")
        if not ok then return nil, err end
    end
    return true
end
