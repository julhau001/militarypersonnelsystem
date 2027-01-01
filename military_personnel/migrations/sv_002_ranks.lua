local m = ix.military
local db = m.db
local tables = {
    {"rank_catalog", "schema_id,faction_id,revision", [[
        schema_id VARCHAR(64) NOT NULL, faction_id VARCHAR(128) NOT NULL,
        revision BIGINT NOT NULL, default_rank VARCHAR(64)]]},
    {"ranks", "schema_id,faction_id,rank_id", [[
        schema_id VARCHAR(64) NOT NULL, faction_id VARCHAR(128) NOT NULL,
        rank_id VARCHAR(64) NOT NULL, name_ru VARCHAR(160) NOT NULL, name_en VARCHAR(160) NOT NULL,
        abbreviation VARCHAR(16) NOT NULL, seniority INT NOT NULL, category VARCHAR(96) NOT NULL,
        description TEXT NOT NULL, material VARCHAR(192) NOT NULL, color_hex VARCHAR(7) NOT NULL,
        permissions TEXT NOT NULL, class_ids TEXT NOT NULL, status_code INT NOT NULL]]},
    {"rank_history", "schema_id,character_id,revision", [[
        schema_id VARCHAR(64) NOT NULL, character_id BIGINT NOT NULL, revision BIGINT NOT NULL,
        faction_id VARCHAR(128) NOT NULL, previous_rank VARCHAR(64), new_rank VARCHAR(64),
        changed_at BIGINT NOT NULL, event_id VARCHAR(64) NOT NULL]]}
}

function m.migrateRanks()
    local ok, err = m.migrateCore()
    if not ok then return nil, err end
    local statements = {}
    for i, def in ipairs(tables) do statements[i] = m.migrationDDL(def) end
    local checksum = util.SHA256(table.concat(statements, "\n"))
    local rows, failure = db.query("SELECT version,checksum FROM ix_mps_migrations WHERE version<=2 ORDER BY version DESC LIMIT 1")
    if not rows then return nil, failure end
    local version = tonumber(rows[1].version)
    if version ~= 1 and (version ~= 2 or rows[1].checksum ~= checksum) then
        return nil, "MIGRATION_MISMATCH"
    end
    for i, def in ipairs(tables) do
        if version == 1 then
            ok, err = db.query(statements[i])
            if not ok then return nil, err end
        end
        ok, err = m.verifyTable(def)
        if not ok then return nil, err end
    end
    if version == 1 then
        ok, err = db.query("INSERT INTO ix_mps_migrations (version,checksum,applied_at) VALUES (2," ..
            db.text(checksum) .. "," .. os.time() .. ")")
        if not ok then return nil, err end
    end
    return true
end
