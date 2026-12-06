import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = ["source", "button"];

  copy() {
    if (!navigator.clipboard) return this.select();
    navigator.clipboard.writeText(this.sourceTarget.value).then(
      () => this.confirm(),
      () => this.select(),
    );
  }

  confirm() {
    clearTimeout(this.reset);
    this.buttonTarget.dataset.copied = "";
    this.reset = setTimeout(() => delete this.buttonTarget.dataset.copied, 1500);
  }

  select() {
    this.sourceTarget.select();
  }
}
