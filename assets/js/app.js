// The client's one bundle: the Elm app (assets/src/Main.elm, one
// Browser.application that owns every URL), the tooltips (tips.js), and a
// workspace's live half (its socket, its viewer, its
// charts; assets/js/workspace/, docs/client.md). Vendor code is imported
// here, never linked: Phoenix's socket client from the Hex package in deps/.

import { Socket } from "phoenix";
import { Elm } from "../src/Main.elm";
import { installWorkspace } from "./workspace/workspace.js";
import { installPhoto } from "./photo/photo.js";
import { zoneHere } from "./person/clock.js";
import "./tips.js";

const meta = (name) => document.querySelector(`meta[name='${name}']`)?.getAttribute("content") || null;

const zoneNow = () => ({ zone: zoneHere(), at: Date.now() });

const openedKey = (key) => typeof key === "string" && /^av-opened-[A-Za-z0-9-]{1,64}$/.test(key);

const app = Elm.Main.init({
  flags: {
    csrf: meta("csrf-token") || "",
    // Who is reading, as the server saw it ({signed_in, id, username,
    // photo, workspaces}; never the email). Null if absent or unreadable.
    me: (() => {
      try {
        const parsed = JSON.parse(meta("me") || "null");
        return parsed && typeof parsed === "object" && !Array.isArray(parsed) ? parsed : null;
      } catch (_) {
        return null;
      }
    })(),
    // Only on the page a mailed link opens: what the server read off it.
    login: meta("login"),
    // Only on a valid invite link's page: the workspace's name and the
    // reader's role there ({workspace: {name}, role}).
    invite: (() => {
      try {
        const parsed = JSON.parse(meta("invite") || "null");
        return parsed && typeof parsed === "object" && !Array.isArray(parsed) ? parsed : null;
      } catch (_) {
        return null;
      }
    })(),
    // The window's width: a workspace draws its top bar from 1024px, the
    // phone's slim bar and drawer under it (Elm follows resizes itself).
    width: window.innerWidth,
    // A few random characters, made once for this load of the page: what
    // tells this tab's messages (their `client_ref`) from another tab's.
    tab: (() => {
      try {
        return [...crypto.getRandomValues(new Uint8Array(6))].map((b) => b.toString(16).padStart(2, "0")).join("");
      } catch (_) {
        return Math.random().toString(16).slice(2, 14);
      }
    })(),
    // A tab opened behind another asks for nothing it does not need yet.
    hidden: document.visibilityState === "hidden",
    // The time zone this browser is in, and when it was asked.
    ...zoneNow(),
    // The workspaces opened on this device, by the person who opened
    // them (`Recents`): Elm reads the list of whoever is signed in.
    opened: (() => {
      try {
        return Object.keys(localStorage)
          .filter(openedKey)
          .map((key) => ({ key, value: String(localStorage.getItem(key) || "").slice(0, 4000) }));
      } catch (_) {
        return [];
      }
    })(),
  },
});

// People's photos (`Ui.Person`) and the reader's own, framed and sent
// (`Photo`'s ports).
installPhoto(app);

// Logged out (`Device.forget`): what the browser kept for the person
// outside the session (their recent searches, the workspaces they
// opened here, the words left unsent in a thread's composer, a doc's draft) goes, so the next person
// to sign in here does not see it.
app.ports.deviceForget?.subscribe(() => {
  try {
    Object.keys(localStorage)
      .filter((k) => k.startsWith("av-searches-") || k.startsWith("av-opened-") || k.startsWith("av-draft-") || k.startsWith("av-docdraft-") || k.startsWith("av-unsent-"))
      .forEach((k) => localStorage.removeItem(k));
  } catch (_) {}
});

// The workspaces a person opened on this device (`Device.keep`): one
// short list a person, under their own key.
app.ports.deviceKeep?.subscribe(({ key, value }) => {
  if (!openedKey(key) || typeof value !== "string" || value.length > 4000) return;
  try {
    localStorage.setItem(key, value);
  } catch (_) {}
});

// Looked at again, perhaps from another time zone, or after another device
// said its own (`Zone`).
document.addEventListener("visibilitychange", () => {
  if (document.visibilityState === "visible") app.ports.zoneSeen?.send(zoneNow());
});

// A workspace's logo that fails to load (`Ui.Logo`: an <img> naming its
// fallback) shows Aveline's mark instead, once. Image errors do not
// bubble, so this listens in the capture phase.
document.addEventListener(
  "error",
  (event) => {
    const img = event.target;
    if (!(img instanceof HTMLImageElement) || !img.dataset.fallback) return;
    if (img.getAttribute("src") === img.dataset.fallback) return;
    img.src = img.dataset.fallback;
  },
  true,
);

// A workspace's page and its bell (`Workspace.Page`, `Workspace.Bell`'s
// ports; docs/client.md): one socket at /socket, opened only while a
// workspace's page or bell wants it, with the session's CSRF token as its
// connect param; the workspace's topics (`w:<workspace id>`) come with
// every join, and another workspace's leave the old one's channels first.
// Also the `<av-zoom>` image viewer and the `<av-chart>` element, whose
// ECharts is a static file (/vendor/echarts.esm.min.js) imported only
// while a chart is on screen.
installWorkspace(app, meta("csrf-token") || "", { Socket });
