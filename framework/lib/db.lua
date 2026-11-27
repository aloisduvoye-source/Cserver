local sqlite3 = require("lsqlite3")
local config = require("lib.config")

local db = {}

db.DONE = sqlite3.DONE
db.CONSTRAINT = sqlite3.CONSTRAINT

local function read_file(path)
    local f = assert(io.open(path, "r"))
    local content = f:read("a")
    f:close()
    return content
end

function db.open()
    local conn = assert(sqlite3.open(config.db_path))
    conn:busy_timeout(config.db_busy_timeout)
    -- sinon SQLite n'applique pas les REFERENCES (ON DELETE CASCADE)
    conn:exec("PRAGMA foreign_keys = ON")
    return conn
end

-- Requêtes préparées (valeurs jamais collées dans le SQL) ; une connexion par requête HTTP,
-- ouverte au premier appel, fermée par le routeur

local current = nil

local function conn()
    if not current then current = db.open() end
    return current
end

function db.close()
    if current then current:close(); current = nil end
end

local function prepare(sql, ...)
    local stmt = conn():prepare(sql)
    if not stmt then
        error("SQL: " .. conn():errmsg() .. "\n  dans : " .. sql, 3)
    end
    if select("#", ...) > 0 and stmt:bind_values(...) ~= sqlite3.OK then
        local err = conn():errmsg()
        stmt:finalize()
        error("SQL (paramètres): " .. err .. "\n  dans : " .. sql, 3)
    end
    return stmt
end

-- db.query("SELECT ... WHERE nom = ?", nom) -> { { colonne = valeur }, ... }
function db.query(sql, ...)
    local stmt = prepare(sql, ...)
    local rows = {}
    for row in stmt:nrows() do rows[#rows + 1] = row end
    stmt:finalize()
    return rows
end

-- Première ligne, ou nil
function db.query_one(sql, ...)
    local stmt = prepare(sql, ...)
    local row = nil
    for r in stmt:nrows() do row = r; break end
    stmt:finalize()
    return row
end

-- INSERT / UPDATE / DELETE -> lignes touchées, id inséré
local function run(sql, ...)
    local stmt = prepare(sql, ...)
    local rc = stmt:step()
    stmt:finalize()
    return rc
end

function db.exec(sql, ...)
    local rc = run(sql, ...)
    if rc ~= sqlite3.DONE then
        error("SQL: " .. conn():errmsg() .. "\n  dans : " .. sql, 2)
    end
    return conn():changes(), conn():last_insert_rowid()
end

-- Comme exec, mais une contrainte violée (UNIQUE...) renvoie nil, message
function db.try_exec(sql, ...)
    local rc = run(sql, ...)
    if rc == sqlite3.CONSTRAINT then
        return nil, conn():errmsg()
    end
    if rc ~= sqlite3.DONE then
        error("SQL: " .. conn():errmsg() .. "\n  dans : " .. sql, 2)
    end
    return conn():changes(), conn():last_insert_rowid()
end

-- Tout ou rien : annulé si fn lève une erreur (http.fail compris)
function db.transaction(fn)
    db.exec("BEGIN IMMEDIATE")
    local results = table.pack(pcall(fn))
    if results[1] then
        db.exec("COMMIT")
        return table.unpack(results, 2, results.n)
    end
    db.exec("ROLLBACK")
    error(results[2], 0)
end

-- framework/lib/, quel que soit le dossier de l'application
local LIB_DIR = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")

-- Appliqués si le module est activé, avant l'application (ses migrations peuvent les modifier)
local FRAMEWORK_SCHEMAS = {
    { enabled = function() return config.auth end, file = "schema/auth.sql" },
}

local function file_exists(path)
    local f = io.open(path, "r")
    if f then f:close() end
    return f ~= nil
end

-- migrations_dir/001.sql, 002.sql... (ALTER TABLE, que IF NOT EXISTS ne sait pas faire) : chacune
-- dans une transaction avec PRAGMA user_version (pas de BEGIN/COMMIT dans les fichiers)
local function migrate(conn)
    local version = 0
    for row in conn:nrows("PRAGMA user_version") do version = row.user_version end

    while true do
        local path = ("%s/%03d.sql"):format(config.migrations_dir, version + 1)
        if not file_exists(path) then break end
        local sql = "BEGIN;\n" .. read_file(path) .. "\nPRAGMA user_version = " .. (version + 1) .. ";\nCOMMIT;"
        if conn:exec(sql) ~= sqlite3.OK then
            local err = conn:errmsg()
            conn:exec("ROLLBACK")
            conn:close()
            error(path .. ": " .. err)
        end
        version = version + 1
        io.stderr:write(("migration %s appliquée\n"):format(path))
    end
end

-- Au démarrage : schémas du framework, de l'application, puis migrations
function db.init()
    local conn = db.open()
    local function apply(path)
        if conn:exec(read_file(path)) ~= sqlite3.OK then
            local err = conn:errmsg(); conn:close()
            error(path .. ": " .. err)
        end
    end
    for _, schema in ipairs(FRAMEWORK_SCHEMAS) do
        if schema.enabled() then apply(LIB_DIR .. "/" .. schema.file) end
    end
    apply(config.schema_path)
    migrate(conn)
    conn:close()
end

return db
