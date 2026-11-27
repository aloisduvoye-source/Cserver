// Utilisateur connecté ({ username, role, avatar }) ou null. Une seule requête par page, partagée par
// tous les scripts ; recharger : après une déconnexion
let moi = null;
export function utilisateurConnecte(recharger = false) {
    if (!moi || recharger) moi = fetch("/api/me").then((res) => (res.ok ? res.json() : null));
    return moi;
}

// Pour les pages réservées aux visiteurs (connexion, inscription) : si on est déjà
// connecté, on part directement vers url
export async function redirigerSiConnecte(url) {
    if (await utilisateurConnecte()) location.replace(url);
}

export function post(url, body) {
    return fetch(url, { method: "POST", body });
}

export function supprimer(url) {
    return fetch(url, { method: "DELETE" });
}

// Envoie form à url en POST à chaque validation.
// Succès : vide le formulaire et le message d'erreur, puis appelle apresSucces(réponse).
// Échec : affiche le texte renvoyé par le serveur dans l'élément statut.
export function brancherFormulaire(form, url, statut, apresSucces) {
    form.addEventListener("submit", async (event) => {
        event.preventDefault();
        const res = await post(url, new URLSearchParams(new FormData(form)));
        if (res.ok) {
            form.reset();
            statut.textContent = "";
            apresSucces?.(res);
        } else {
            statut.textContent = await res.text();
        }
    });
}
