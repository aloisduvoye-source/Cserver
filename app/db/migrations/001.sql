-- 001 : rôle des comptes. 'user' par défaut ; les comptes listés dans admin_users
-- (config.lua) passent à 'admin' au démarrage du serveur.
-- Pas de BEGIN/COMMIT ici : le framework entoure chaque migration d'une transaction.
ALTER TABLE users ADD COLUMN role TEXT NOT NULL DEFAULT 'user';
