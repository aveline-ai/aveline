// The client's one bundle: the Elm app (assets/src/Main.elm, one
// Browser.application that owns every URL), the tooltips (tips.js), and
// the colour scheme. Vendor code is imported here, never linked.

import { Elm } from "../src/Main.elm";
import "./tips.js";

const meta = (name) => document.querySelector(`meta[name='${name}']`)?.getAttribute("content") || null;

// The colour scheme. The server paints the reader's choice on <html
// data-theme> from the `avl_scheme` cookie (light, dark or device), so the
// first frame is right; `device` is resolved by the sheet itself through
// prefers-color-scheme. A press in the bar (`Main.PickedScheme`) writes the
// cookie for the next first frame and flips the theme in one frame.
const scheme = (() => {
  let chosen = meta("scheme") || "light";
  const write = () => {
    try {
      document.cookie = `avl_scheme=${chosen}; path=/; max-age=31536000; samesite=lax`;
    } catch (_) {}
  };
  return {
    chosen: () => chosen,
    apply: (value) => {
      chosen = value === "dark" || value === "device" ? value : "light";
      write();
      const root = document.documentElement;
      // No transition runs while the theme changes: the new one lands in
      // one frame, and only colours change, so nothing moves.
      root.classList.add("is-scheme-flip");
      root.setAttribute("data-theme", chosen);
      requestAnimationFrame(() => requestAnimationFrame(() => root.classList.remove("is-scheme-flip")));
    },
  };
})();

const app = Elm.Main.init({
  flags: {
    csrf: meta("csrf-token") || "",
    // Who is reading, as the server saw it ({signed_in, username,
    // workspaces}; never the email). Null if absent or unreadable.
    me: (() => {
      try {
        const parsed = JSON.parse(meta("me") || "null");
        return parsed && typeof parsed === "object" && !Array.isArray(parsed) ? parsed : null;
      } catch (_) {
        return null;
      }
    })(),
    scheme: scheme.chosen(),
    // Only on the page a mailed link opens: what the server read off it.
    login: meta("login"),
  },
});

app.ports.applyScheme?.subscribe((value) => scheme.apply(value));
