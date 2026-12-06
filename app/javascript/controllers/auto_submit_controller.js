import { Controller } from "@hotwired/stimulus"

// Submits the form a control belongs to as soon as its value changes. An inline onchange
// would be blocked: the CSP allows no inline script.
export default class extends Controller {
  submit(event) {
    event.target.form.requestSubmit()
  }
}
