-- Tables utilisées par framework/lib/auth.lua, appliquées par db.init() avant le schéma
-- de l'application. Chaque instruction doit pouvoir être rejouée sans effet : IF NOT EXISTS.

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

-- Inscriptions récentes, pour limiter la création de comptes par IP
CREATE TABLE IF NOT EXISTS registrations (
    ip   TEXT NOT NULL,
    time INTEGER NOT NULL             -- timestamp Unix
);
CREATE INDEX IF NOT EXISTS registrations_ip ON registrations(ip, time);
