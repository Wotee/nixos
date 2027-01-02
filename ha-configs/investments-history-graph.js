const TOTAL_STATISTIC = "investments:total";
const DAY_MS = 24 * 60 * 60 * 1000;

function sumRecordedBalances(statistics, [mandatum, ...accounts]) {
  const accountBalances = accounts.map((entity) => new Map(
    (statistics[entity] ?? []).map(({ start, state }) => [start, state]),
  ));

  return (statistics[mandatum] ?? []).flatMap(({ start, end, state }) => {
    const balances = [state, ...accountBalances.map((account) => account.get(start))];
    if (!balances.every(Number.isFinite)) return [];

    const total = balances.reduce((sum, balance) => sum + balance, 0);
    return [{ start, end, state: Math.round(total * 100) / 100 }];
  });
}

async function loadStatisticsChart(entity) {
  if (customElements.get("statistics-chart")) return;

  // Loading the native card registers its chart component.
  const { createCardElement } = await window.loadCardHelpers();
  createCardElement({ type: "statistics-graph", entities: [entity] });
  let timeout;
  try {
    await Promise.race([
      customElements.whenDefined("statistics-chart"),
      new Promise((_, reject) => {
        timeout = setTimeout(() => reject(new Error("The statistics chart did not load.")), 10_000);
      }),
    ]);
  } finally {
    clearTimeout(timeout);
  }
}

class InvestmentsHistoryGraph extends HTMLElement {
  #config;
  #hass;
  #chart;
  #accounts = [];
  #accountKey;
  #timer;
  #request = 0;

  constructor() {
    super();
    this.attachShadow({ mode: "open" }).innerHTML = `
      <style>
        :host { display: block; }
        .content { padding: 0 16px 16px; }
        p { color: var(--secondary-text-color); }
      </style>
      <ha-card>
        <div class="content">
          <p role="status" hidden></p>
          <div class="chart"></div>
        </div>
      </ha-card>`;
  }

  setConfig(config) {
    this.#config = config;
    this.shadowRoot.querySelector("ha-card").setAttribute("header", config.title);
    this.#accountKey = undefined;
    this.#updateAccounts();
  }

  set hass(hass) {
    this.#hass = hass;
    this.#updateAccounts();
  }

  connectedCallback() {
    this.#updateAccounts();
    this.#timer = setInterval(() => this.#refresh(), 5 * 60 * 1000);
  }

  disconnectedCallback() {
    clearInterval(this.#timer);
    this.#accountKey = undefined;
    ++this.#request;
  }

  getCardSize() {
    return 4;
  }

  #updateAccounts() {
    if (!this.isConnected || !this.#config || !this.#hass) return;
    // Enable Banking can use account identifiers in entity IDs. Discover them in HA.
    const accounts = Object.values(this.#hass.states ?? {})
      .filter(({ entity_id, attributes }) => entity_id.startsWith("sensor.") &&
        attributes.aspsp === "Nordea" && ["EUR", "€"].includes(attributes.unit_of_measurement))
      .map(({ entity_id }) => entity_id)
      .sort();
    const accountKey = accounts.join(",");
    if (accountKey === this.#accountKey) return;

    this.#accountKey = accountKey;
    this.#accounts = accounts;
    ++this.#request;
    this.#chart?.remove();
    this.#chart = undefined;
    this.#showMessage(accounts.length ? "Loading balance history…" : "Waiting for a Nordea balance.");
    this.#refresh();
  }

  async #refresh() {
    if (!this.#accounts.length) return;

    const request = ++this.#request;
    const ids = [this.#config.mandatum_entity, ...this.#accounts];
    const end = new Date();
    const start = new Date(end.getTime() - this.#config.days_to_show * DAY_MS);
    try {
      const [statistics] = await Promise.all([
        this.#hass.callWS({
          type: "recorder/statistics_during_period",
          start_time: start.toISOString(),
          end_time: end.toISOString(),
          statistic_ids: ids,
          period: "hour",
          types: ["state"],
        }),
        loadStatisticsChart(ids[0]),
      ]);
      if (request !== this.#request) return;

      const totals = sumRecordedBalances(statistics, ids);
      if (!totals.length) {
        this.#chart?.remove();
        this.#chart = undefined;
        this.#showMessage("No recorded hours have both Nordea and Mandatum balances yet.");
        return;
      }

      if (!this.#chart) {
        this.#chart = document.createElement("statistics-chart");
        this.#chart.period = "hour";
        this.#chart.statTypes = ["state"];
        this.#chart.unit = "EUR";
        this.#chart.names = { [TOTAL_STATISTIC]: "Total balance" };
        this.#chart.metadata = { [TOTAL_STATISTIC]: { statistics_unit_of_measurement: "EUR" } };
        this.#chart.clickForMoreInfo = false;
        this.shadowRoot.querySelector(".chart").append(this.#chart);
      }
      this.#chart.startTime = start;
      this.#chart.endTime = end;
      this.#chart.statisticsData = { [TOTAL_STATISTIC]: totals };
      this.#showMessage("");
    } catch {
      if (request === this.#request) this.#showMessage("Could not load balance history.");
    }
  }

  #showMessage(message) {
    const status = this.shadowRoot.querySelector("[role=status]");
    status.textContent = message;
    status.hidden = !message;
  }
}

customElements.define("investments-history-graph", InvestmentsHistoryGraph);
