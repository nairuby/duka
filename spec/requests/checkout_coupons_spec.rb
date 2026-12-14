# frozen_string_literal: true

require "rails_helper"

# Discount codes at checkout (#239)
RSpec.describe "Checkout coupons", type: :request do
  let(:product) { Product.create!(name: "Heritage Tee", price: 3000, currency: "KES", category: "Shirts") }
  let(:order_params) do
    { order: { email: "buyer@example.com", phone: "0712345678", shipping_name: "Jane Doe",
               shipping_address: "123 Street", shipping_city: "Nairobi", shipping_country: "Kenya" } }
  end

  before do
    ActiveJob::Base.queue_adapter = :test
    post add_item_cart_path, params: { product_id: product.id, quantity: 2 } # KES 6,000
  end

  def summary
    Nokogiri::HTML(response.body).at_css("turbo-frame#order-summary-totals")
  end

  describe "applying a code" do
    let!(:coupon) { Coupon.create!(code: "RUBYCONF", discount_type: "percentage", value: 10) }

    it "applies a valid code in any case and shows the discount in the summary" do
      post apply_coupon_checkout_path, params: { coupon_code: "rubyconf" }
      expect(response).to redirect_to(new_checkout_path)
      follow_redirect!

      expect(summary.text).to include("RUBYCONF applied: 10% off.")
      expect(summary.at_css("#discount-line").text).to include("KES 600.00")
      expect(summary.text).to include("KES 5,400.00")
    end

    it "shows the discount on the cart page too" do
      post apply_coupon_checkout_path, params: { coupon_code: "RUBYCONF" }
      get cart_path
      expect(response.body).to include("Discount (RUBYCONF)")
    end

    it "rejects unknown and unusable codes with a specific message" do
      Coupon.create!(code: "EXPIRED", discount_type: "percentage", value: 10, expires_at: 1.day.ago)
      Coupon.create!(code: "MUGSONLY", discount_type: "percentage", value: 10, applies_to_category: "Mugs")
      Coupon.create!(code: "BIGSPEND", discount_type: "percentage", value: 10, min_order_amount: 10_000)

      {
        "NOPE" => "That code isn't valid.",
        "EXPIRED" => "This code has expired.",
        "MUGSONLY" => "This code only applies to mugs.",
        "BIGSPEND" => "Spend at least KES 10,000 to use this code."
      }.each do |code, message|
        post apply_coupon_checkout_path, params: { coupon_code: code }
        follow_redirect!
        expect(summary.at_css("#coupon-error").text).to eq(message)
        expect(summary.at_css("#discount-line")).to be_nil
      end
    end

    it "removes a code" do
      post apply_coupon_checkout_path, params: { coupon_code: "RUBYCONF" }
      delete remove_coupon_checkout_path
      follow_redirect!

      expect(summary.text).to include("Code removed.")
      expect(summary.at_css("#discount-line")).to be_nil
    end
  end

  describe "placing the order" do
    it "creates the order with the discount and clears the code from the session" do
      coupon = Coupon.create!(code: "FLAT500", discount_type: "fixed_amount", value: 500)
      post apply_coupon_checkout_path, params: { coupon_code: "FLAT500" }

      post checkout_path, params: order_params

      order = Order.sole
      expect(order.coupon).to eq(coupon)
      expect(order.discount_total).to eq(500)
      expect(order.total).to eq(5500)

      get new_checkout_path
      expect(summary.at_css("#discount-line")).to be_nil
    end

    it "re-checks the code and keeps the typed details when it stopped working meanwhile" do
      coupon = Coupon.create!(code: "LASTONE", discount_type: "percentage", value: 10, usage_limit: 1)
      post apply_coupon_checkout_path, params: { coupon_code: "LASTONE" }
      coupon.update!(usage_count: 1)

      expect { post checkout_path, params: order_params }.not_to change(Order, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(summary.at_css("#coupon-error").text).to eq("Your code was removed: This code has been fully used.")
      expect(response.body).to include("123 Street")
    end
  end

  describe "a USD-display order" do
    it "shows the payment page in USD without converting twice, and M-Pesa charges KES" do
      Coupon.create!(code: "RUBY10", discount_type: "percentage", value: 10)
      patch currency_path, params: { currency: "USD" }
      post apply_coupon_checkout_path, params: { coupon_code: "RUBY10" }
      post checkout_path, params: order_params
      order = Order.sole

      get payment_checkout_path

      expect(order.currency).to eq("USD")
      page = Nokogiri::HTML(response.body)
      expect(page.text).to include("USD #{format('%.2f', CurrencyConverter.convert(6000, 'KES', 'USD'))}")
      expect(page.at_css("#discount-line").text).to include("USD #{format('%.2f', CurrencyConverter.convert(600, 'KES', 'USD'))}")
      expect(page.text).to include("M-Pesa charges KES 5,400.")
    end
  end
end
