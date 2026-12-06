import { Controller } from "@hotwired/stimulus"

// The admin's navigation below lg: a modal <dialog>, so focus is trapped and Escape closes it.
export default class extends Controller {
  static targets = ["dialog"]

  open() {
    this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.close()
  }

  // A click on the backdrop lands on the dialog itself; a click inside the panel does not.
  dismiss(event) {
    if (event.target === this.dialogTarget) this.close()
  }
}
