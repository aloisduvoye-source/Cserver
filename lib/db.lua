-- Accès à la base SQLite
local sqlite3 = require("lsqlite3")

local db = {}

db.DONE = sqlite3.DONE

local DB_PATH = "db/data.db"
local SCHEMA_PATH = "db/schema.sql"

local function read_file(path)
    local f = assert(io.open(path, "r"))
    local content = f:read("a")
    f:close()
    return content
end

function db.open()
    local conn = assert(sqlite3.open(DB_PATH))
    -- En premier : attend jusqu'à 2 s si un autre processus utilise la base
    conn:busy_timeout(2000)
    if conn:exec(read_file(SCHEMA_PATH)) ~= sqlite3.OK then
        local err = conn:errmsg(); conn:close()
        error("schema.sql: " .. err)
    end
    return conn
end

return db
