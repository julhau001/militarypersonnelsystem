local m = ix.military
local db = {}
m.db = db

-- Only values go through this encoder. Identifiers come from static SQL.
-- Hex avoids dependence on NO_BACKSLASH_ESCAPES or a connection escape mode.
function db.text(value)
    assert(type(value) == "string" and not value:find("%z"))
    local hex = value:gsub(".", function(c) return string.format("%02x", c:byte()) end)
    if db.remote then return "_utf8mb4 X'" .. hex .. "' COLLATE utf8mb4_bin" end
    return "CAST(X'" .. hex .. "' AS TEXT)"
end

local function sqliteBatch(statements)
    if sql.Query("BEGIN IMMEDIATE") == false then return nil, "DB_ERROR" end
    local ok = pcall(function()
        for _, statement in ipairs(statements) do
            assert(sql.Query(statement) ~= false)
        end
        assert(sql.Query("COMMIT") ~= false)
    end)
    if ok then return true end
    if sql.Query("ROLLBACK") == false then return nil, "COMMIT_UNKNOWN" end
    return nil, "DB_ERROR"
end

local function execute(statement, batch)
    if mysql.module ~= db.adapter then return nil, "DB_UNAVAILABLE" end
    if not db.remote then
        if batch then return sqliteBatch(statement) end
        local rows = sql.Query(statement)
        if rows == false then return nil, "DB_ERROR" end
        return rows or {}
    end

    local connection = db.connection
    if connection ~= mysql.connection then return nil, "DB_UNAVAILABLE" end
    return m.await(function(finish)
        local request
        if batch then
            request = connection:createTransaction()
            for _, query in ipairs(statement) do
                request:addQuery(connection:query(query))
            end
        else
            request = connection:query(statement)
        end
        request.onSuccess = function(_, rows) finish(batch or rows or {}) end
        request.onError = function() finish(nil, "DB_ERROR") end
        request.onAborted = request.onError
        request:start()
    end, m.config.databaseTimeout, batch and "COMMIT_UNKNOWN" or "DB_UNAVAILABLE")
end

function db.query(statement)
    return execute(statement, false)
end

function db.transaction(statements)
    return execute(statements, true)
end

function db.connect()
    local adapter = ix.db.config.adapter
    if adapter ~= mysql.module or (adapter ~= "sqlite" and adapter ~= "mysqloo") then
        return nil, "UNSUPPORTED_ADAPTER"
    end
    db.adapter, db.remote = adapter, adapter == "mysqloo"
    db.connection = mysql.connection
    if db.remote then
        if not db.connection or not db.connection.createTransaction then
            return nil, "TRANSACTIONS_REQUIRED"
        end
        local rows, err = db.query("SELECT @@character_set_client AS client_cs, " ..
            "@@character_set_connection AS conn_cs, @@character_set_results AS result_cs")
        if not rows then return nil, err end
        local row = rows[1]
        if not row or row.client_cs ~= "utf8mb4" or row.conn_cs ~= "utf8mb4"
            or row.result_cs ~= "utf8mb4" then return nil, "UTF8MB4_REQUIRED" end
    end
    if not Schema or type(Schema.folder) ~= "string" or #Schema.folder > 64
        or not Schema.folder:match("^[%w_%-]+$") then return nil, "INVALID_SCHEMA" end
    db.scope = db.text(Schema.folder)
    return true
end
