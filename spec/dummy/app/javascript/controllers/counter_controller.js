import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["output"]
  static values = { count: Number }

  increment() {
    this.countValue += 1
  }

  countValueChanged() {
    this.outputTarget.textContent = this.countValue
    this.dispatch("changed", { detail: { count: this.countValue } })
  }
}
