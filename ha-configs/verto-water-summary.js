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
    return 2;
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
      const results = await Promise.all(this.#config.meters.map(({ entity }) =>
        this.#hass.callWS({
          type: "recorder/statistic_during_period",
          statistic_id: entity,
          fixed_period: { start_time: start.toISOString(), end_time: endTime.toISOString() },
          types: ["change"],
          units: { volume: "L" },
        }),
      ));
      if (request !== this.#request) return;

      const [cold, hot] = results.map(({ change }) => change);
      const total = Number.isFinite(cold) && Number.isFinite(hot) ? cold + hot : null;
      this.#showUsage([cold, hot, total]);
    } catch {
      if (request === this.#request) {
        this.#showUsage([], "Could not load water usage for the selected dates.");
      }
    }
  }

  #showUsage(values, error = "") {
    const format = new Intl.NumberFormat(this.#hass.locale?.language);
    this.shadowRoot.querySelectorAll(".volume").forEach((field, index) => {
      const value = values[index];
      field.textContent = Number.isFinite(value) ? `${format.format(value)} L` : "—";
    });
    const message = this.shadowRoot.querySelector(".message");
    message.textContent = error;
    message.hidden = !error;
  }
}

customElements.define("verto-water-summary", VertoWaterSummary);
