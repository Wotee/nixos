const VERTO_REPORTING_LAG_MS = 3 * 60 * 60 * 1000;
const WATER_VOLUME_FORMAT = new Intl.NumberFormat("fi-FI");
const SANKEY_VOLUME_FORMAT = new Intl.NumberFormat("fi-FI", {
  minimumFractionDigits: 1,
  maximumFractionDigits: 1,
});

class VertoWaterSummary extends HTMLElement {
  #hass;
  #config;
  #unsubscribe;
  #retry;
  #request = 0;

  constructor() {
    super();
    this.attachShadow({ mode: "open" }).innerHTML = `
      <style>
        .equation {
          display: grid;
          grid-template-columns: minmax(0, 1fr) auto minmax(0, 1fr) auto minmax(0, 1fr);
          align-items: end;
          gap: 8px;
          padding: 16px;
          text-align: center;
          color: var(--primary-text-color);
        }
        .label, .volume { display: block; }
        .volume, .operator { font-size: 1.25rem; font-weight: 600; }
        .volume { margin-top: 4px; overflow-wrap: anywhere; }
        .message { margin: 0 16px 12px; color: var(--secondary-text-color); }
        .flow { margin: 0; padding: 0 16px 12px; color: var(--primary-text-color); }
        .flow figcaption { margin-bottom: 8px; font-weight: 600; }
        ha-sankey-chart { height: 240px; }
        .flow-note { margin: 4px 0 0; color: var(--secondary-text-color); }
      </style>
      <ha-card>
        <div class="equation" role="status">
          <div class="term"><span class="label">Cold</span><strong class="volume">—</strong></div>
          <span class="operator">+</span>
          <div class="term"><span class="label">Hot</span><strong class="volume">—</strong></div>
          <span class="operator">=</span>
          <div class="term"><span class="label">Total</span><strong class="volume">—</strong></div>
        </div>
        <p class="message" hidden></p>
        <figure class="flow">
          <figcaption>Water use breakdown</figcaption>
          <div class="flow-diagram" hidden></div>
          <p class="flow-note" role="status">Waiting for water readings.</p>
        </figure>
      </ha-card>`;
  }

  setConfig(config) {
    if (!config.collection_key || config.meters?.length !== 2) {
      throw new Error("Set a date collection and two water meters.");
    }
    this.#disconnect();
    this.#config = config;
    const terms = this.shadowRoot.querySelectorAll(".term");
    config.meters.forEach((meter, index) => {
      terms[index].style.color = meter.color;
    });
    this.#subscribe();
  }

  set hass(hass) {
    if (this.#hass?.connection !== hass.connection) this.#disconnect();
    this.#hass = hass;
    this.#subscribe();
  }

  connectedCallback() {
    this.#subscribe();
  }

  disconnectedCallback() {
    this.#disconnect();
  }

  getCardSize() {
    return 5;
  }

  #subscribe(attempt = 0) {
    if (!this.isConnected || !this.#hass || !this.#config || this.#unsubscribe) return;

    // The native date selector initializes the shared collection when it renders.
    const collection = this.#hass.connection[`_${this.#config.collection_key}`];
    if (collection) {
      clearTimeout(this.#retry);
      this.#retry = undefined;
      this.#unsubscribe = collection.subscribe((period) => this.#updateUsage(period));
    } else if (this.#retry === undefined && attempt < 50) {
      this.#retry = setTimeout(() => {
        this.#retry = undefined;
        this.#subscribe(attempt + 1);
      }, 100);
    }
  }

  #disconnect() {
    clearTimeout(this.#retry);
    this.#retry = undefined;
    this.#unsubscribe?.();
    this.#unsubscribe = undefined;
    ++this.#request;
  }

  async #updateUsage({ start, end }) {
    const request = ++this.#request;
    this.#showUsage([]);
    if (!end) return;

    const endTime = new Date(end);
    // The date selector ends at 23:59:59.999. Recorder needs the next midnight.
    if (endTime.getMilliseconds() === 999) endTime.setMilliseconds(1000);

    try {
      const readUsage = (entity) => this.#hass.callWS({
        type: "recorder/statistic_during_period",
        statistic_id: entity,
        fixed_period: { start_time: start.toISOString(), end_time: endTime.toISOString() },
        types: ["change"],
        units: { volume: "L" },
      }).then(({ change }) => change);
      const [cold, hot, washingMachine] = await Promise.all([
        ...this.#config.meters.map(({ entity }) => readUsage(entity)),
        this.#config.washing_machine_entity
          ? readUsage(this.#config.washing_machine_entity).catch(() => null)
          : null,
      ]);
      if (request !== this.#request) return;

      const total = Number.isFinite(cold) && Number.isFinite(hot) ? cold + hot : null;
      const provisional = endTime.getTime() > Date.now() - VERTO_REPORTING_LAG_MS;
      await this.#showUsage([cold, hot, total], "", washingMachine, provisional);
    } catch {
      if (request === this.#request) {
        this.#showUsage([], "Could not load water usage for the selected dates.");
      }
    }
  }

  #showUsage(values, error = "", washingMachine = null, provisional = false) {
    this.shadowRoot.querySelectorAll(".volume").forEach((field, index) => {
      const value = values[index];
      field.textContent = Number.isFinite(value) ? `${WATER_VOLUME_FORMAT.format(value)} L` : "—";
    });
    const message = this.shadowRoot.querySelector(".message");
    message.textContent = error;
    message.hidden = !error;
    return this.#showFlow(values, washingMachine, Boolean(error), provisional);
  }

  async #showFlow([cold, hot, total], washingMachine, failed, provisional) {
    const diagram = this.shadowRoot.querySelector(".flow-diagram");
    const note = this.shadowRoot.querySelector(".flow-note");
    diagram.hidden = true;
    if (total === undefined) {
      note.textContent = "Waiting for water readings.";
      note.hidden = failed;
      return;
    }

    const meterReported = Number.isFinite(total) && cold >= 0 && hot >= 0;
    const washerReported = Number.isFinite(washingMachine) && washingMachine >= 0;
    const showWasher = meterReported && total > 0 && washerReported && washingMachine <= cold;
    const litres = (value) => `${SANKEY_VOLUME_FORMAT.format(value)} L`;
    const notes = [];
    if (provisional) {
      notes.push("Provisional: Verto totals can lag by about three hours.");
    }
    if (!meterReported) {
      notes.push("The breakdown needs valid hot and cold readings for the selected dates.");
    } else if (total === 0) {
      notes.push("Verto has recorded no water use for the selected dates.");
    }
    if (washerReported && !showWasher && washingMachine > 0) {
      notes.push(`Washing machine: ${litres(washingMachine)} recorded.`);
      if (Number.isFinite(cold) && washingMachine > cold) {
        notes.push("This exceeds the cold water Verto reported for these dates. The washer is shown separately.");
      }
    } else if (this.#config.washing_machine_entity && !washerReported) {
      notes.push("No washing machine reading is available for the selected dates.");
    }
    note.textContent = notes.join(" ");
    note.hidden = notes.length === 0;
    if (!meterReported || total === 0) return;

    const request = this.#request;
    try {
      await loadWaterSankeyChart();
    } catch {
      if (request === this.#request) {
        note.textContent = [...notes, "Could not load Home Assistant's Sankey chart."].join(" ");
        note.hidden = false;
      }
      return;
    }
    if (request !== this.#request) return;

    const neutral = getComputedStyle(diagram).getPropertyValue("--primary-text-color").trim() || "#727272";
    const [coldMeter, hotMeter] = this.#config.meters;
    const nodes = [
      { id: "total", label: "Total water", value: total, color: neutral, index: 0 },
      { id: "cold", label: "Cold water", value: cold, color: coldMeter.color, index: 1 },
      { id: "hot", label: "Hot water", value: hot, color: hotMeter.color, index: 1 },
    ];
    const links = [{ source: "total", target: "cold" }, { source: "total", target: "hot" }];
    if (showWasher) {
      nodes.push(
        { id: "washer", label: "Washing machine", value: washingMachine, color: coldMeter.color, index: 2 },
        { id: "other", label: "Other cold water", value: cold - washingMachine, color: coldMeter.color, index: 2 },
      );
      links.push({ source: "cold", target: "washer" }, { source: "cold", target: "other" });
    }

    const chart = diagram.querySelector("ha-sankey-chart") ?? document.createElement("ha-sankey-chart");
    chart.showValues = true;
    chart.valueFormatter = litres;
    chart.data = { nodes, links };
    chart.setAttribute("role", "img");
    chart.setAttribute("aria-label", nodes.map(({ label, value }) => `${label}: ${litres(value)}`).join(". "));
    if (!chart.isConnected) diagram.append(chart);
    diagram.hidden = false;
  }
}

async function loadWaterSankeyChart() {
  if (customElements.get("ha-sankey-chart")) return;

  // Loading the built-in water card registers the chart without changing Energy preferences.
  const { createCardElement } = await window.loadCardHelpers();
  createCardElement({ type: "water-sankey" });
  let timeout;
  try {
    await Promise.race([
      customElements.whenDefined("ha-sankey-chart"),
      new Promise((_, reject) => {
        timeout = setTimeout(() => reject(new Error("The Sankey chart did not load.")), 10_000);
      }),
    ]);
  } finally {
    clearTimeout(timeout);
  }
}

class VertoWaterStatisticsGraph extends HTMLElement {
  #config;
  #card;

  constructor() {
    super();
    const root = this.attachShadow({ mode: "open" });
    root.innerHTML = `<style>:host { display: block; }</style><div class="chart"></div>`;
    root.addEventListener("context-request", (event) => {
      if (event.context !== "hassInternationalization") return;
      event.stopPropagation();

      // Forward HA's locale updates with a number format for this chart only.
      const request = new Event("context-request", { bubbles: true, composed: true });
      Object.assign(request, {
        context: event.context,
        contextTarget: event.contextTarget,
        subscribe: event.subscribe,
        callback: (value, unsubscribe) => event.callback({
          ...value,
          locale: { ...value.locale, number_format: "space_comma" },
        }, unsubscribe),
      });
      this.dispatchEvent(request);
    });
  }

  setConfig(config) {
    this.#config = config;
    const container = this.shadowRoot.querySelector(".chart");
    window.loadCardHelpers().then(({ createCardElement }) => {
      if (this.#config !== config) return;
      this.#card = createCardElement({ ...config, type: "statistics-graph" });
      container.replaceChildren(this.#card);
    }).catch(() => {
      if (this.#config === config) container.textContent = "Could not load the daily water chart.";
    });
  }

  getCardSize() {
    return this.#card?.getCardSize?.() ?? 9;
  }
}

customElements.define("verto-water-summary", VertoWaterSummary);
customElements.define("verto-water-statistics-graph", VertoWaterStatisticsGraph);
