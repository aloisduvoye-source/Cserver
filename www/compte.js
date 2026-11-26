const statut = document.getElementById("statut");

// Affiche le bloc « connecté » ou les formulaires selon /api/me
async function afficher() {
    const res = await fetch("/api/me");
    const connecte = res.ok;
    document.getElementById("connecte").hidden = !connecte;
    document.getElementById("anonyme").hidden = connecte;
    if (connecte) {
        const user = await res.json();
        document.getElementById("username").textContent = user.username;
    }
}

// Envoie un formulaire à url et réaffiche la page si ça a marché
function brancher(id, url) {
    const form = document.getElementById(id);
    form.addEventListener("submit", async (event) => {
        event.preventDefault();
        const res = await fetch(url, {
            method: "POST",
            body: new URLSearchParams(new FormData(form)),
        });
        if (res.ok) {
            form.reset();
            statut.textContent = "";
            afficher();
        } else {
            statut.textContent = await res.text();
        }
    });
}

brancher("login", "/api/login");
brancher("register", "/api/register");

document.getElementById("logout").addEventListener("click", async () => {
    await fetch("/api/logout", { method: "POST" });
    statut.textContent = "";
    afficher();
});

afficher();
