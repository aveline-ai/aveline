// `<av-local-time zone="Europe/Lisbon">`: the line of `local_time.js`, whole
// as it is drawn and right for as long as it stands (it turns with the
// minute). A zone this browser does not know: nothing, and no room taken.
import { localTime, untilNext } from "./local_time.js";

class LocalTime extends HTMLElement {
  static observedAttributes = ["zone"];

  connectedCallback() {
    this.tick();
  }

  disconnectedCallback() {
    clearTimeout(this.timer);
  }

  attributeChangedCallback() {
    if (this.isConnected) this.tick();
  }

  tick() {
    clearTimeout(this.timer);
    const words = localTime(this.getAttribute("zone"), Date.now()) || "";
    if (this.textContent !== words) this.textContent = words;
    this.timer = setTimeout(() => this.tick(), untilNext(Date.now()) + 20);
  }
}

if (!customElements.get("av-local-time")) customElements.define("av-local-time", LocalTime);

// The zone this browser is in by its own clock, "" where it will not say.
export const zoneHere = () => {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || "";
  } catch (_) {
    return "";
  }
};
