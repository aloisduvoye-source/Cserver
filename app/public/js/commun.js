// Chargé par toutes les pages : lien de compte (et Admin) dans la barre de liens.
import { utilisateurConnecte } from "/js/api.js";

// « Connexion » ou le nom de l'utilisateur connecté
const lien = document.getElementById("lien-compte");
if (lien) {
    const user = await utilisateurConnecte();
    if (user) {
        lien.textContent = user.username;
        lien.href = "/compte.html";
        // Simple raccourci : la page elle-même est protégée côté serveur (403 sinon)
        if (user.role === "admin") {
            const admin = document.createElement("a");
            admin.href = "/api/admin";
            admin.textContent = "Admin";
            lien.before(admin, " · ");
        }
    }
}
