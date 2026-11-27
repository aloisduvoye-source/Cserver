import { utilisateurConnecte, brancherFormulaire, supprimer } from "/js/api.js";

const form = document.getElementById("form");
const statut = document.getElementById("statut");
const liste = document.getElementById("messages");

let user = null;

// Le bouton n'est qu'une aide : c'est le serveur qui refuse (403) de supprimer le message d'un autre
function boutonSupprimer(m) {
    const bouton = document.createElement("button");
    bouton.type = "button";
    bouton.textContent = "supprimer";
    bouton.addEventListener("click", async () => {
        if (!confirm("Supprimer ce message ?")) return;
        const res = await supprimer(`/api/messages/${m.id}`);
        if (res.ok) {
            charger();
        } else {
            statut.textContent = await res.text();
        }
    });
    return bouton;
}

async function charger() {
    const res = await fetch("/api/messages");
    const messages = await res.json();

    liste.replaceChildren();
    for (const m of messages) {
        const article = document.createElement("article");

        const entete = document.createElement("div");
        const auteur = document.createElement("strong");
        const date = document.createElement("time");
        // textContent : un message contenant du HTML s'affiche tel quel, sans être exécuté
        auteur.textContent = m.nom;
        date.textContent = m.date;
        if (m.avatar) {
            const image = document.createElement("img");
            image.src = m.avatar;
            image.alt = "";
            image.className = "avatar";
            entete.append(image);
        }
        entete.append(auteur, date);
        if (user && m.nom === user.username) {
            entete.append(boutonSupprimer(m));
        }

        const texte = document.createElement("p");
        texte.textContent = m.message;
        article.append(entete, texte);
        liste.append(article);
    }
}

async function verifierCompte() {
    const zone = document.getElementById("compte");
    const lien = document.createElement("a");

    user = await utilisateurConnecte();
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

await verifierCompte();
charger();
