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

let echartsUrl = "/av-assets/echarts.esm.min.js";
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

// A token's colour as the canvas can take it: a host's tokens may be
// `light-dark(...)` or `var(...)`, which only the page resolves, so each is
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

export const chartOption = (spec, css) => {
  const token = (_css, name, fallback) => css.token(name, fallback);
  const xi = spec.columns.indexOf(spec.x);
  const xs = spec.rows.map((r) => r[xi]);
  const time = temporal(xs);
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
    grid: { left: 8, right: 12, top: series.length > 1 ? 32 : 16, bottom: 8, containLabel: true },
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
      axisLabel: { color: muted, fontSize: 11 },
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
      this._observer.observe(this);
    }
    this._theme = new MutationObserver(() => this.draw());
    this._theme.observe(document.documentElement, { attributes: true, attributeFilter: ["data-theme", "class"] });
    this._resize = () => this._chart && this._chart.resize();
    window.addEventListener("resize", this._resize);
    this.draw();
  }

  attributeChangedCallback() {
    if (this.isConnected) this.draw();
  }

  disconnectedCallback() {
    if (this._observer) this._observer.disconnect();
    if (this._theme) this._theme.disconnect();
    window.removeEventListener("resize", this._resize);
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
      const option = chartOption(spec, css);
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
