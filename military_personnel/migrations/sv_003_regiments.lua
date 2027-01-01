local m = ix.military
local db = m.db
local prefix = "schema_id VARCHAR(64) NOT NULL, faction_id VARCHAR(128) NOT NULL, "
local tables = {
    {"rs_versions", "schema_id,faction_id,object_key,revision", prefix ..
        "object_key VARCHAR(96) NOT NULL, revision BIGINT NOT NULL"},
    {"units", "schema_id,faction_id,unit_id", prefix .. [[unit_id VARCHAR(64) NOT NULL,
        parent_id VARCHAR(64), unit_type VARCHAR(64) NOT NULL, active INT NOT NULL,
        accepting INT NOT NULL, inherit_scope INT NOT NULL, min_level INT NOT NULL,
        classes TEXT NOT NULL, actions TEXT NOT NULL, labels TEXT NOT NULL]]},
    {"positions", "schema_id,faction_id,position_id", prefix .. [[position_id VARCHAR(64) NOT NULL,
        unit_id VARCHAR(64), unit_type VARCHAR(64), active INT NOT NULL, min_level INT NOT NULL,
        classes TEXT NOT NULL, actions TEXT NOT NULL, labels TEXT NOT NULL]]},
    {"commanders", "schema_id,faction_id,unit_id", prefix .. [[unit_id VARCHAR(64) NOT NULL,
        character_id BIGINT NOT NULL, UNIQUE (schema_id,character_id)]]},
    {"delegations", "schema_id,faction_id,unit_id,recipient_id,action_name", prefix ..
        [[unit_id VARCHAR(64) NOT NULL, grantor_id BIGINT NOT NULL, recipient_id BIGINT NOT NULL,
        action_name VARCHAR(48) NOT NULL, expires_at BIGINT NOT NULL]]},
    -- The nullable unique slot allows one live application per destination, with unlimited history.
    {"applications", "schema_id,application_id", prefix .. [[application_id VARCHAR(64) NOT NULL,
        character_id BIGINT NOT NULL, owner_key VARCHAR(64) NOT NULL, origin_id VARCHAR(64),
        destination_id VARCHAR(64) NOT NULL, status_code VARCHAR(16) NOT NULL, slot_key VARCHAR(96),
        kind VARCHAR(16) NOT NULL, submitted_at BIGINT NOT NULL, expires_at BIGINT NOT NULL,
        profile_revision BIGINT NOT NULL, revision BIGINT NOT NULL, snapshot TEXT NOT NULL,
        body TEXT NOT NULL, decision TEXT, decided_by BIGINT, release_id BIGINT, accept_id BIGINT,
        transfer_plan TEXT NOT NULL, UNIQUE (schema_id,slot_key)]]}
}

function m.migrateRegiments()
    local ok, err = m.migrateRanks()
    if not ok then return nil, err end
    local statements = {}
    for i, def in ipairs(tables) do statements[i] = m.migrationDDL(def) end
    local indexes = {
        members = "personnel (schema_id,faction_id,unit_id,character_id)",
        inbox = "applications (schema_id,faction_id,destination_id,status_code,submitted_at)",
        sent = "applications (schema_id,character_id,submitted_at)",
        spam = "applications (schema_id,owner_key,submitted_at)",
        expiry = "applications (schema_id,status_code,expires_at)"
    }
    local keys = {"members","inbox","sent","spam","expiry"}
    local signature = table.concat(statements, "\n")
    for _, key in ipairs(keys) do signature = signature .. "\n" .. key .. ":" .. indexes[key] end
    local checksum = util.SHA256(signature)
    local row, failure = m.store.first("SELECT version,checksum FROM ix_mps_migrations WHERE version<=3 ORDER BY version DESC LIMIT 1")
    if not row then return nil, failure end
    local create = tonumber(row.version) == 2
    if not create and (tonumber(row.version) ~= 3 or row.checksum ~= checksum) then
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
    if create then
        for _, key in ipairs(keys) do
            local index = "ix_mps_rs_" .. key
            local exists
            if db.remote then
                exists, err = m.store.first("SELECT INDEX_NAME FROM information_schema.statistics " ..
                    "WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='ix_mps_" .. indexes[key]:match("^%w+") ..
                    "' AND INDEX_NAME='" .. index .. "' LIMIT 1")
                if err then return nil, err end
            end
            if not exists then
                ok, err = db.query("CREATE INDEX " .. (db.remote and "" or "IF NOT EXISTS ") ..
                    index .. " ON ix_mps_" .. indexes[key])
                if not ok then return nil, err end
            end
        end
        ok, err = db.query("INSERT INTO ix_mps_migrations (version,checksum,applied_at) VALUES (3," ..
            db.text(checksum) .. "," .. os.time() .. ")")
        if not ok then return nil, err end
    end
    return true
end
