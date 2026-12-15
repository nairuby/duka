// Run with: node --test spec/javascript/payment_method_controller_test.mjs
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { test } from "node:test"
import { runInNewContext } from "node:vm"

// Load the real controller with only the Stimulus base class replaced.
const source = readFileSync(new URL("../../app/javascript/controllers/payment_method_controller.js", import.meta.url), "utf8")
const PaymentMethodController = runInNewContext(
  source.replace('import { Controller } from "@hotwired/stimulus"', "class Controller {}")
    .replace("export default class", "class PaymentMethodController") + "\nPaymentMethodController",
  {}
)

// Minimal stand-ins for the payment card: its checked radio and the phone field
function page(selected) {
  const classes = new Set([ "mt-4", "hidden" ])
  const phoneField = { required: false }
  const instance = new PaymentMethodController()
  instance.selected = selected
  instance.element = {
    querySelector: (selector) => {
      assert.equal(selector, 'input[name="payment_method"]:checked')
      return instance.selected ? { value: instance.selected } : null
    }
  }
  instance.hasPhoneInputTarget = true
  instance.phoneInputTarget = {
    classList: {
      toggle: (name, force) => (force ? classes.add(name) : classes.delete(name)),
      contains: (name) => classes.has(name)
    },
    querySelector: () => phoneField
  }
  instance.phoneHidden = () => classes.has("hidden")
  instance.phoneField = phoneField
  instance.connect()
  return instance
}

test("hides the phone field when nothing is selected", () => {
  const p = page(null)
  assert.equal(p.phoneHidden(), true)
  assert.equal(p.phoneField.required, false)
})

test("selecting M-Pesa shows and requires the phone field", () => {
  const p = page("mpesa")
  assert.equal(p.phoneHidden(), false)
  assert.equal(p.phoneField.required, true)
})

test("switching to another method hides it again and stops requiring it", () => {
  const p = page("mpesa")
  p.selected = "cash_on_delivery"
  p.togglePhone()
  assert.equal(p.phoneHidden(), true)
  assert.equal(p.phoneField.required, false)
})

test("does nothing when M-Pesa isn't offered, so there is no phone field", () => {
  const instance = new PaymentMethodController()
  instance.element = { querySelector: () => ({ value: "cash_on_delivery" }) }
  instance.hasPhoneInputTarget = false
  assert.doesNotThrow(() => instance.connect())
})
