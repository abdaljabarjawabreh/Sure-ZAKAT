import { Controller } from "@hotwired/stimulus";

// A step-by-step tour of the Zakat page. Elements to explain carry
// data-tour-step with data-tour-title and data-tour-body; the first step is a
// welcome with no element. The tour is non-modal so the highlighted element
// stays visible. Only an explicit request starts the tour.
export default class extends Controller {
  static targets = [
    "panel",
    "trigger",
    "counter",
    "title",
    "body",
    "back",
    "next",
    "done",
  ];
  static values = {
    highlight: String,
    counter: String,
    welcomeTitle: String,
    welcomeBody: String,
    firstVisit: Boolean,
    seenUrl: String,
  };

  disconnect() {
    this.stop();
  }

  start() {
    if (this.keydown) {
      this.stop();
      return;
    }
    if (this.firstVisitValue) {
      this.firstVisitValue = false;
      this.markSeen();
    }

    // The elements live on the Overview tab.
    this.element.querySelector('[role="tab"][data-id="overview"]')?.click();

    this.steps = [
      {
        title: this.welcomeTitleValue,
        body: this.welcomeBodyValue,
        selector: null,
      },
      ...Array.from(this.element.querySelectorAll("[data-tour-step]")).map(
        (el) => ({
          title: el.dataset.tourTitle,
          body: el.dataset.tourBody,
          selector: `[data-tour-step="${el.dataset.tourStep}"]`,
        }),
      ),
    ];
    this.index = 0;
    this.panelTarget.classList.remove("hidden");
    this.triggerTarget.setAttribute("aria-expanded", "true");
    this.panelTarget.focus({ preventScroll: true });
    this.keydown = (event) => {
      if (event.key === "Escape") this.stop();
    };
    document.addEventListener("keydown", this.keydown);
    // The figures refresh on their own and replace their markup, which drops the highlight.
    this.observer = new MutationObserver(() => this.highlight());
    this.observer.observe(this.element, { childList: true, subtree: true });
    this.show();
  }

  async markSeen() {
    const csrfToken = document.querySelector('meta[name="csrf-token"]');

    try {
      const response = await fetch(this.seenUrlValue, {
        method: "POST",
        headers: csrfToken ? { "X-CSRF-Token": csrfToken.content } : {},
      });
      if (!response.ok)
        console.error(
          "[Zakat tour] Failed to record the tour as seen:",
          response.status,
        );
    } catch (error) {
      console.error("[Zakat tour] Failed to record the tour as seen:", error);
    }
  }

  stop() {
    this.clearHighlight();
    this.observer?.disconnect();
    if (this.keydown) document.removeEventListener("keydown", this.keydown);
    if (this.hasTriggerTarget) {
      this.triggerTarget.setAttribute("aria-expanded", "false");
      if (this.keydown && this.element.isConnected) this.triggerTarget.focus();
    }
    this.keydown = null;
    if (this.hasPanelTarget) this.panelTarget.classList.add("hidden");
  }

  next() {
    if (this.index < this.steps.length - 1) {
      this.index += 1;
      this.show();
    }
  }

  back() {
    if (this.index > 0) {
      this.index -= 1;
      this.show();
    }
  }

  show() {
    const step = this.steps[this.index];
    this.counterTarget.textContent = this.counterValue
      .replace("%{current}", this.index + 1)
      .replace("%{total}", this.steps.length);
    this.titleTarget.textContent = step.title;
    this.bodyTarget.textContent = step.body;

    const last = this.index === this.steps.length - 1;
    this.backTarget.classList.toggle("hidden", this.index === 0);
    this.nextTarget.classList.toggle("hidden", last);
    this.doneTarget.classList.toggle("hidden", !last);

    this.highlight(true);
  }

  highlight(scroll = false) {
    this.clearHighlight();
    const selector = this.steps?.[this.index]?.selector;
    const el = selector && this.element.querySelector(selector);
    if (!el) return;

    this.highlighted = el;
    el.classList.add(...this.highlightValue.split(" "));
    if (scroll) {
      const calm = window.matchMedia(
        "(prefers-reduced-motion: reduce)",
      ).matches;
      el.scrollIntoView({
        block: "center",
        behavior: calm ? "auto" : "smooth",
      });
    }
  }

  clearHighlight() {
    if (this.highlighted)
      this.highlighted.classList.remove(...this.highlightValue.split(" "));
    this.highlighted = null;
    this.element.querySelectorAll("[data-tour-step]").forEach((el) => {
      el.classList.remove(...this.highlightValue.split(" "));
    });
  }
}
