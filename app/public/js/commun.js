// Chargé par toutes les pages : thème clair / sombre et bouton de compte de la barre.
import { utilisateurConnecte } from "/js/api.js";

// Sans choix du visiteur, le CSS suit le système : le script ne s'en mêle que si on a
// cliqué sur le bouton (choix mémorisé dans data-theme).
const racine = document.documentElement;
try {
    const memorise = localStorage.getItem("theme");
    if (memorise) racine.dataset.theme = memorise;
} catch { /* stockage indisponible (navigation privée) : thème du système */ }

document.getElementById("theme")?.addEventListener("click", () => {
    const actuel = racine.dataset.theme
        ?? (matchMedia("(prefers-color-scheme: light)").matches ? "clair" : "sombre");
    const theme = actuel === "clair" ? "sombre" : "clair";
    racine.dataset.theme = theme;
    try { localStorage.setItem("theme", theme); } catch { /* pas mémorisé, tant pis */ }
});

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
            lien.before(admin);
        }
    }
}
