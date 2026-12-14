// TEMPORARY: a viewport readout for the phone's keyboard, off by default.
//
// The keyboard's fit (workspace.js, "The visual viewport") cannot be tried
// on this project's machines: there is no iOS simulator, and what Safari
// reports for the visual viewport, innerHeight and the dvh units with its
// keyboard up differs by iOS version. So when the fit is wrong on a phone,
// its owner opens the page with `?vv=1`, and a screenshot carries every
// number the fit reads. `?vv=0` turns it off; the choice is kept for the
// tab (sessionStorage), so moving around the app keeps it.
//
//
// A second switch, as temporary, lets one deploy be compared with itself
// on that phone: `?kb=native` turns the whole keyboard fit off for the tab
// (no `--av-vh`, no pinned frame, no put-back: the page stays 100dvh and
// the browser does what it does to keep the focused field in view);
// `?kb=pin`, or nothing, is the fit. The readout says which is in force.
//
// To remove: this file, its imports and calls in app.js and workspace.js
// (`keyboardMode`), the `.av-vv-*` rules at the end of 03-shell.css, and
// test-chat's readout walk. It reads the page and writes nothing but its
// own box and its two sessionStorage keys: no network.

const KEY = "av-vv";
const MODE_KEY = "av-kb";

// "native" or "pin" (the default), read once at load.
export const keyboardMode = () => {
  try {
    const asked = new URLSearchParams(window.location.search).get("kb");
    if (asked === "native") window.sessionStorage.setItem(MODE_KEY, "native");
    if (asked === "pin") window.sessionStorage.removeItem(MODE_KEY);
    return window.sessionStorage.getItem(MODE_KEY) === "native" ? "native" : "pin";
  } catch (_) {
    return "pin";
  }
};

const wanted = () => {
  try {
    const asked = new URLSearchParams(window.location.search).get("vv");
    if (asked === "1") window.sessionStorage.setItem(KEY, "1");
    if (asked === "0") window.sessionStorage.removeItem(KEY);
    return window.sessionStorage.getItem(KEY) === "1";
  } catch (_) {
    return false;
  }
};

const n = (v) => (typeof v === "number" && Number.isFinite(v) ? String(Math.round(v * 100) / 100) : "-");

const rect = (selector) => {
  const el = document.querySelector(selector);
  if (!el) return "none";
  const r = el.getBoundingClientRect();
  return `${n(r.top)}..${n(r.bottom)}`;
};

// The browser's own token (Chrome on an iPhone is CriOS, Firefox FxiOS,
// Safari Version/.. Safari/..) and the iOS version.
const browser = () => {
  const ua = navigator.userAgent;
  const os = /OS (\d+(?:_\d+)*) like Mac OS X/.exec(ua);
  const tokens = ua.match(/(?:CriOS|FxiOS|EdgiOS|OPiOS|Chrome|Firefox|Version|Safari)\/[\d.]+/g) || [];
  return `ios ${os ? os[1].replace(/_/g, ".") : "-"} ${tokens.join(" ") || "-"}`;
};

export const installViewportReadout = () => {
  if (!wanted()) return;
  const mode = keyboardMode();
  const box = document.createElement("pre");
  box.id = "av-vv-readout";
  box.className = "av-vv-readout";
  box.setAttribute("aria-hidden", "true");
  // The probe: the px of the viewport units and of the safe-area insets.
  const probe = document.createElement("div");
  probe.className = "av-vv-probe";
  const units = ["dvh", "svh", "lvh", "top", "bottom"].map((unit) => {
    const el = document.createElement("div");
    el.className = `av-vv-probe-${unit}`;
    probe.append(el);
    return el;
  });
  const vv = window.visualViewport;
  const draw = () => {
    // Elm owns the body's children: put back if a render dropped them.
    if (!box.isConnected) document.body.append(probe, box);
    const root = document.documentElement;
    const [dvh, svh, lvh, top, bottom] = units.map((el) => el.getBoundingClientRect().height);
    const active = document.activeElement;
    box.style.top = `${(vv ? vv.offsetTop : 0) + 4}px`;
    box.style.left = `${(vv ? vv.offsetLeft : 0) + 4}px`;
    box.textContent = [
      `inner ${n(window.innerWidth)}x${n(window.innerHeight)} client ${n(root.clientHeight)}`,
      vv ? `vv ${n(vv.width)}x${n(vv.height)} off ${n(vv.offsetTop)} page ${n(vv.pageTop)} scale ${n(vv.scale)}` : "vv none",
      `scrollY ${n(window.scrollY)} dvh ${n(dvh)} svh ${n(svh)} lvh ${n(lvh)}`,
      `outer ${n(window.outerHeight)} screen ${n(window.screen.height)} safe ${n(top)}/${n(bottom)} touch ${navigator.maxTouchPoints}`,
      `kb ${mode} fit ${root.classList.contains("av-fit") ? "on" : "off"} vh ${root.style.getPropertyValue("--av-vh") || "-"} top ${root.style.getPropertyValue("--av-top") || "-"}`,
      `shell ${rect(".av-shell")} chat ${rect(".av-chat")}`,
      `foot ${rect("#av-foot")} at ${active ? active.tagName.toLowerCase() : "-"}${active && active.id ? `#${active.id}` : ""}`,
      browser(),
    ].join("\n");
  };
  if (vv) {
    vv.addEventListener("resize", draw);
    vv.addEventListener("scroll", draw);
  }
  window.addEventListener("resize", draw);
  window.addEventListener("scroll", draw, { passive: true });
  document.addEventListener("focusin", draw);
  document.addEventListener("focusout", draw);
  window.setInterval(draw, 500);
  draw();
};
