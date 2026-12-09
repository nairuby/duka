// Run with: node --test spec/javascript/gallery_controller_test.mjs
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { test } from "node:test"
import { runInNewContext } from "node:vm"

const source = readFileSync(new URL("../../app/javascript/controllers/gallery_controller.js", import.meta.url), "utf8")
const GalleryController = runInNewContext(
  source.replace('import { Controller } from "@hotwired/stimulus"', "class Controller {}")
    .replace("export default class", "class GalleryController") + "\nGalleryController",
  {}
)

function thumb(id, url, alt) {
  const classes = new Set()
  const attributes = {}
  return {
    dataset: { imageId: id, largeUrl: url, alt },
    classList: { toggle: (name, on) => (on ? classes.add(name) : classes.delete(name)) },
    setAttribute: (name, value) => { attributes[name] = value },
    current: () => attributes["aria-current"] === "true" && classes.has("ring-2")
  }
}

function gallery() {
  const instance = new GalleryController()
  instance.mainTarget = { src: "/front-large", alt: "Front" }
  instance.hasMainTarget = true
  instance.thumbTargets = [ thumb("a", "/front-large", "Front"), thumb("b", "/back-large", "Back"), thumb("c", "/detail-large", "Detail") ]
  instance.statusTarget = { textContent: "" }
  instance.hasStatusTarget = true
  instance.connect()
  return instance
}

test("clicking a thumbnail shows that photo", () => {
  const g = gallery()
  g.select({ params: { index: "1" } })
  assert.equal(g.mainTarget.src, "/back-large")
  assert.equal(g.mainTarget.alt, "Back")
  assert.ok(g.thumbTargets[1].current())
  assert.ok(!g.thumbTargets[0].current())
  assert.equal(g.statusTarget.textContent, "Photo 2 of 3")
})

test("arrow keys and buttons move between photos, wrapping around", () => {
  const g = gallery()
  let prevented = false
  g.keydown({ key: "ArrowLeft", preventDefault: () => { prevented = true } })
  assert.equal(g.mainTarget.src, "/detail-large")
  assert.ok(prevented)
  g.next()
  assert.equal(g.mainTarget.src, "/front-large")
  g.keydown({ key: "Enter", preventDefault: () => assert.fail("only arrows are handled") })
})

test("swiping left shows the next photo; short swipes are ignored", () => {
  const g = gallery()
  g.touchStart({ changedTouches: [ { clientX: 200 } ] })
  g.touchEnd({ changedTouches: [ { clientX: 190 } ] })
  assert.equal(g.mainTarget.src, "/front-large")
  g.touchStart({ changedTouches: [ { clientX: 200 } ] })
  g.touchEnd({ changedTouches: [ { clientX: 100 } ] })
  assert.equal(g.mainTarget.src, "/back-large")
})

test("jumps to a variant's photo by id", () => {
  const g = gallery()
  g.selectById({ detail: { id: "c" } })
  assert.equal(g.mainTarget.src, "/detail-large")
  g.selectById({ detail: { id: "unknown" } })
  assert.equal(g.mainTarget.src, "/detail-large")
})
