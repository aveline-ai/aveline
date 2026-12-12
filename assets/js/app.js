// The client's one bundle: the Elm app (assets/src/Main.elm, one
// Browser.application that owns every URL), the tooltips (tips.js), and a
// workspace's live half (its socket, its viewer, its
// charts; assets/js/workspace/, docs/client.md). Vendor code is imported
// here, never linked: Phoenix's socket client from the Hex package in deps/.

import { Socket } from "phoenix";
import { Elm } from "../src/Main.elm";
import { installWorkspace } from "./workspace/workspace.js";
import "./tips.js";

const SIDEBAR_KEY = "aveline:sidebar";
const meta = (name) => document.querySelector(`meta[name='${name}']`)?.getAttribute("content") || null;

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
    // Only on the page a mailed link opens: what the server read off it.
    login: meta("login"),
    // The sidebar collapsed or not, as this browser remembers it.
    sidebarCollapsed: (() => {
      try {
        return localStorage.getItem(SIDEBAR_KEY) === "collapsed";
      } catch (_) {
        return false;
      }
    })(),
  },
});

// The sidebar's collapse (`Ui.Chrome`): kept in this browser only.
app.ports.storeSidebar?.subscribe((collapsed) => {
  try {
    localStorage.setItem(SIDEBAR_KEY, collapsed ? "collapsed" : "open");
  } catch (_) {}
});

// A workspace's page and its bell (`Workspace.Page`, `Workspace.Bell`'s
// ports; docs/client.md): one socket at /socket, opened only while a
// workspace's page or bell wants it, with the session's CSRF token as its
// connect param; the workspace's topics (`w:<workspace id>`) come with
// every join, and another workspace's leave the old one's channels first.
// Also the `<av-zoom>` image viewer and the `<av-chart>` element, whose
// ECharts is a static file (/vendor/echarts.esm.min.js) imported only
// while a chart is on screen.
installWorkspace(app, meta("csrf-token") || "", { Socket });
