-- Pages du site : une route par adresse, qui envoie le fichier de pages/ (http.page).
-- Ce qui dépend du visiteur (connecté ou non) est fait par le JavaScript de la page.
local http = require("lib.http")

local function page(name)
    return { GET = function() return http.page(name) end }
end

return {
    routes = {
        ["/"]            = page("index.html"),
        ["/livre"]       = page("livre.html"),
        ["/compte"]      = page("compte.html"),
        ["/connexion"]   = page("connexion.html"),
        ["/inscription"] = page("inscription.html"),
        ["/about"]       = page("about.html"),
    },
}
