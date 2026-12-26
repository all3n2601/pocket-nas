/* Pocket NAS site. Vanilla JS, no dependencies, no network requests.
   Motion is only ever applied when <html> has the "m" class, which the inline head script sets when
   neither the system nor the footer switch asks for reduced motion. Take it away and the page is still. */
(function () {
  "use strict";

  var root = document.documentElement;
  var MOTION_KEY = "pocket-nas-site-motion";
  var osReduce = window.matchMedia("(prefers-reduced-motion: reduce)");
  var finePointer = window.matchMedia("(hover: hover) and (pointer: fine)");
  var isM = function () { return root.classList.contains("m"); };
  var $ = function (sel, ctx) { return (ctx || document).querySelector(sel); };
  var $$ = function (sel, ctx) { return Array.prototype.slice.call((ctx || document).querySelectorAll(sel)); };
  var clamp = function (v, a, b) { return Math.max(a, Math.min(b, v)); };
  var raf = window.requestAnimationFrame.bind(window);
  var onMotion = [];   // callbacks run when motion is switched on or off

  /* ---------- Theme toggle (circular reveal where View Transitions exist) ---------- */
  var toggle = document.getElementById("theme-toggle");
  var metaLight = $('meta[name="theme-color"][media*="light"]');
  var metaDark = $('meta[name="theme-color"][media*="dark"]');
  var currentTheme = function () { return root.getAttribute("data-theme") === "dark" ? "dark" : "light"; };
  function syncToggle() {
    if (toggle) toggle.setAttribute("aria-label", currentTheme() === "dark" ? "Switch to light theme" : "Switch to dark theme");
  }
  function setTheme(theme, save) {
    root.setAttribute("data-theme", theme);
    if (save) { try { localStorage.setItem("pocket-nas-site-theme", theme); } catch (e) {} }
    var color = theme === "dark" ? "#090A0D" : "#F6F7F9";
    if (metaLight) metaLight.setAttribute("content", color);
    if (metaDark) metaDark.setAttribute("content", color);
    syncToggle();
  }
  function switchTheme(next) {
    if (!document.startViewTransition || !isM()) { setTheme(next, true); return; }
    var r = toggle.getBoundingClientRect();
    var x = r.left + r.width / 2, y = r.top + r.height / 2;
    var radius = Math.hypot(Math.max(x, window.innerWidth - x), Math.max(y, window.innerHeight - y));
    root.classList.add("vt");
    var vt = document.startViewTransition(function () { setTheme(next, true); });
    vt.ready.then(function () {
      root.animate(
        { clipPath: ["circle(0px at " + x + "px " + y + "px)", "circle(" + radius + "px at " + x + "px " + y + "px)"] },
        { duration: 700, easing: "cubic-bezier(0.22, 1, 0.36, 1)", pseudoElement: "::view-transition-new(root)" }
      );
    }, function () {});
    vt.finished.then(function () { root.classList.remove("vt"); }, function () { root.classList.remove("vt"); });
  }
  if (toggle) {
    syncToggle();
    toggle.addEventListener("click", function () { switchTheme(currentTheme() === "dark" ? "light" : "dark"); });
  }
  if (window.matchMedia) {
    var mq = window.matchMedia("(prefers-color-scheme: dark)");
    var onSystem = function (e) {
      var saved = null;
      try { saved = localStorage.getItem("pocket-nas-site-theme"); } catch (err) {}
      if (!saved) setTheme(e.matches ? "dark" : "light", false);
    };
    if (mq.addEventListener) mq.addEventListener("change", onSystem);
  }

  /* ---------- Reduce motion switch (footer) ---------- */
  var mtBtn = document.getElementById("motion-toggle");
  var mtNote = document.getElementById("motion-note");
  var mtNoteDefault = mtNote ? mtNote.textContent : "";
  function applyMotion() {
    var stored = null;
    try { stored = localStorage.getItem(MOTION_KEY); } catch (e) {}
    var on = !osReduce.matches && stored !== "reduce";
    root.classList.toggle("m", on);
    if (mtBtn) {
      mtBtn.setAttribute("aria-pressed", on ? "false" : "true");
      mtBtn.disabled = osReduce.matches;
      if (mtNote) mtNote.textContent = osReduce.matches ? "Your system already asks for reduced motion, so this site is keeping still." : mtNoteDefault;
    }
    if (!on) endIntro(false);
    onMotion.forEach(function (fn) { fn(on); });
  }
  if (mtBtn) {
    mtBtn.addEventListener("click", function () {
      try { localStorage.setItem(MOTION_KEY, isM() ? "reduce" : "allow"); } catch (e) {}
      applyMotion();
    });
  }
  if (osReduce.addEventListener) osReduce.addEventListener("change", applyMotion);
  document.addEventListener("visibilitychange", function () { root.classList.toggle("th", document.hidden); });

  /* ---------- Intro (first visit of a session) ---------- */
  var intro = document.getElementById("intro");
  var introSkip = document.getElementById("intro-skip");
  var introTimer = 0;
  function retimeHero() {
    if (!document.getAnimations) return;
    $$(".hero h1 .ln > span, .hero [data-in]").forEach(function (el) {
      var n = parseFloat(getComputedStyle(el).getPropertyValue("--n")) || 0;
      el.getAnimations().forEach(function (a) {
        if (a.animationName === "ln-up" || a.animationName === "rise") { a.effect.updateTiming({ delay: n * 70 }); a.currentTime = 0; }
      });
    });
  }
  function endIntro(fast) {
    if (!intro) return;
    var el = intro, btn = introSkip;
    intro = null; introSkip = null;
    window.clearTimeout(introTimer);
    var remove = function () {
      if (el.parentNode) el.parentNode.removeChild(el);
      if (btn && btn.parentNode) btn.parentNode.removeChild(btn);
      root.classList.remove("intro-skipping");
      root.classList.add("intro-done");
    };
    if (fast) { root.classList.add("intro-skipping"); retimeHero(); window.setTimeout(remove, 260); } else remove();
  }
  if (intro && root.classList.contains("intro-on")) {
    var skip = function () { endIntro(true); };
    intro.addEventListener("click", skip);
    if (introSkip) introSkip.addEventListener("click", skip);
    var anyKey = function (e) {
      if (e.key === "Shift" || e.key === "Control" || e.key === "Alt" || e.key === "Meta") return;
      document.removeEventListener("keydown", anyKey, true);
      skip();
    };
    document.addEventListener("keydown", anyKey, true);
    ["wheel", "touchstart"].forEach(function (t) { window.addEventListener(t, function h() { window.removeEventListener(t, h); skip(); }, { passive: true }); });
    // Natural end, measured from when the page started, so a late script still ends on time.
    introTimer = window.setTimeout(function () { endIntro(false); }, Math.max(0, 2350 - performance.now()));
  } else if (intro) {
    intro.parentNode.removeChild(intro);
    if (introSkip) introSkip.parentNode.removeChild(introSkip);
    intro = introSkip = null;
  }
  window.addEventListener("pageshow", function (e) { if (e.persisted) endIntro(false); });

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
  $$(".code[data-copy]").forEach(function (block) {
    var btn = $(".copy", block);
    var label = btn && $(".copy-label", btn);
    var code = $("code", block);
    if (!btn || !code) return;
    var timer;
    btn.addEventListener("click", function () {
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

  /* ---------- Screenshot tabs (slide and crossfade) ---------- */
  var tablist = document.getElementById("shot-tabs");
  if (tablist) {
    var tabs = $$('[role="tab"]', tablist);
    var panelOf = function (t) { return document.getElementById(t.getAttribute("aria-controls")); };
    var current = tabs[0], tabTimer = 0;
    var settle = function () {
      window.clearTimeout(tabTimer);
      tabs.forEach(function (t) {
        var p = panelOf(t);
        p.classList.remove("is-enter", "is-leave");
        p.hidden = t !== current;
      });
    };
    var select = function (tab, focus) {
      var from = current;
      if (tab !== from) {
        var oldP = panelOf(from), newP = panelOf(tab);
        settle();
        current = tab;
        if (isM()) {
          var dir = tabs.indexOf(tab) > tabs.indexOf(from) ? 1 : -1;
          oldP.style.setProperty("--dir", dir); newP.style.setProperty("--dir", dir);
          oldP.hidden = false; newP.hidden = false;
          oldP.classList.add("is-leave"); newP.classList.add("is-enter");
          tabTimer = window.setTimeout(settle, 600);
        } else settle();
      }
      tabs.forEach(function (t) {
        var on = t === tab;
        t.setAttribute("aria-selected", on ? "true" : "false");
        t.setAttribute("tabindex", on ? "0" : "-1");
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
    settle();
    tabs[0].setAttribute("aria-selected", "true");
  }

  /* ---------- Reveals: split headings into words, stagger what arrives together ---------- */
  $$("main h2").forEach(function (h) {
    var words = h.textContent.trim().replace(/\s+/g, " ").split(" ");
    h.textContent = "";
    words.forEach(function (w, i) {
      var outer = document.createElement("span"), inner = document.createElement("span");
      outer.className = "w"; inner.className = "wi"; inner.style.setProperty("--wi", i); inner.textContent = w;
      outer.appendChild(inner); h.appendChild(outer);
      if (i < words.length - 1) h.appendChild(document.createTextNode(" "));
    });
    h.classList.add("rh");
  });
  var revealSel = ".section-head p, .split-lead > p, .split-lead .note, .scene-fig, .promise-list li, .callout, .showcase, .feature-grid li, .route, .wizard-shot, .more-ways, .steps li, .platform-grid li, .faq, .closing-inner .cta-row";
  var revealEls = $$(revealSel);
  revealEls.forEach(function (el) { el.classList.add("reveal"); });
  if ("IntersectionObserver" in window) {
    var io = new IntersectionObserver(function (entries) {
      var hits = entries.filter(function (e) { return e.isIntersecting; })
        .sort(function (a, b) { return a.boundingClientRect.top - b.boundingClientRect.top || a.boundingClientRect.left - b.boundingClientRect.left; });
      hits.forEach(function (entry, i) {
        var el = entry.target, delay = Math.min(i, 6) * 75;
        if (el.classList.contains("reveal")) {
          el.style.setProperty("--d", delay + "ms");
          window.setTimeout(function () { el.classList.remove("reveal"); }, 1500 + delay);
        }
        el.classList.add("is-in");
        io.unobserve(el);
      });
    }, { rootMargin: "0px 0px -8% 0px", threshold: 0.08 });
    revealEls.concat($$("main h2.rh")).forEach(function (el) { io.observe(el); });
  } else {
    revealEls.concat($$("main h2.rh")).forEach(function (el) { el.classList.add("is-in"); });
  }

  /* ---------- Scroll: header border, parallax, install-line progress (one rAF-throttled listener) ---------- */
  var header = $(".site-header");
  var par = $$("[data-par]").map(function (el) {
    return { el: el, k: parseFloat(el.getAttribute("data-par")) || 0, top: el.hasAttribute("data-par-top"), ref: 0, y: 0, on: false };
  });
  var stepsWrap = $(".steps-wrap"), stepsLine = $(".steps-line"), stepsOn = false, stepsTop = 0, stepsH = 1;
  var measure = function () {
    var sy = window.pageYOffset, vh = window.innerHeight;
    par.forEach(function (p) {
      var r = p.el.getBoundingClientRect();
      p.ref = p.top ? 0 : r.top + sy - p.y + r.height / 2 - vh / 2;
    });
    if (stepsWrap) {
      var rr = stepsWrap.getBoundingClientRect();
      stepsTop = rr.top + sy; stepsH = Math.max(1, rr.height);
      var lis = $$(".steps > li", stepsWrap);
      if (stepsLine && lis.length) stepsLine.style.bottom = Math.max(0, lis[lis.length - 1].offsetHeight - 18) + "px";
    }
  };
  var ticking = false;
  var frameScroll = function () {
    ticking = false;
    var sy = window.pageYOffset;
    if (header) header.setAttribute("data-scrolled", sy > 8 ? "true" : "false");
    if (!isM()) return;
    par.forEach(function (p) {
      if (!p.on) return;
      var y = clamp((sy - p.ref) * p.k, -90, 90);
      if (Math.abs(y - p.y) > 0.15) { p.y = y; p.el.style.setProperty("--py", y.toFixed(1)); }
    });
    if (stepsOn && stepsLine) {
      var prog = clamp((sy + window.innerHeight * 0.65 - stepsTop) / stepsH, 0, 1);
      stepsLine.style.setProperty("--sd", (1 - prog).toFixed(3));
    }
  };
  var queue = function () { if (!ticking) { ticking = true; raf(frameScroll); } };
  window.addEventListener("scroll", queue, { passive: true });
  window.addEventListener("resize", function () { measure(); queue(); });
  window.addEventListener("load", function () { measure(); queue(); });
  measure(); frameScroll();
  onMotion.push(function (on) {
    if (!on) { par.forEach(function (p) { p.y = 0; p.el.style.removeProperty("--py"); }); if (stepsLine) stepsLine.style.removeProperty("--sd"); }
    else { measure(); queue(); }
  });

  /* ---------- Things that only run while on screen ---------- */
  var watch = function (els, fn, opts) {
    if (!("IntersectionObserver" in window)) { els.forEach(function (el) { fn(el, true); }); return; }
    var o = new IntersectionObserver(function (entries) { entries.forEach(function (e) { fn(e.target, e.isIntersecting); }); }, opts || { threshold: 0.12 });
    els.forEach(function (el) { o.observe(el); });
  };
  watch($$(".route, .scene-fig"), function (el, on) { el.classList.toggle("is-live", on); });
  watch($$(".closing"), function (el, on) { el.setAttribute("data-off", on ? "false" : "true"); if (on) el.classList.add("is-in"); }, { threshold: 0.25 });
  watch(par.map(function (p) { return p.el; }), function (el, on) {
    par.forEach(function (p) { if (p.el === el) p.on = on; });
    if (on) queue();
  }, { rootMargin: "20% 0px 20% 0px", threshold: 0 });
  if (stepsWrap) watch([stepsWrap], function (el, on) { stepsOn = on; if (on) queue(); }, { rootMargin: "10% 0px 10% 0px", threshold: 0 });
  var hero = document.getElementById("hero");
  if (hero) watch([hero], function (el, on) { el.setAttribute("data-off", on ? "false" : "true"); }, { threshold: 0.02 });

  /* ---------- Pointer effects (desktop pointers, motion allowed) ---------- */
  var fx = function () { return isM() && finePointer.matches; };

  // Hero cursor glow
  if (hero) {
    var gx = 0, gy = 0, gTick = false, gRect = null;
    var drawGlow = function () { gTick = false; hero.style.setProperty("--gx", gx.toFixed(0)); hero.style.setProperty("--gy", gy.toFixed(0)); };
    hero.addEventListener("pointermove", function (e) {
      if (!fx() || e.pointerType !== "mouse") return;
      if (!gRect) gRect = hero.getBoundingClientRect();
      hero.classList.add("hg-on");
      gx = e.clientX - gRect.left; gy = e.clientY - gRect.top;
      hero.style.setProperty("--go", "0.75");
      if (!gTick) { gTick = true; raf(drawGlow); }
    });
    hero.addEventListener("pointerleave", function () { gRect = null; hero.style.setProperty("--go", "0"); });
    window.addEventListener("scroll", function () { gRect = null; }, { passive: true });
  }

  // Magnetic primary buttons
  var mags = $$("[data-magnetic]");
  if (mags.length) {
    var mx = 0, my = 0, mTick = false;
    var pullAll = function () {
      mTick = false;
      mags.forEach(function (b) {
        var r = b.getBoundingClientRect(), cx = r.left + r.width / 2, cy = r.top + r.height / 2;
        var dx = mx - cx, dy = my - cy, d = Math.hypot(dx, dy), reach = Math.max(r.width, 120) * 0.9;
        if (d < reach) { var f = (1 - d / reach); b.style.setProperty("--mx", (dx * f * 0.22).toFixed(1) + "px"); b.style.setProperty("--my", (dy * f * 0.3).toFixed(1) + "px"); b.setAttribute("data-pulled", "1"); }
        else if (b.hasAttribute("data-pulled")) { b.style.removeProperty("--mx"); b.style.removeProperty("--my"); b.removeAttribute("data-pulled"); }
      });
    };
    window.addEventListener("pointermove", function (e) {
      if (!fx() || e.pointerType !== "mouse") return;
      mx = e.clientX; my = e.clientY;
      if (!mTick) { mTick = true; raf(pullAll); }
    }, { passive: true });
  }

  // 3D tilt on the browser frame
  $$("[data-tilt]").forEach(function (frame) {
    var tx = 0, ty = 0, px = 0.5, py = 0.5, tTick = false, rect = null;
    var draw = function () {
      tTick = false;
      frame.style.setProperty("--rx", (-(py - 0.5) * 6).toFixed(2) + "deg");
      frame.style.setProperty("--ry", ((px - 0.5) * 8).toFixed(2) + "deg");
      frame.style.setProperty("--lx", (px * 100).toFixed(1) + "%");
      frame.style.setProperty("--ly", (py * 100).toFixed(1) + "%");
      frame.style.setProperty("--lo", "1");
    };
    frame.addEventListener("pointermove", function (e) {
      if (!fx() || e.pointerType !== "mouse") return;
      if (!rect) rect = frame.getBoundingClientRect();
      frame.classList.add("is-tilting");
      px = clamp((e.clientX - rect.left) / rect.width, 0, 1); py = clamp((e.clientY - rect.top) / rect.height, 0, 1);
      if (!tTick) { tTick = true; raf(draw); }
    });
    frame.addEventListener("pointerleave", function () {
      rect = null; frame.classList.remove("is-tilting");
      ["--rx", "--ry", "--lx", "--ly", "--lo"].forEach(function (v) { frame.style.removeProperty(v); });
    });
    window.addEventListener("scroll", function () { rect = null; }, { passive: true });
  });

  // Spotlight that follows the pointer across feature and route cards
  $$(".feature-grid, .route-grid").forEach(function (grid) {
    var card = null, sx = 0, sy2 = 0, sTick = false;
    var draw = function () {
      sTick = false;
      if (!card) return;
      var r = card.getBoundingClientRect();
      card.style.setProperty("--px", (sx - r.left).toFixed(0) + "px");
      card.style.setProperty("--py", (sy2 - r.top).toFixed(0) + "px");
    };
    grid.addEventListener("pointermove", function (e) {
      if (!fx() || e.pointerType !== "mouse") return;
      var c = e.target.closest ? e.target.closest(".feature-grid li, .route") : null;
      if (c !== card && card) { card.style.removeProperty("--px"); card.style.removeProperty("--py"); }
      card = c; sx = e.clientX; sy2 = e.clientY;
      if (card && !sTick) { sTick = true; raf(draw); }
    });
    grid.addEventListener("pointerleave", function () {
      if (card) { card.style.removeProperty("--px"); card.style.removeProperty("--py"); }
      card = null;
    });
  });

  onMotion.push(function (on) {
    if (on) return;
    mags.forEach(function (b) { b.style.removeProperty("--mx"); b.style.removeProperty("--my"); });
    if (hero) hero.style.setProperty("--go", "0");
  });

  /* ---------- Install line: size it to end at the last step ---------- */
  if (window.ResizeObserver && stepsWrap) new ResizeObserver(function () { measure(); queue(); }).observe(stepsWrap);

  /* ---------- Hero: files flowing from the home computer to a phone and a laptop ---------- */
  var scene = document.getElementById("flow");
  if (scene) {
    var svg = $("svg", scene);
    var NS = "http://www.w3.org/2000/svg";
    var trailLayer = document.getElementById("trails");
    var TRAIL = 5;
    var chips = $$(".chip", scene).map(function (el) {
      var route = document.getElementById(el.getAttribute("data-route"));
      var dots = [];
      for (var i = 0; i < TRAIL; i++) {
        var c = document.createElementNS(NS, "circle");
        c.setAttribute("r", (4.4 - i * 0.62).toFixed(2));
        c.style.opacity = "0";
        trailLayer.appendChild(c);
        dots.push(c);
      }
      return { el: el, route: route, len: route.getTotalLength(), delay: parseFloat(el.getAttribute("data-delay")) || 0, arrived: false, lastT: 0, dots: dots };
    });
    var pings = { "route-phone": document.getElementById("ping-phone"), "route-laptop": document.getElementById("ping-laptop") };
    var CYCLE = 7;
    var CHIP_W = 150, CHIP_H = 34;

    var ease = function (t) { return 0.35 * t + 0.65 * (0.5 - Math.cos(Math.PI * t) / 2); };
    var smooth = function (a, b, x) { var t = clamp((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); };

    var place = function (c, t, trail) {
      var p = c.route.getPointAtLength(ease(t) * c.len);
      var fade = smooth(0, 0.12, t) * (1 - smooth(0.86, 0.98, t));
      var scale = (0.45 + 0.55 * smooth(0, 0.2, t)) * (1 - 0.6 * smooth(0.78, 1, t));
      c.el.setAttribute("transform", "translate(" + (p.x - CHIP_W / 2 * scale).toFixed(1) + " " + (p.y - CHIP_H / 2 * scale).toFixed(1) + ") scale(" + scale.toFixed(3) + ")");
      c.el.style.opacity = fade.toFixed(3);
      for (var i = 0; i < TRAIL; i++) {
        var d = c.dots[i], tt = t - (i + 1) * 0.034;
        if (!trail || tt <= 0.02) { d.style.opacity = "0"; continue; }
        var q = c.route.getPointAtLength(ease(tt) * c.len);
        d.setAttribute("cx", q.x.toFixed(1)); d.setAttribute("cy", q.y.toFixed(1));
        d.style.opacity = (fade * (0.5 - i * 0.09)).toFixed(3);
      }
    };
    var ping = function (c) {
      var ring = pings[c.route.id];
      if (!ring || !ring.animate) return;
      ring.animate([{ opacity: 0.8, transform: "scale(0.6)" }, { opacity: 0, transform: "scale(2.3)" }], { duration: 900, easing: "cubic-bezier(0.22, 1, 0.36, 1)" });
    };
    var still = function () {
      var spots = [0.46, 0.62, 0.78, 0.3];
      chips.forEach(function (c, i) { place(c, spots[i], false); c.el.style.opacity = "1"; });
      scene.setAttribute("data-ready", "true");
    };
    var rafId = 0, running = false, t0 = 0;
    var frame = function (now) {
      if (!running) return;
      var secs = (now - t0) / 1000;
      chips.forEach(function (c) {
        var local = secs - c.delay;
        if (local < 0) { c.el.style.opacity = "0"; return; }
        var t = (local % CYCLE) / CYCLE;
        if (t < c.lastT) c.arrived = false;
        if (!c.arrived && t > 0.88) { c.arrived = true; ping(c); }
        c.lastT = t;
        place(c, t, true);
      });
      rafId = raf(frame);
    };
    var visible = true;
    var start = function () {
      if (running || !isM()) return;
      running = true; t0 = performance.now();
      chips.forEach(function (c) { c.arrived = false; c.lastT = 0; });
      scene.setAttribute("data-ready", "true");
      rafId = raf(frame);
    };
    var stop = function () { running = false; window.cancelAnimationFrame(rafId); };
    var sync = function () { (visible && !document.hidden && isM()) ? start() : stop(); };

    if (isM()) {
      chips.forEach(function (c) { place(c, 0, false); c.el.style.opacity = "0"; });
      scene.setAttribute("data-ready", "true");
    } else still();
    if ("IntersectionObserver" in window) {
      new IntersectionObserver(function (entries) { visible = entries[0].isIntersecting; scene.setAttribute("data-off", visible ? "false" : "true"); sync(); }, { threshold: 0.05 }).observe(svg);
    }
    document.addEventListener("visibilitychange", sync);
    sync();
    onMotion.push(function (on) {
      if (on) { chips.forEach(function (c) { c.el.style.opacity = "0"; }); sync(); }
      else { stop(); still(); }
    });
  }

  applyMotion();
})();
