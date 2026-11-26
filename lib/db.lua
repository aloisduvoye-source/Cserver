-- Accès à la base SQLite
local sqlite3 = require("lsqlite3")

local db = {}

db.DONE = sqlite3.DONE
db.CONSTRAINT = sqlite3.CONSTRAINT   -- violation de contrainte (ex. UNIQUE)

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
    -- Attend jusqu'à 2 s si un autre processus utilise la base
    conn:busy_timeout(2000)
    return conn
end

-- Applique schema.sql. Appelée une seule fois, au démarrage du serveur (init() dans app.lua)
function db.init()
    local conn = db.open()
    if conn:exec(read_file(SCHEMA_PATH)) ~= sqlite3.OK then
        local err = conn:errmsg(); conn:close()
        error("schema.sql: " .. err)
    end
    conn:close()
end

return db
