-- GET /api/doc : documentation du framework (app/util/doc.lua), affichée par public/doc.html
local doc = require("util.doc")

return {
    routes = {
        ["/api/doc"] = { GET = function() return doc.build() end },
    },
}
