import { brancherFormulaire, redirigerSiConnecte } from "/js/api.js";

redirigerSiConnecte("/compte.html");

brancherFormulaire(document.getElementById("login"), "/api/login",
    document.getElementById("statut"), () => location.assign("/compte.html"));
