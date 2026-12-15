# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Checkouts", type: :request do
  let(:product) { Product.create!(name: "Test Shirt", price: 1500.0, currency: "KES", category: "Shirts") }
  let(:session_id) { SecureRandom.uuid }
  let(:admin) { User.create!(email: "admin_#{SecureRandom.hex(4)}@example.com", password: "password123", admin: true) }
  let(:order) do
    Order.create!(
      email: "buyer@example.com",
      phone: "0712345678",
      shipping_name: "Buyer Name",
      shipping_address: "123 Street",
      shipping_city: "Nairobi",
      shipping_postal_code: "00100",
      shipping_country: "Kenya",
      subtotal: 1500.0,
      total: 1500.0,
      status: "pending",
      payment_status: "pending"
    )
  end

  describe "GET /checkout/new" do
    it "redirects to cart_path if the cart is empty" do
      get new_checkout_path
      expect(response).to redirect_to(cart_path)
      follow_redirect!
      expect(flash[:alert]).to include("Your cart is empty")
    end

    it "renders the checkout form when cart has items" do
      post add_item_cart_path, params: { product_id: product.id, quantity: 1 }

      get new_checkout_path
      expect(response).to have_http_status(:success)
      expect(response.body).to include("Checkout")
    end
  end

  describe "POST /checkout" do
    before do
      post add_item_cart_path, params: { product_id: product.id, quantity: 1 }
    end

    it "creates an order and redirects to payment" do
      valid_params = {
        order: {
          email: "buyer@example.com",
          phone: "0712345678",
          shipping_name: "John Doe",
          shipping_address: "456 Avenue",
          shipping_city: "Nairobi",
          shipping_postal_code: "00100",
          shipping_country: "Kenya"
        }
      }

      expect {
        post checkout_path, params: valid_params
      }.to change(Order, :count).by(1)

      expect(response).to redirect_to(payment_checkout_path)
    end

    it "blocks checkout when a cart item has more than is left in stock" do
      variant = Variant.create!(product: product, size: "L", color: "Black", stock_quantity: 3, sku: "SHIRT-L-BLK")
      post add_item_cart_path, params: { product_id: product.id, variant_id: variant.id, quantity: 3 }
      variant.update!(stock_quantity: 1) # someone else bought two in the meantime

      expect {
        post checkout_path, params: { order: { email: "buyer@example.com", phone: "0712345678", shipping_name: "John Doe",
                                               shipping_address: "456 Avenue", shipping_city: "Nairobi", shipping_country: "Kenya" } }
      }.not_to change(Order, :count)

      expect(response).to redirect_to(cart_path)
      expect(flash[:alert]).to include("Test Shirt (L / Black): only 1 left")
    end

    it "renders :new with 422 if params are invalid" do
      invalid_params = {
        order: {
          email: "",
          shipping_name: ""
        }
      }

      expect {
        post checkout_path, params: invalid_params
      }.not_to change(Order, :count)

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe "GET /checkout/payment" do
    it "renders payment selection when pending order exists in session" do
      allow_any_instance_of(CheckoutsController).to receive(:session).and_return({ pending_order_id: order.id })

      get payment_checkout_path
      expect(response).to have_http_status(:success)
      expect(response.body).to include("Select Payment Method")
    end

    it "offers only the enabled payment methods, pre-selecting the only one" do
      allow_any_instance_of(CheckoutsController).to receive(:session).and_return({ pending_order_id: order.id })

      get payment_checkout_path

      radios = Nokogiri::HTML(response.body).css('input[name="payment_method"]')
      expect(radios.map { |r| r["value"] }).to eq(%w[mpesa])
      expect(radios.first["checked"]).to be_present
      %w[card bank_transfer cash_on_delivery].each do |method|
        expect(response.body).not_to include(%(value="#{method}"))
      end
    end

    it "offers cash on delivery once it is enabled in config" do
      allow(Rails.configuration.x).to receive(:payment_methods).and_return(%w[mpesa cash_on_delivery])
      allow_any_instance_of(CheckoutsController).to receive(:session).and_return({ pending_order_id: order.id })

      get payment_checkout_path

      radios = Nokogiri::HTML(response.body).css('input[name="payment_method"]')
      expect(radios.map { |r| r["value"] }).to contain_exactly("mpesa", "cash_on_delivery")
      expect(radios.none? { |r| r["checked"] }).to be(true)
    end

    it "redirects to cart if pending order is not found" do
      allow_any_instance_of(CheckoutsController).to receive(:session).and_return({ pending_order_id: SecureRandom.uuid })

      get payment_checkout_path
      expect(response).to redirect_to(cart_path)
    end
  end

  describe "POST /checkout/process_payment" do
    before do
      allow_any_instance_of(CheckoutsController).to receive(:session).and_return({
        pending_order_id: order.id,
        cart_id: session_id
      })
    end

    # Only M-Pesa is enabled by default (config.x.payment_methods). The page
    # hides the rest, so the server has to refuse them too (#255).
    describe "payment methods that aren't enabled" do
      let(:variant) { Variant.create!(product: product, size: "M", color: "Red", stock_quantity: 5, sku: "TEE-M-RED") }

      before do
        ActiveJob::Base.queue_adapter = :test
        order.order_items.create!(product: product, variant: variant, quantity: 2, price: 1500, subtotal: 3000,
                                  product_name: product.name, variant_details: "M / Red")
      end

      %w[cash_on_delivery card bank_transfer].each do |method|
        it "refuses #{method} and leaves the order untouched" do
          expect {
            post "/checkout/process_payment", params: { payment_method: method, mpesa_phone: "0712345678" }
          }.not_to have_enqueued_job

          expect(response).to redirect_to(payment_checkout_path)
          follow_redirect!
          expect(flash[:alert]).to include("Please select a valid payment method")

          order.reload
          expect(order.status).to eq("pending")
          expect(order.payment_status).to eq("pending")
          expect(order.payment_method).to be_nil
          expect(order.payment_completed_at).to be_nil
          expect(order.stock_deducted_at).to be_nil
          expect(variant.reload.stock_quantity).to eq(5)
        end
      end
    end

    context "when cash on delivery is enabled" do
      around do |example|
        original = Rails.configuration.x.payment_methods
        Rails.configuration.x.payment_methods = %w[mpesa cash_on_delivery]
        example.run
      ensure
        Rails.configuration.x.payment_methods = original
      end

      it "enqueues a confirmation email and confirms the order without marking it paid" do
        ActiveJob::Base.queue_adapter = :test
        expect {
          post "/checkout/process_payment", params: { payment_method: "cash_on_delivery" }
        }.to have_enqueued_mail(OrderMailer, :confirmation).with(order)

        expect(response).to redirect_to(order_confirmation_path(order))
        order.reload
        expect(order.status).to eq("confirmed")
        expect(order.payment_method).to eq("cash_on_delivery")
        expect(order.payment_completed_at).to be_nil
      end
    end

    it "requires phone number for M-Pesa payments" do
      post "/checkout/process_payment", params: { payment_method: "mpesa", mpesa_phone: "" }

      expect(response).to redirect_to(payment_checkout_path)
      follow_redirect!
      expect(flash[:alert]).to include("Please provide an M-Pesa phone number")
    end

    it "initiates M-Pesa payment and enqueues ChargeJob" do
      ActiveJob::Base.queue_adapter = :test
      expect {
        post "/checkout/process_payment", params: { payment_method: "mpesa", mpesa_phone: "0712345678" }
      }.to have_enqueued_job(Mpesa::ChargeJob).with(order.id, "0712345678")

      expect(response).to redirect_to(mpesa_status_checkout_path(id: order.id))
      order.reload
      expect(order.payment_method).to eq("mpesa")
      expect(order.payment_status).to eq("started")
    end

    it "forgets the previous prompt's request id when retrying, so its old jobs stop" do
      order.update!(payment_method: "mpesa", payment_status: "timed_out", checkout_request_id: "ws_CO_OLD")

      post "/checkout/process_payment", params: { payment_method: "mpesa", mpesa_phone: "0712345678" }

      expect(order.reload.payment_status).to eq("started")
      expect(order.checkout_request_id).to be_nil
      expect(Mpesa::VerifyPaymentJob.new.perform(order.id, Mpesa::VerifyPaymentJob::MAX_ATTEMPTS, "ws_CO_OLD")).to be_nil
      expect(order.reload.payment_status).to eq("started")
    end

    it "redirects to status page if an M-Pesa payment is already in progress" do
      order.update!(payment_method: "mpesa", payment_status: "started", updated_at: 30.seconds.ago)

      post "/checkout/process_payment", params: { payment_method: "mpesa", mpesa_phone: "0712345678" }
      expect(response).to redirect_to(mpesa_status_checkout_path(id: order.id))
      follow_redirect!
      expect(flash[:alert]).to include("already in progress")
    end

    it "redirects back with alert for invalid payment methods" do
      post "/checkout/process_payment", params: { payment_method: "crypto" }

      expect(response).to redirect_to(payment_checkout_path)
      follow_redirect!
      expect(flash[:alert]).to include("Please select a valid payment method")
    end
  end

  # Access rules for these pages are covered in order_access_spec.rb
  describe "GET /checkout/mpesa_status/:id" do
    before { sign_in admin }

    it "renders the status page HTML" do
      get mpesa_status_checkout_path(order.id)
      expect(response).to have_http_status(:success)
    end

    it "responds to JSON with order payment status" do
      get mpesa_status_checkout_path(order.id, format: :json)
      expect(response).to have_http_status(:success)
      json = JSON.parse(response.body)
      expect(json["status"]).to eq("pending")
    end
  end

  describe "GET /orders/:id/confirmation" do
    before { sign_in admin }

    it "renders the order confirmation view" do
      get order_confirmation_path(order)
      expect(response).to have_http_status(:success)
      expect(response.body).to include("Order Confirmed!")
    end

    it "is a 404 if the order does not exist" do
      get order_confirmation_path(SecureRandom.uuid)
      expect(response).to have_http_status(:not_found)
    end
  end
end
