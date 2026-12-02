local sqlite3 = require("lsqlite3")
local config = require("lib.config")

local db = {}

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
        error("SQL: " .. conn():errmsg() .. "\n  dans : " .. sql, 4)
    end
    if select("#", ...) > 0 and stmt:bind_values(...) ~= sqlite3.OK then
        local err = conn():errmsg()
        stmt:finalize()
        error("SQL (paramètres): " .. err .. "\n  dans : " .. sql, 4)
    end
    return stmt
end

-- Lignes du résultat, limit au plus
local function fetch(limit, sql, ...)
    local stmt = prepare(sql, ...)
    local rows = {}
    for row in stmt:nrows() do
        rows[#rows + 1] = row
        if #rows >= limit then break end
    end
    stmt:finalize()
    return rows
end

-- Pas de « return fetch(...) » : un appel terminal retirerait db.query de la pile, et le
-- niveau d'erreur de prepare ne désignerait plus la route
-- db.query("SELECT ... WHERE nom = ?", nom) -> { { colonne = valeur }, ... }
function db.query(sql, ...)
    local rows = fetch(math.huge, sql, ...)
    return rows
end

-- Première ligne, ou nil
function db.query_one(sql, ...)
    local rows = fetch(1, sql, ...)
    return rows[1]
end

-- INSERT / UPDATE / DELETE -> lignes touchées, id inséré. Contrainte violée (UNIQUE...) :
-- nil, message si tolerant, sinon erreur comme toute autre
local function write(tolerant, sql, ...)
    local stmt = prepare(sql, ...)
    local rc = stmt:step()
    stmt:finalize()
    if tolerant and rc == sqlite3.CONSTRAINT then return nil, conn():errmsg() end
    if rc ~= sqlite3.DONE then
        error("SQL: " .. conn():errmsg() .. "\n  dans : " .. sql, 3)
    end
    return conn():changes(), conn():last_insert_rowid()
end

function db.exec(sql, ...)
    local changes, id = write(false, sql, ...)
    return changes, id
end

function db.try_exec(sql, ...)
    local changes, id = write(true, sql, ...)
    return changes, id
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

-- Script de plusieurs instructions (schéma, migration) ; en cas d'erreur : ROLLBACK (sans effet
-- hors transaction), connexion fermée, erreur qui nomme le fichier
local function exec_script(conn, sql, path)
    if conn:exec(sql) ~= sqlite3.OK then
        local err = conn:errmsg()
        conn:exec("ROLLBACK")
        conn:close()
        error(path .. ": " .. err)
    end
end

-- migrations_dir/001.sql, 002.sql... (ALTER TABLE, que IF NOT EXISTS ne sait pas faire) : chacune
-- dans une transaction avec PRAGMA user_version (pas de BEGIN/COMMIT dans les fichiers)
local function migrate(conn)
    local version = 0
    for row in conn:nrows("PRAGMA user_version") do version = row.user_version end

    while true do
        local path = ("%s/%03d.sql"):format(config.migrations_dir, version + 1)
        if not file_exists(path) then break end
        exec_script(conn, "BEGIN;\n" .. read_file(path) .. "\nPRAGMA user_version = " .. (version + 1) .. ";\nCOMMIT;", path)
        version = version + 1
        io.stderr:write(("migration %s appliquée\n"):format(path))
    end
end

-- Au démarrage : schémas du framework, de l'application, puis migrations
function db.init()
    local conn = db.open()
    for _, schema in ipairs(FRAMEWORK_SCHEMAS) do
        if schema.enabled() then
            local path = LIB_DIR .. "/" .. schema.file
            exec_script(conn, read_file(path), path)
        end
    end
    exec_script(conn, read_file(config.schema_path), config.schema_path)
    migrate(conn)
    conn:close()
end

return db
