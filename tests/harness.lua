-- Minimal engine boundary. SQL reaches the real database through tests/run.py.
CLIENT, SERVER = false, true
PLUGIN = {}
Schema = {folder = "militaryrp"}
ix = {util = {Include = include}, db = {config = {adapter = adapter}},
    faction = {indices = {{uniqueID = "alpha"}, {uniqueID = "bravo"}}}}
util = {SHA256 = sha}
utf8 = {len = length}
sql = {Query = executeSQL}
player = {GetAll = function() return {} end}
function IsValid(p) return p and p.valid or false end
function ErrorNoHalt(msg) print(msg) end
concommand = {
    Add = function(k, v) concommand[k] = v end,
    Remove = function(k) concommand[k] = nil end
}

local pending = {}
timer = {
    Create = function(k, _, _, fn) timer[k] = fn timer.last = fn end,
    Remove = function(k) timer[k] = nil end,
    Simple = function(_, fn) pending[#pending + 1] = fn end
}
function flush()
    while #pending > 0 do table.remove(pending, 1)() end
end

mysql = {module = adapter, IsConnected = function() return true end}
local connection = {}
mysql.connection = connection
function connection:query(statement)
    return {statement = statement, start = function(self)
        timer.Simple(0, function()
            local rows = executeSQL(self.statement)
            if rows == false then return self:onError() end
            self:onSuccess(rows)
        end)
    end}
end
function connection:createTransaction()
    return {
        addQuery = function(self, request) self[#self+1] = request end,
        start = function(self)
            timer.Simple(0, function()
                assert(executeSQL("START TRANSACTION") ~= false)
                for _, q in ipairs(self) do
                    if executeSQL(q.statement) == false then
                        executeSQL("ROLLBACK")
                        return self:onError()
                    end
                end
                assert(executeSQL("COMMIT") ~= false)
                if loseReply then return self:onError() end
                self:onSuccess()
            end)
        end
    }
end

commits = 0
hook = {Run = function(event)
    if event == "MilitaryAuthorizationReady" then return ready end
    if event == "MilitaryCoreCommitted" then commits = commits + 1 end
end}

privileges = {}
CAMI = {
    RegisterPrivilege = function(p) privileges[p.Name] = p end,
    GetPrivilege = function(k) return privileges[k] end,
    PlayerHasAccess = function(_, key, done)
        assert(privileges[key])
        if delay then delayed = done return end
        done(grant, reason)
    end
}

char = {
    id = 12, faction = 1,
    GetID = function(self) return self.id end,
    GetName = function() return "O'Neil 🛡" end,
    GetFaction = function(self) return self.faction end,
    GetClass = function() return 7 end
}
actor = {valid = true, IsPlayer = function() return true end, GetCharacter = function() return char end}

function boot()
    include("sh_plugin.lua")
    PLUGIN:OnLoaded()
    PLUGIN:DatabaseConnected()
    flush()
    return ix.military
end
function run(fn, expected)
    local result, code, count = nil, nil, 0
    fn(function(r, err) result, code, count = r, err, count+1 end)
    flush()
    assert(count == 1, "callback count " .. count)
    assert(code == expected, tostring(code) .. " expected " .. tostring(expected))
    if not expected then assert(result) end
    return result
end
function countRows(name)
    return tonumber(executeSQL("SELECT COUNT(*) AS n FROM ix_mps_" .. name)[1].n)
end

-- CAMI 20260927 initializes its built-in group definitions with table.Copy.
function table.Copy(source)
    local result = {}
    for key, value in pairs(source) do
        result[key] = type(value) == "table" and table.Copy(value) or value
    end
    return result
end

ix.class = {list = {[7] = {uniqueID = "medic"}}}
ix.type = {number=1}
cookie = {GetString=function(_, default) return default end}
ix.command = {list = {}, Add = function(name, def) ix.command.list[name:lower()] = def end}
net = {Receive = function(channel, fn) net[channel] = fn end}
function util.AddNetworkString() end
function ix.util.Include(path)
    local prefix = path:match("([^/]+)$"):sub(1, 3)
    if (prefix == "cl_" and not CLIENT) or (prefix == "sv_" and CLIENT) then return end
    include(path)
end
function actor:GetNetVar(key) return self[key] end
function actor:SetNetVar(key, value) self[key] = value end
function util.TableToJSON(value) return encodeJSON(value) end
function util.JSONToTable(value) return decodeJSON(value) end
function Color(...) return {...} end

ix.lang = {AddTable = function() end}
function actor:SteamID64() return "76561198000000123" end
function actor:NotifyLocalized(key, value)
    self.messages = self.messages or {}
    table.insert(self.messages, {key=key,value=value})
end
function actor:Alive() return true end
function char:GetModel() return "models/player/kleiner.mdl" end

assert(executeSQL([[CREATE TABLE ix_characters (
    id BIGINT PRIMARY KEY, `schema` VARCHAR(64), steamid VARCHAR(20), name VARCHAR(255),
    model VARCHAR(255), faction VARCHAR(128))]]) ~= false)
ix.option = {Get=function() return "russian" end}
