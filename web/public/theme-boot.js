// Sets the theme before the first paint so there is no flash. Kept as a file, not an inline
// script, so the Content-Security-Policy can say script-src 'self' without 'unsafe-inline'.
(function () {
  try {
    var t = localStorage.getItem("pocket-nas-theme");
    if (t !== "dark" && t !== "light") {
      t = window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
    }
    document.documentElement.dataset.theme = t;
    document.documentElement.style.colorScheme = t;
  } catch (e) {}
})();
