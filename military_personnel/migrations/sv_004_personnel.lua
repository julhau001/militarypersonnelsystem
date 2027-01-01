local m = ix.military
local db = m.db
local tables = {
    {"observations", "schema_id,character_id", [[
        schema_id VARCHAR(64) NOT NULL, character_id BIGINT NOT NULL,
        faction_id VARCHAR(128) NOT NULL, class_id VARCHAR(128), observed_at BIGINT NOT NULL]]},
    {"notices", "schema_id,character_id,created_at,event_id", [[
        schema_id VARCHAR(64) NOT NULL, character_id BIGINT NOT NULL, created_at BIGINT NOT NULL,
        event_id VARCHAR(64) NOT NULL, faction_id VARCHAR(128) NOT NULL, messages TEXT NOT NULL]]}
}

function m.migrate()
    local ok, err = m.migrateRegiments()
    if not ok then return nil, err end
    local statements = {}
    for i, def in ipairs(tables) do statements[i] = m.migrationDDL(def) end
    local index = "ix_mps_service_history"
    local ddl = "CREATE INDEX " .. (db.remote and "" or "IF NOT EXISTS ") .. index ..
        " ON ix_mps_events (schema_id,target_id,occurred_at,event_id)"
    local checksum = util.SHA256(table.concat(statements, "\n") .. ddl)
    local row, failure = m.store.first("SELECT version,checksum FROM ix_mps_migrations ORDER BY version DESC LIMIT 1")
    if not row then return nil, failure end
    local create = tonumber(row.version) == 3
    if not create and (tonumber(row.version) ~= 4 or row.checksum ~= checksum) then
        return nil, "MIGRATION_MISMATCH"
    end
    for i, def in ipairs(tables) do
        if create then
            ok, err = db.query(statements[i])
            if not ok then return nil, err end
        end
        ok, err = m.verifyTable(def)
        if not ok then return nil, err end
    end
    if not create then return true end
    local exists
    if db.remote then
        exists, err = m.store.first("SELECT INDEX_NAME FROM information_schema.statistics " ..
            "WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='ix_mps_events' AND INDEX_NAME='" .. index .. "' LIMIT 1")
        if err then return nil, err end
    end
    if not exists then
        ok, err = db.query(ddl)
        if not ok then return nil, err end
    end
    return db.query("INSERT INTO ix_mps_migrations (version,checksum,applied_at) VALUES (4," ..
        db.text(checksum) .. "," .. os.time() .. ")")
end
