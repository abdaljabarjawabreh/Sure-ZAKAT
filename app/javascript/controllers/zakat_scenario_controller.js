import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = ["amount", "slider", "asset", "sale"];

  slide() {
    this.amountTarget.value = this.sliderTarget.value;
  }

  typeAmount() {
    this.sliderTarget.value = this.amountTarget.value || "0";
  }

  changeAsset() {
    const hidden = !this.assetTarget.value;
    this.saleTarget.hidden = hidden;
    this.saleTarget.disabled = hidden;
    this.saleTarget.querySelector("input").value = "";
  }

  clear() {
    this.element.reset();
    this.amountTarget.value = "0";
    this.typeAmount();
    this.element.elements.namedItem("scenario[receive]").value = "";
    if (this.hasAssetTarget) {
      this.assetTarget.value = "";
      this.changeAsset();
    }
    this.element.requestSubmit();
  }
}
