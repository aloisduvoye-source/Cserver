const stats = await fetch("/api/stats").then((res) => res.json()).catch(() => ({}));
for (const el of document.querySelectorAll("[data-stat]")) {
    el.textContent = stats[el.dataset.stat] ?? "–";
}
