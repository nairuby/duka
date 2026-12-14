import { Controller } from "@hotwired/stimulus"

// Shows the M-Pesa phone field only while M-Pesa is the selected payment method.
// Attached to the payment card, so it sees every payment method radio.
export default class extends Controller {
  static targets = [ "phoneInput" ]

  connect() {
    this.togglePhone()
  }

  togglePhone() {
    // M-Pesa may not be enabled, in which case there is no phone field
    if (!this.hasPhoneInputTarget) return

    const selected = this.element.querySelector('input[name="payment_method"]:checked')?.value
    const mpesa = selected === "mpesa"

    this.phoneInputTarget.classList.toggle("hidden", !mpesa)
    // Only require a phone number when it will be used
    const field = this.phoneInputTarget.querySelector("input")
    if (field) field.required = mpesa
  }
}
