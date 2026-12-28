const VERTO_REPORTING_LAG_MS = 3 * 60 * 60 * 1000;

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
        .flow svg { display: block; width: 100%; height: auto; }
        .flow text { fill: var(--primary-text-color); font-size: 13px; }
        .flow .node-volume { fill: var(--secondary-text-color); font-size: 12px; }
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
          <div class="flow-diagram" hidden>
            <svg viewBox="0 0 350 166" role="img"></svg>
          </div>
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
      this.#showUsage([cold, hot, total], "", washingMachine, provisional);
    } catch {
      if (request === this.#request) {
        this.#showUsage([], "Could not load water usage for the selected dates.");
      }
    }
  }

  #showUsage(values, error = "", washingMachine = null, provisional = false) {
    const format = new Intl.NumberFormat(this.#hass.locale?.language);
    const litres = (value) => Number.isFinite(value) ? `${format.format(value)} L` : "—";
    this.shadowRoot.querySelectorAll(".volume").forEach((field, index) => {
      field.textContent = litres(values[index]);
    });
    const message = this.shadowRoot.querySelector(".message");
    message.textContent = error;
    message.hidden = !error;
    this.#showFlow(values, washingMachine, litres, Boolean(error), provisional);
  }

  #showFlow([cold, hot, total], washingMachine, litres, failed, provisional) {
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

    const plotHeight = 88;
    const top = 33;
    const gap = 32;
    const barWidth = 9;
    const node = (label, value, color, x, y) => ({
      label, value, color, x, y, height: value / total * plotHeight,
    });
    const source = node("Total water", total, "currentColor", 12, top + gap / 2);
    const coldNode = node("Cold water", cold, this.#config.meters[0].color, showWasher ? 120 : 228, top);
    const hotNode = node("Hot water", hot, this.#config.meters[1].color, coldNode.x, top + coldNode.height + gap);
    const nodes = [source, coldNode, hotNode];
    const links = [[source, coldNode, 0], [source, hotNode, coldNode.height]];
    if (showWasher) {
      const washer = node("Washing machine", washingMachine, coldNode.color, 229, top);
      const other = node("Other cold water", cold - washingMachine, coldNode.color, 229, top + washer.height + gap);
      nodes.push(washer, other);
      links.push([coldNode, washer, 0], [coldNode, other, washer.height]);
    }

    const svg = diagram.querySelector("svg");
    svg.replaceChildren();
    svg.setAttribute("aria-label", nodes.map(({ label, value }) => `${label}: ${litres(value)}`).join(". "));
    for (const [from, to, offset] of links) {
      if (to.height === 0) continue;
      const startX = from.x + barWidth;
      const startY = from.y + offset;
      const endX = to.x;
      const endY = to.y;
      const middleX = (startX + endX) / 2;
      svg.append(svgElement("path", {
        fill: to.color,
        "fill-opacity": 0.32,
        d: `M ${startX} ${startY} C ${middleX} ${startY}, ${middleX} ${endY}, ${endX} ${endY}
            v ${to.height} C ${middleX} ${endY + to.height}, ${middleX} ${startY + to.height},
            ${startX} ${startY + to.height} Z`,
      }));
    }
    for (const { label, value, color, x, y, height } of nodes) {
      svg.append(
        svgElement("rect", { x, y, width: barWidth, height, rx: 2, fill: color }),
        svgElement("text", { x, y: y - 18 }, label),
        svgElement("text", { x, y: y - 4, class: "node-volume" }, litres(value)),
      );
    }
    diagram.hidden = false;
  }
}

function svgElement(tag, attributes, text = "") {
  const element = document.createElementNS("http://www.w3.org/2000/svg", tag);
  for (const [name, value] of Object.entries(attributes)) element.setAttribute(name, value);
  element.textContent = text;
  return element;
}

customElements.define("verto-water-summary", VertoWaterSummary);
