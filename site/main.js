/* Pocket NAS site. Vanilla JS, no dependencies, no network requests. */
(function () {
  "use strict";

  var root = document.documentElement;
  var reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");

  /* ---------- Theme toggle ---------- */
  var toggle = document.getElementById("theme-toggle");
  var metaLight = document.querySelector('meta[name="theme-color"][media*="light"]');
  var metaDark = document.querySelector('meta[name="theme-color"][media*="dark"]');

  function currentTheme() {
    return root.getAttribute("data-theme") === "dark" ? "dark" : "light";
  }
  function syncToggle() {
    if (!toggle) return;
    var dark = currentTheme() === "dark";
    toggle.setAttribute("aria-label", dark ? "Switch to light theme" : "Switch to dark theme");
  }
  function setTheme(theme, save) {
    root.setAttribute("data-theme", theme);
    if (save) { try { localStorage.setItem("pocket-nas-site-theme", theme); } catch (e) {} }
    // Make the browser UI colour follow the explicit choice.
    var color = theme === "dark" ? "#090A0D" : "#F6F7F9";
    if (metaLight) metaLight.setAttribute("content", color);
    if (metaDark) metaDark.setAttribute("content", color);
    syncToggle();
  }
  if (toggle) {
    syncToggle();
    toggle.addEventListener("click", function () {
      setTheme(currentTheme() === "dark" ? "light" : "dark", true);
    });
  }
  // Follow the system if the visitor has not chosen.
  if (window.matchMedia) {
    var mq = window.matchMedia("(prefers-color-scheme: dark)");
    var onSystem = function (e) {
      var saved = null;
      try { saved = localStorage.getItem("pocket-nas-site-theme"); } catch (err) {}
      if (!saved) setTheme(e.matches ? "dark" : "light", false);
    };
    if (mq.addEventListener) mq.addEventListener("change", onSystem);
  }

  /* ---------- Header border on scroll ---------- */
  var header = document.querySelector(".site-header");
  function onScroll() {
    if (header) header.setAttribute("data-scrolled", window.scrollY > 8 ? "true" : "false");
  }
  window.addEventListener("scroll", onScroll, { passive: true });
  onScroll();

  /* ---------- Copy buttons ---------- */
  var status = document.getElementById("copy-status");
  function fallbackCopy(text) {
    var ta = document.createElement("textarea");
    ta.value = text;
    ta.setAttribute("readonly", "");
    ta.style.cssText = "position:fixed;top:0;left:0;opacity:0";
    document.body.appendChild(ta);
    ta.select();
    var ok = false;
    try { ok = document.execCommand("copy"); } catch (e) {}
    document.body.removeChild(ta);
    return ok;
  }
  function copyText(text) {
    if (navigator.clipboard && window.isSecureContext) {
      return navigator.clipboard.writeText(text).then(function () { return true; }, function () { return fallbackCopy(text); });
    }
    return Promise.resolve(fallbackCopy(text));
  }
  Array.prototype.forEach.call(document.querySelectorAll(".code[data-copy]"), function (block) {
    var btn = block.querySelector(".copy");
    var label = btn && btn.querySelector(".copy-label");
    var code = block.querySelector("code");
    if (!btn || !code) return;
    var timer;
    btn.addEventListener("click", function () {
      // Drop the "$ " prompt markers so the pasted text runs as is.
      var text = code.textContent.split("\n").map(function (l) { return l.replace(/^\$ /, ""); }).join("\n").trim();
      copyText(text).then(function (ok) {
        window.clearTimeout(timer);
        btn.setAttribute("data-copied", ok ? "true" : "false");
        if (label) label.textContent = ok ? "Copied" : "Press Ctrl+C";
        if (status) status.textContent = ok ? "Copied to clipboard." : "Could not copy automatically. Select the text and copy it.";
        if (!ok) {
          var range = document.createRange();
          range.selectNodeContents(code);
          var sel = window.getSelection();
          sel.removeAllRanges();
          sel.addRange(range);
        }
        timer = window.setTimeout(function () {
          btn.removeAttribute("data-copied");
          if (label) label.textContent = "Copy";
          if (status) status.textContent = "";
        }, 2200);
      });
    });
  });

  /* ---------- Screenshot tabs ---------- */
  var tablist = document.getElementById("shot-tabs");
  if (tablist) {
    var tabs = Array.prototype.slice.call(tablist.querySelectorAll('[role="tab"]'));
    var select = function (tab, focus) {
      tabs.forEach(function (t) {
        var on = t === tab;
        t.setAttribute("aria-selected", on ? "true" : "false");
        t.setAttribute("tabindex", on ? "0" : "-1");
        var panel = document.getElementById(t.getAttribute("aria-controls"));
        if (panel) panel.hidden = !on;
      });
      if (focus) tab.focus();
    };
    tabs.forEach(function (tab, i) {
      tab.addEventListener("click", function () { select(tab, false); });
      tab.addEventListener("keydown", function (e) {
        var next = null;
        if (e.key === "ArrowRight") next = tabs[(i + 1) % tabs.length];
        else if (e.key === "ArrowLeft") next = tabs[(i - 1 + tabs.length) % tabs.length];
        else if (e.key === "Home") next = tabs[0];
        else if (e.key === "End") next = tabs[tabs.length - 1];
        if (next) { e.preventDefault(); select(next, true); }
      });
    });
    select(tabs[0], false);
  }

  /* ---------- Scroll reveals ---------- */
  var revealTargets = Array.prototype.slice.call(document.querySelectorAll(
    ".section-head, .split-lead, .promise-list li, .callout, .showcase, .feature-grid li, .route, .wizard-shot, .steps li, .platform-grid li, .faq, .closing-inner"
  ));
  revealTargets.forEach(function (el) { el.classList.add("reveal"); });
  // Stagger siblings that sit in the same grid.
  ["feature-grid", "route-grid", "platform-grid", "steps", "promise-list"].forEach(function (cls) {
    var parent = document.querySelector("." + cls);
    if (!parent) return;
    Array.prototype.forEach.call(parent.children, function (child, i) { child.style.setProperty("--d", (i % 3) * 70 + "ms"); });
  });
  if ("IntersectionObserver" in window && !reduceMotion.matches) {
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (entry.isIntersecting) { entry.target.classList.add("is-in"); io.unobserve(entry.target); }
      });
    }, { rootMargin: "0px 0px -8% 0px", threshold: 0.08 });
    revealTargets.forEach(function (el) { io.observe(el); });
  } else {
    revealTargets.forEach(function (el) { el.classList.add("is-in"); });
  }

  /* ---------- Hero: files flowing from the home computer to a phone and a laptop ---------- */
  var scene = document.getElementById("flow");
  if (scene) {
    var svg = scene.querySelector("svg");
    var chips = Array.prototype.slice.call(scene.querySelectorAll(".chip")).map(function (el) {
      var route = document.getElementById(el.getAttribute("data-route"));
      return { el: el, route: route, len: route.getTotalLength(), delay: parseFloat(el.getAttribute("data-delay")) || 0, arrived: false, lastT: 0 };
    });
    var pings = { "route-phone": document.getElementById("ping-phone"), "route-laptop": document.getElementById("ping-laptop") };
    var CYCLE = 7;      // seconds for one trip
    var CHIP_W = 150, CHIP_H = 34;

    var ease = function (t) { return 0.35 * t + 0.65 * (0.5 - Math.cos(Math.PI * t) / 2); };
    var smooth = function (a, b, x) { var t = Math.max(0, Math.min(1, (x - a) / (b - a))); return t * t * (3 - 2 * t); };

    var place = function (c, t) {
      var p = c.route.getPointAtLength(ease(t) * c.len);
      var fade = smooth(0, 0.12, t) * (1 - smooth(0.86, 0.98, t));
      var scale = (0.45 + 0.55 * smooth(0, 0.2, t)) * (1 - 0.6 * smooth(0.78, 1, t));
      c.el.setAttribute("transform", "translate(" + (p.x - CHIP_W / 2 * scale).toFixed(1) + " " + (p.y - CHIP_H / 2 * scale).toFixed(1) + ") scale(" + scale.toFixed(3) + ")");
      c.el.style.opacity = fade.toFixed(3);
    };
    var ping = function (c) {
      var ring = pings[c.route.id];
      if (!ring || !ring.animate) return;
      ring.animate(
        [{ opacity: 0.8, transform: "scale(0.6)" }, { opacity: 0, transform: "scale(2.3)" }],
        { duration: 900, easing: "cubic-bezier(0.22, 1, 0.36, 1)" }
      );
    };

    // A calm still frame: four files part-way along their routes.
    var still = function () {
      var spots = [0.46, 0.62, 0.78, 0.3];
      chips.forEach(function (c, i) { place(c, spots[i]); c.el.style.opacity = "1"; });
      scene.setAttribute("data-ready", "true");
    };

    var raf = 0, running = false, t0 = 0;
    var frame = function (now) {
      if (!running) return;
      var secs = (now - t0) / 1000;
      chips.forEach(function (c) {
        var local = secs - c.delay;
        if (local < 0) { c.el.style.opacity = "0"; return; }
        var t = (local % CYCLE) / CYCLE;
        if (t < c.lastT) c.arrived = false;           // new trip began
        if (!c.arrived && t > 0.88) { c.arrived = true; ping(c); }
        c.lastT = t;
        place(c, t);
      });
      raf = window.requestAnimationFrame(frame);
    };
    var start = function () {
      if (running || reduceMotion.matches) return;
      running = true;
      t0 = performance.now();
      chips.forEach(function (c) { c.arrived = false; c.lastT = 0; });
      scene.setAttribute("data-ready", "true");
      raf = window.requestAnimationFrame(frame);
    };
    var stop = function () { running = false; window.cancelAnimationFrame(raf); };

    if (reduceMotion.matches) {
      still();
    } else {
      chips.forEach(function (c) { place(c, 0); c.el.style.opacity = "0"; });
      scene.setAttribute("data-ready", "true");
      var visible = true;
      var sync = function () { (visible && !document.hidden) ? start() : stop(); };
      if ("IntersectionObserver" in window) {
        new IntersectionObserver(function (entries) { visible = entries[0].isIntersecting; sync(); }, { threshold: 0.05 }).observe(svg);
      }
      document.addEventListener("visibilitychange", sync);
      sync();
    }
    // Switch between animated and still if the system setting changes.
    var onMotion = function () {
      if (reduceMotion.matches) { stop(); still(); }
      else { chips.forEach(function (c) { c.el.style.opacity = "0"; }); start(); }
    };
    if (reduceMotion.addEventListener) reduceMotion.addEventListener("change", onMotion);
  }
})();
