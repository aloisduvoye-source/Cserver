-- 001 : rôle des comptes, 'user' par défaut. Le rôle admin se donne dans la base
-- (voir app/util/roles.lua).
-- Pas de BEGIN/COMMIT ici : le framework entoure chaque migration d'une transaction.
ALTER TABLE users ADD COLUMN role TEXT NOT NULL DEFAULT 'user';
