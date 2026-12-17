import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = ["source", "first", "matches"];

  connect() {
    this.refresh();
  }

  refresh(event) {
    // Changing the source or the first instalment invalidates the bank choices.
    if (
      this.hasMatchesTarget &&
      ["account_id", "amount", "date", "instalments"].some(
        (key) => event?.target.name === `zakat_payment[${key}]`,
      )
    ) {
      this.matchesTarget.disabled = true;
      this.matchesTarget.hidden = true;
    }

    const field = (key) =>
      this.element.elements.namedItem(`zakat_payment[${key}]`).value;
    const money =
      field("status") === "paid" && field("payment_method") === "money";
    this.sourceTarget.hidden = !money;
    this.sourceTarget.disabled = !money;
    if (!money) return;

    // Divide in minor units so the final instalment keeps the remainder.
    const precision = Number(this.element.dataset.precision);
    const amount = field("amount");
    const [whole, fraction = ""] = amount.split(".");
    const count = Number(field("instalments"));
    if (
      !/^\d*\.?\d+$/.test(amount) ||
      !Number.isInteger(count) ||
      count < 1 ||
      count > 24
    ) {
      this.firstTarget.value = "—";
      return;
    }
    const minor = BigInt(
      whole + fraction.padEnd(precision, "0").slice(0, precision),
    );
    const part = (minor / BigInt(count))
      .toString()
      .padStart(precision + 1, "0");
    this.firstTarget.value = precision
      ? `${part.slice(0, -precision)}.${part.slice(-precision)}`
      : part;
  }
}
