-- Schéma de la base, exécuté une fois au démarrage du serveur (db.init() dans framework/lib/db.lua).
-- Chaque instruction doit pouvoir être rejouée sans effet : IF NOT EXISTS.

CREATE TABLE IF NOT EXISTS messages (
    id    INTEGER PRIMARY KEY AUTOINCREMENT,
    nom   TEXT NOT NULL,            -- nom d'utilisateur de l'auteur
    texte TEXT NOT NULL,
    date  TEXT NOT NULL DEFAULT (datetime('now', 'localtime'))
);

CREATE TABLE IF NOT EXISTS users (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    username      TEXT NOT NULL UNIQUE COLLATE NOCASE,  -- "Alois" et "alois" sont le même compte
    password_hash TEXT NOT NULL,                        -- format encodé Argon2id ($argon2id$...)
    created       TEXT NOT NULL DEFAULT (datetime('now', 'localtime'))
);

CREATE TABLE IF NOT EXISTS sessions (
    token   TEXT PRIMARY KEY,         -- 64 caractères hexadécimaux tirés de /dev/urandom
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    expires INTEGER NOT NULL          -- timestamp Unix
);

-- Échecs de connexion récents, pour limiter les essais par IP
CREATE TABLE IF NOT EXISTS login_failures (
    ip   TEXT NOT NULL,
    time INTEGER NOT NULL             -- timestamp Unix
);
CREATE INDEX IF NOT EXISTS login_failures_ip ON login_failures(ip, time);
