import { Controller } from "@hotwired/stimulus"

// Product photo gallery (#240): thumbnails switch the main image; arrow keys,
// the previous/next buttons and swiping move between photos. Other controllers
// can jump to a photo with a "gallery:select" window event ({ detail: { id } }).
const SWIPE_DISTANCE = 40

export default class extends Controller {
  static targets = ["main", "thumb", "status"]

  connect() {
    this.index = 0
    this.touchX = null
  }

  select({ params: { index } }) {
    this.show(Number(index))
  }

  next() {
    this.show(this.index + 1)
  }

  previous() {
    this.show(this.index - 1)
  }

  selectById(event) {
    const id = String(event.detail?.id ?? "")
    const index = this.thumbTargets.findIndex(thumb => thumb.dataset.imageId === id)
    if (index >= 0) this.show(index)
  }

  keydown(event) {
    if (event.key === "ArrowRight") {
      event.preventDefault()
      this.next()
    } else if (event.key === "ArrowLeft") {
      event.preventDefault()
      this.previous()
    }
  }

  touchStart(event) {
    this.touchX = event.changedTouches[0].clientX
  }

  touchEnd(event) {
    if (this.touchX === null) return
    const distance = event.changedTouches[0].clientX - this.touchX
    this.touchX = null
    if (Math.abs(distance) < SWIPE_DISTANCE) return
    distance < 0 ? this.next() : this.previous()
  }

  show(index) {
    const count = this.thumbTargets.length
    if (count === 0 || !this.hasMainTarget) return

    this.index = ((index % count) + count) % count
    const thumb = this.thumbTargets[this.index]
    this.mainTarget.src = thumb.dataset.largeUrl
    this.mainTarget.alt = thumb.dataset.alt

    this.thumbTargets.forEach((each, i) => {
      const current = i === this.index
      each.setAttribute("aria-current", current ? "true" : "false")
      each.classList.toggle("ring-2", current)
      each.classList.toggle("ring-red-600", current)
    })
    if (this.hasStatusTarget) this.statusTarget.textContent = `Photo ${this.index + 1} of ${count}`
  }
}
