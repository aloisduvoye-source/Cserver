import { utilisateurConnecte, brancherFormulaire } from "/js/api.js";

const form = document.getElementById("form");
const statut = document.getElementById("statut");
const liste = document.getElementById("messages");

async function charger() {
    const res = await fetch("/api/messages");
    const messages = await res.json();

    liste.replaceChildren();
    for (const m of messages) {
        const p = document.createElement("p");
        const entete = document.createElement("strong");
        // textContent : un message contenant du HTML s'affiche tel quel, sans être exécuté
        entete.textContent = `${m.nom} (${m.date})`;
        p.append(entete, document.createElement("br"), m.message);
        liste.append(p);
    }
}

// Formulaire visible seulement si connecté, sinon lien vers la page compte
async function verifierCompte() {
    const zone = document.getElementById("compte");
    const lien = document.createElement("a");

    const user = await utilisateurConnecte();
    if (user) {
        lien.href = "/compte.html";
        lien.textContent = "mon compte";
        zone.replaceChildren(`Connecté en tant que ${user.username} (`, lien, ")");
    } else {
        lien.href = "/connexion.html";
        lien.textContent = "Connecte-toi";
        zone.replaceChildren(lien, " pour écrire un message.");
    }
    form.hidden = !user;
}

brancherFormulaire(form, "/api/messages", statut, charger);

verifierCompte();
charger();
