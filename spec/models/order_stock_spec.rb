# frozen_string_literal: true

require "rails_helper"

# Stock is taken when an order is confirmed and put back when it's cancelled (#233)
RSpec.describe Order, "stock", type: :model do
  let(:product) { Product.create!(name: "Heritage Tee", price: 1500, currency: "KES", category: "Shirts") }
  let(:variant) { Variant.create!(product: product, size: "M", color: "Red", stock_quantity: 5, sku: "TEE-M-RED") }

  def build_order(quantity:, item_variant: variant)
    order = Order.new(
      email: "customer@example.com", phone: "0712345678",
      shipping_name: "Jane Doe", shipping_address: "123 Street", shipping_city: "Nairobi",
      shipping_country: "Kenya", subtotal: 1500 * quantity, total: 1500 * quantity,
      status: "pending", payment_status: "pending"
    )
    order.order_items.build(
      product: product, variant: item_variant, quantity: quantity,
      price: 1500, subtotal: 1500 * quantity,
      product_name: product.name, variant_details: item_variant && "#{item_variant.size} / #{item_variant.color}"
    )
    order.save!
    order
  end

  before { ActiveJob::Base.queue_adapter = :test }

  describe "#confirm!" do
    it "takes the ordered quantity out of stock" do
      order = build_order(quantity: 2)

      order.confirm!

      expect(variant.reload.stock_quantity).to eq(3)
      expect(order.reload.stock_deducted_at).to be_present
      expect(order.order_items.first.stock_deducted_quantity).to eq(2)
      expect(order).not_to be_oversold
    end

    it "deducts only once, sending one email, when called again" do
      order = build_order(quantity: 2)

      expect {
        order.confirm!
        order.confirm!
      }.to have_enqueued_mail(OrderMailer, :confirmation).exactly(:once)

      expect(variant.reload.stock_quantity).to eq(3)
    end

    it "deducts once when M-Pesa payment marks the order paid" do
      order = build_order(quantity: 1)

      order.mark_as_paid!("RCPT1")

      expect(variant.reload.stock_quantity).to eq(4)
    end

    it "ignores items without a variant" do
      order = build_order(quantity: 1, item_variant: nil)

      expect { order.confirm! }.not_to raise_error
      expect(order.reload.stock_deducted_at).to be_present
    end

    it "flags an oversold order instead of failing it, and never goes below zero" do
      order = build_order(quantity: 7)
      allow(Rails.error).to receive(:report)

      order.confirm!

      expect(order.reload.status).to eq("confirmed")
      expect(order).to be_oversold
      expect(variant.reload.stock_quantity).to eq(0)
      expect(order.order_items.first.stock_deducted_quantity).to eq(5)
      expect(Rails.error).to have_received(:report).with(an_instance_of(Order::OversoldError), hash_including(handled: true))
    end
  end

  describe "#cancel!" do
    it "puts back the stock a confirmed order took" do
      order = build_order(quantity: 2)
      order.confirm!

      expect(order.cancel!).to be(true)

      expect(variant.reload.stock_quantity).to eq(5)
      expect(order.reload.stock_deducted_at).to be_nil
      expect(order.order_items.first.stock_deducted_quantity).to eq(0)
    end

    it "puts back only what was actually taken from an oversold order" do
      order = build_order(quantity: 7)
      allow(Rails.error).to receive(:report)
      order.confirm!

      order.cancel!

      expect(variant.reload.stock_quantity).to eq(5)
    end

    it "doesn't touch stock for an order that was never confirmed" do
      order = build_order(quantity: 2)

      order.cancel!

      expect(variant.reload.stock_quantity).to eq(5)
    end
  end

  describe "concurrency" do
    # Real transactions on separate connections, so the row lock is exercised
    self.use_transactional_tests = false

    after do
      OrderItem.delete_all
      Order.delete_all
      Variant.delete_all
      Product.delete_all
    end

    it "doesn't let two orders both take the last unit" do
      variant.update!(stock_quantity: 1)
      allow(Rails.error).to receive(:report)
      orders = Array.new(2) { build_order(quantity: 1) }

      orders.map { |order|
        Thread.new { ActiveRecord::Base.connection_pool.with_connection { Order.find(order.id).confirm! } }
      }.each(&:join)

      expect(variant.reload.stock_quantity).to eq(0)
      expect(orders.map { |o| o.reload.order_items.first.stock_deducted_quantity }).to contain_exactly(1, 0)
      expect(orders.count { |o| o.reload.oversold? }).to eq(1)
    end
  end
end
