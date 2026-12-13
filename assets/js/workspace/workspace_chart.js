// Charts in docs (docs/client.md, "Charts"): the `<av-chart>` element
// Elm draws for each chart block. It says when it comes into view (the
// `workspaceseen` event: Elm then asks the server for the query's rows),
// and once Elm gives it a `spec` (the draw, the columns, the rows) it
// draws it with Apache ECharts, loaded on demand: the first chart that
// needs it imports the library's static file (`echartsUrl`), and a page
// with no chart on screen never fetches it.
//
// Nothing from the data is ever HTML: the tooltip renders as rich text
// on the canvas (`renderMode: "richText"`), and axes and legends are
// canvas text. Colours come from the page's tokens, light and dark, and
// the chart redraws when the theme changes.

let echartsUrl = "/vendor/echarts.esm.min.js";
let loading = null;

const loadECharts = () => {
  if (!loading) loading = import(/* @vite-ignore */ echartsUrl);
  return loading;
};

const temporal = (values) => {
  const present = values.filter((v) => v !== null && v !== undefined);
  return present.length > 0 && present.every((v) => typeof v === "string" && /^\d{4}-\d{2}-\d{2}([ T]\d{2}:\d{2})?/.test(v));
};

// A cell as a number: numbers as they are, numeric text (a decimal, a
// big integer) parsed; anything else is no value.
const num = (v) => {
  if (typeof v === "number") return v;
  if (typeof v === "string" && v.trim() !== "" && !isNaN(Number(v))) return Number(v);
  return null;
};

// A token's colour as the canvas can take it: a token may be a
// `var(...)`, which only the page resolves, so each is
// read back through a probe's computed colour (always rgb).
const colours = (host) => {
  const probe = document.createElement("span");
  probe.style.display = "none";
  host.appendChild(probe);
  const read = (name, fallback) => {
    probe.style.color = fallback;
    probe.style.color = `var(${name}, ${fallback})`;
    return getComputedStyle(probe).color || fallback;
  };
  const token = (name, fallback) => read(name, fallback);
  return { token, done: () => probe.remove() };
};

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const pad = (n) => String(n).padStart(2, "0");

// A time axis's label, as ECharts would write it (a year, a month's name
// in bold, a day, a time), except a day so close to a month's first that
// the two would touch ("29Oct"): that one is left out. `pxPerMs` is the
// axis's scale now (the box's width over the data's span), read at each
// layout, so a resize decides again.
export const timeLabel = (value, pxPerMs) => {
  const d = new Date(value);
  if (d.getHours() || d.getMinutes()) return `${pad(d.getHours())}:${pad(d.getMinutes())}`;
  if (d.getDate() === 1) return d.getMonth() === 0 ? `{b|${d.getFullYear()}}` : `{b|${MONTHS[d.getMonth()]}}`;
  const start = new Date(d.getFullYear(), d.getMonth(), 1).getTime();
  const next = new Date(d.getFullYear(), d.getMonth() + 1, 1).getTime();
  return Math.min(value - start, next - value) * pxPerMs < 30 ? "" : String(d.getDate());
};

// The legend's rows at a width: each entry its circle, gap and name (11px
// text, about 6px a character), wrapped as ECharts wraps them; the plot
// starts under them, so a phone's two rows never cover it.
export const legendTop = (names, width) => {
  let rows = 1;
  let used = 0;
  names.forEach((n) => {
    const w = 30 + 6 * n.length;
    if (used > 0 && used + w > width) {
      rows += 1;
      used = 0;
    }
    used += w;
  });
  return 10 + rows * 22;
};

export const chartOption = (spec, css, widthNow = () => 600) => {
  const token = (_css, name, fallback) => css.token(name, fallback);
  const xi = spec.columns.indexOf(spec.x);
  const xs = spec.rows.map((r) => r[xi]);
  const time = temporal(xs);
  const stamps = time ? xs.map((v) => Date.parse(v)).filter((v) => !isNaN(v)) : [];
  const span = stamps.length > 1 ? Math.max(...stamps) - Math.min(...stamps) : 0;
  // The plot's width is the box's less its axes' labels (about 90px).
  const pxPerMs = () => (span > 0 ? Math.max(0, widthNow() - 90) / span : 0);
  const series = spec.draw === "combo" ? spec.series : [{ kind: spec.draw, column: spec.y, right: false }];
  const right = series.some((s) => s.right);
  const muted = token(css, "--fg-muted", "#6b7280");
  const line = token(css, "--av-line", "#d0d4da");
  const palette = ["--av-tag-blue", "--av-tag-amber", "--av-tag-violet", "--av-tag-green"].map((n, i) =>
    token(css, n, ["#2a56c2", "#d9a100", "#b79cff", "#1f7a45"][i])
  );
  const yAxis = {
    type: "value",
    axisLabel: { color: muted, fontSize: 11 },
    splitLine: { lineStyle: { color: line, type: "dashed" } },
  };
  return {
    animationDuration: 250,
    color: palette,
    textStyle: { fontFamily: "inherit" },
    grid: { left: 8, right: 12, top: series.length > 1 ? legendTop(series.map((s) => s.column), widthNow()) : 16, bottom: 8, containLabel: true },
    tooltip: {
      trigger: "axis",
      renderMode: "richText",
      backgroundColor: token(css, "--surface-raised", "#ffffff"),
      borderColor: line,
      textStyle: { color: token(css, "--fg", "#1f2430"), fontSize: 12 },
    },
    legend: series.length > 1 ? { top: 0, right: 0, icon: "circle", textStyle: { color: muted, fontSize: 11 } } : undefined,
    xAxis: {
      type: time ? "time" : "category",
      data: time ? undefined : xs.map((v) => (v === null ? "" : String(v))),
      axisLine: { lineStyle: { color: line } },
      axisTick: { show: false },
      // Ticks thin out to fit the width: a label that would overlap its
      // neighbour is not drawn (a time axis's dates, "22 29 Oct 8"), and a
      // category axis skips labels the same way (ECharts' own `auto`).
      axisLabel: {
        color: muted,
        fontSize: 11,
        hideOverlap: true,
        interval: "auto",
        formatter: time ? (value) => timeLabel(value, pxPerMs()) : undefined,
        rich: { b: { color: muted, fontSize: 11, fontWeight: "bold" } },
      },
    },
    yAxis: right ? [yAxis, { ...yAxis, splitLine: { show: false } }] : [yAxis],
    series: series.map((s) => {
      const yi = spec.columns.indexOf(s.column);
      const data = spec.rows.map((r) => (time ? [r[xi], num(r[yi])] : num(r[yi])));
      const base = { name: s.column, data, yAxisIndex: s.right ? 1 : 0 };
      return s.kind === "line"
        ? { ...base, type: "line", showSymbol: data.length < 30, symbolSize: 6, lineStyle: { width: 2 }, areaStyle: series.length === 1 ? { opacity: 0.08 } : undefined }
        : { ...base, type: "bar", barMaxWidth: 42, itemStyle: { borderRadius: [3, 3, 0, 0] } };
    }),
  };
};

class WorkspaceChart extends HTMLElement {
  static get observedAttributes() {
    return ["spec"];
  }

  connectedCallback() {
    if (!this._seen) {
      this._observer = new IntersectionObserver((entries) => {
        if (entries.some((e) => e.isIntersecting)) {
          this._seen = true;
          this._observer.disconnect();
          this.dispatchEvent(new CustomEvent("workspaceseen"));
        }
      }, { rootMargin: "200px" });
      // The whole figure is watched, not this box alone: while it waits
      // this box has no height, and a thread scrolled past its top (a
      // phone held sideways) would never see it.
      this._observer.observe(this.closest(".av-chart") || this);
    }
    this._theme = new MutationObserver(() => this.draw());
    this._theme.observe(document.documentElement, { attributes: true, attributeFilter: ["class"] });
    // Redrawn to its box whenever the box changes (the window, a pane, the
    // phone turned), at once and without animation: nothing wobbles.
    this._resize = new ResizeObserver(() => {
      if (!this._chart) return;
      this._chart.resize({ animation: { duration: 0 } });
      const top = this._legendTop && this._legendTop();
      if (top && top !== this._top) {
        this._top = top;
        this._chart.setOption({ grid: { top } }, { lazyUpdate: false });
      }
    });
    this._resize.observe(this);
    this.draw();
  }

  attributeChangedCallback() {
    if (this.isConnected) this.draw();
  }

  disconnectedCallback() {
    if (this._observer) this._observer.disconnect();
    if (this._theme) this._theme.disconnect();
    if (this._resize) this._resize.disconnect();
    if (this._chart) {
      this._chart.dispose();
      this._chart = null;
    }
  }

  draw() {
    let spec;
    try {
      spec = JSON.parse(this.getAttribute("spec") || "null");
    } catch (_) {
      return;
    }
    if (!spec || spec.draw === "table") return;
    loadECharts().then((echarts) => {
      if (!this.isConnected) return;
      if (!this._chart) this._chart = echarts.init(this);
      const css = colours(this);
      const option = chartOption(spec, css, () => this.clientWidth);
      const names = spec.draw === "combo" ? spec.series.map((s) => s.column) : [];
      this._legendTop = names.length > 1 ? () => legendTop(names, this.clientWidth) : null;
      this._top = option.grid.top;
      css.done();
      this._chart.setOption(option, { notMerge: true });
    });
  }
}

// installWorkspaceCharts({ echartsUrl }): define the element (once); the
// URL the host serves the library's priv/static/echarts.esm.min.js at.
export const installWorkspaceCharts = (opts = {}) => {
  if (opts.echartsUrl) echartsUrl = opts.echartsUrl;
  if (!customElements.get("av-chart")) customElements.define("av-chart", WorkspaceChart);
};
