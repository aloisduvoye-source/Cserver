const res = await fetch("/api/hello");
const data = await res.json();
document.getElementById("message").textContent = data.message;
