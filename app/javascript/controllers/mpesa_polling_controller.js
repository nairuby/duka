import { Controller } from "@hotwired/stimulus"

// Polls the order's payment status until it settles. Every final state stops the
// spinner and tells the customer what happens next.
//
// The backend keeps reconciling with Safaricom for ~2 minutes after the prompt
// (Mpesa::VerifyPaymentJob), so we poll a little longer than that.
const POLL_INTERVAL_MS = 5000
const MAX_ATTEMPTS = 30 // 2.5 minutes

export default class extends Controller {
  static targets = [ "status", "spinner", "retry", "estimate" ]
  static values = {
    url: String,
    redirectUrl: String
  }

  connect() {
    this.attempts = 0
    this.pollingTimer = setInterval(() => this.check(), POLL_INTERVAL_MS)
  }

  disconnect() {
    this.stopPolling()
  }

  async check() {
    this.attempts++

    try {
      const response = await fetch(this.urlValue, { headers: { "Accept": "application/json" } })
      if (response.ok) {
        const data = await response.json()
        if (this.handle(data.status)) return
      } else {
        console.error("Polling request failed:", response.status)
      }
    } catch (error) {
      console.error("Polling error:", error)
    }

    if (this.attempts >= MAX_ATTEMPTS) {
      this.finish("We haven't heard back from M-Pesa yet. If you paid, your order will update shortly and we'll email you. Otherwise, try again.")
    }
  }

  // Returns true once the status is final
  handle(status) {
    switch (status) {
      case "paid":
        this.stopPolling()
        window.location.href = this.redirectUrlValue
        return true
      case "failed":
        this.finish("Payment failed or was cancelled. Please try again.")
        return true
      case "timed_out":
        this.finish("We couldn't confirm your payment in time. If you entered your PIN, it may still go through and we'll email you. Otherwise, try again.")
        return true
      default:
        return false
    }
  }

  finish(message) {
    this.stopPolling()
    this.statusTarget.textContent = message
    if (this.hasSpinnerTarget) this.spinnerTarget.classList.add("hidden")
    if (this.hasEstimateTarget) this.estimateTarget.classList.add("hidden")
    if (this.hasRetryTarget) this.retryTarget.classList.remove("hidden")
  }

  stopPolling() {
    if (this.pollingTimer) clearInterval(this.pollingTimer)
    this.pollingTimer = null
  }
}
