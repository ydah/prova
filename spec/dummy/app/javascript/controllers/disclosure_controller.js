import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["button", "panel"]

  toggle() {
    const collapsed = this.panelTarget.classList.toggle("is-collapsed")
    this.buttonTarget.setAttribute("aria-expanded", String(!collapsed))
  }
}
