// Run with: node --test spec/javascript/mpesa_polling_controller_test.mjs
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { test } from "node:test"
import { runInNewContext } from "node:vm"

const source = readFileSync(new URL("../../app/javascript/controllers/mpesa_polling_controller.js", import.meta.url), "utf8")

// Load the real controller with the Stimulus base class replaced, and a fake
// fetch that answers with the given payment statuses in turn.
function page(statuses) {
  const responses = [ ...statuses ]
  const window = { location: { href: "/checkout/mpesa_status/1" } }
  const context = {
    window,
    console: { error() {} },
    setInterval: () => 1,
    clearInterval: () => {},
    fetch: async () => ({ ok: true, json: async () => ({ status: responses.shift() ?? "started" }) })
  }
  const Controller = runInNewContext(
    source.replace('import { Controller } from "@hotwired/stimulus"', "class Controller {}")
      .replace("export default class", "class MpesaPollingController") + "\nMpesaPollingController",
    context
  )

  const hidden = (initially) => {
    const classes = new Set(initially ? [ "hidden" ] : [])
    return { classList: { add: (c) => classes.add(c), remove: (c) => classes.delete(c) }, isHidden: () => classes.has("hidden") }
  }
  const instance = new Controller()
  instance.urlValue = "/checkout/mpesa_status/1.json"
  instance.redirectUrlValue = "/orders/1/confirmation"
  instance.statusTarget = { textContent: "Waiting for payment confirmation..." }
  instance.spinnerTarget = hidden(false)
  instance.estimateTarget = hidden(false)
  instance.retryTarget = hidden(true)
  instance.hasSpinnerTarget = instance.hasEstimateTarget = instance.hasRetryTarget = true
  instance.window = window
  instance.connect()
  return instance
}

function assertFinished(p, messagePart) {
  assert.match(p.statusTarget.textContent, messagePart)
  assert.equal(p.spinnerTarget.isHidden(), true, "spinner stops")
  assert.equal(p.retryTarget.isHidden(), false, "Try again is shown")
  assert.equal(p.pollingTimer, null, "polling stops")
}

test("redirects to the confirmation page once paid", async () => {
  const p = page([ "started", "paid" ])
  await p.check()
  await p.check()
  assert.equal(p.window.location.href, "/orders/1/confirmation")
})

test("a failed payment stops the spinner and offers a retry", async () => {
  const p = page([ "failed" ])
  await p.check()
  assertFinished(p, /failed/)
})

test("a timed-out payment stops the spinner and offers a retry", async () => {
  const p = page([ "timed_out" ])
  await p.check()
  assertFinished(p, /couldn't confirm/)
})

test("gives up with a message after polling as long as the backend reconciles", async () => {
  const p = page([])
  for (let i = 0; i < 29; i++) await p.check()
  assert.notEqual(p.pollingTimer, null, "still polling before 2.5 minutes")
  await p.check()
  assertFinished(p, /haven't heard back/)
})
