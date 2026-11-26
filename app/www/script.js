const heading = document.querySelector("h1");

if (heading) {
    heading.addEventListener("click", () => {
        const now = new Date().toLocaleTimeString("fr-FR");
        heading.textContent = `hello btw (${now})`;
    });
}

console.log("script.js chargé depuis le serveur C");
