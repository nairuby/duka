# frozen_string_literal: true

require "rails_helper"

# Orders created with a coupon (#239)
RSpec.describe Order, "coupons", type: :model do
  let(:product) { Product.create!(name: "Heritage Tee", price: 3000, currency: "KES", category: "Shirts") }
  let(:session_id) { SecureRandom.uuid }
  let(:checkout_params) do
    { email: "buyer@example.com", phone: "0712345678", shipping_name: "Jane Doe",
      shipping_address: "123 Street", shipping_city: "Nairobi", shipping_country: "Kenya" }
  end

  before do
    ActiveJob::Base.queue_adapter = :test
    CartItem.create!(session_id: session_id, product: product, quantity: 2) # KES 6,000
  end

  def place_order(code, currency: "KES")
    Current.currency = currency
    Order.create_from_cart(CartService.new(session_id, coupon_code: code), nil, checkout_params)
  ensure
    Current.reset
  end

  it "saves the discount, code and coupon, and takes it off the total" do
    coupon = Coupon.create!(code: "RUBY10", discount_type: "percentage", value: 10)

    order = place_order("ruby10")

    expect(order.coupon).to eq(coupon)
    expect(order.coupon_code).to eq("RUBY10")
    expect(order.subtotal).to eq(6000)
    expect(order.discount_total).to eq(600)
    expect(order.total).to eq(5400)
    expect(order.amount_due_in_kes).to eq(5400)
  end

  it "converts the discount for a USD order but charges M-Pesa the KES amount" do
    Coupon.create!(code: "FLAT1000", discount_type: "fixed_amount", value: 1000)

    order = place_order("FLAT1000", currency: "USD")

    expect(order.currency).to eq("USD")
    expect(order.subtotal).to eq(CurrencyConverter.convert(6000, "KES", "USD"))
    expect(order.discount_total).to eq(CurrencyConverter.convert(1000, "KES", "USD"))
    expect(order.total).to eq(order.subtotal - order.discount_total)
    expect(order.amount_due_kes).to eq(5000)
  end

  it "rounds the M-Pesa amount to whole shillings" do
    Coupon.create!(code: "ODD", discount_type: "percentage", value: 33.33)

    order = place_order("ODD") # 6000 - 1999.80 = 4000.20

    expect(order.total).to eq(4000.20)
    expect(order.amount_due_kes).to eq(4000)
  end

  it "ignores a code the cart can't use" do
    Coupon.create!(code: "OLD", discount_type: "percentage", value: 50, expires_at: 1.day.ago)

    order = place_order("OLD")

    expect(order.coupon).to be_nil
    expect(order.discount_total).to eq(0)
    expect(order.total).to eq(6000)
  end

  it "never lets the total go below zero" do
    order = place_order(nil)
    order.update!(discount_total: 99_999)
    expect(order.total).to eq(0)
  end

  describe "usage count" do
    let!(:coupon) { Coupon.create!(code: "COUNTME", discount_type: "percentage", value: 10, usage_limit: 5) }

    it "goes up once when the order is confirmed, however often confirm! runs" do
      order = place_order("COUNTME")
      expect(coupon.reload.usage_count).to eq(0)

      order.confirm!
      order.confirm!
      order.mark_as_paid!("RCPT1")

      expect(coupon.reload.usage_count).to eq(1)
    end

    it "doesn't count abandoned or failed orders" do
      place_order("COUNTME")
      place_order("COUNTME").mark_as_failed!

      expect(coupon.reload.usage_count).to eq(0)
    end

    it "gives the use back when a confirmed order is cancelled" do
      order = place_order("COUNTME")
      order.confirm!
      expect(coupon.reload.usage_count).to eq(1)

      order.cancel!

      expect(coupon.reload.usage_count).to eq(0)
      expect(order.reload.coupon_redeemed_at).to be_nil
    end

    it "doesn't give back a use that was never counted" do
      other = place_order("COUNTME")
      other.confirm!
      coupon.update!(usage_limit: 1)
      over_limit = place_order(nil).tap { |o| o.update!(coupon: coupon, coupon_code: coupon.code) }
      allow(Rails.error).to receive(:report)
      over_limit.confirm!

      over_limit.cancel!

      expect(coupon.reload.usage_count).to eq(1)
    end

    it "honours an order that pays after the limit ran out, and reports it" do
      order = place_order("COUNTME")
      coupon.update!(usage_count: 5)
      allow(Rails.error).to receive(:report)

      order.confirm!

      expect(order.reload.discount_total).to eq(600)
      expect(coupon.reload.usage_count).to eq(5)
      expect(Rails.error).to have_received(:report).with(an_instance_of(Coupon::LimitExceeded), hash_including(handled: true))
    end
  end
end
