import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { onConnect: Boolean }

  connect() {
    if (this.onConnectValue) throw new Error("broken connect")
  }

  act() {
    throw new Error("broken action")
  }
}
