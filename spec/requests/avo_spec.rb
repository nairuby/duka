# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Avo Admin Endpoints", type: :request do
  let(:admin) { User.create!(email: "admin_#{SecureRandom.hex(4)}@example.com", password: "password123", admin: true) }
  let(:regular_user) { User.create!(email: "user_#{SecureRandom.hex(4)}@example.com", password: "password123", admin: false) }

  context "as an admin user" do
    before do
      sign_in admin
    end

    it "renders the products index resource" do
      get "/avo/resources/products"
      expect(response).to have_http_status(:success)
    end

    it "lets admins upload a product photo" do
      product = Product.create!(name: "Avo Photo Tee", price: 1000, currency: "KES")
      get "/avo/resources/product_images"
      expect(response).to have_http_status(:success)

      expect {
        post "/avo/resources/product_images", params: {
          product_image: { product_id: product.id, position: "0", alt_text: "Front",
                           file: Rack::Test::UploadedFile.new(file_fixture("product.png"), "image/png") }
        }
      }.to change { product.product_images.count }.by(1)
      expect(product.primary_image.alt).to eq("Front")
    end

    it "lets admins list and create coupons" do
      Coupon.create!(code: "LISTED", discount_type: "percentage", value: 10)
      get "/avo/resources/coupons"
      expect(response).to have_http_status(:success)
      expect(response.body).to include("LISTED")

      expect {
        post "/avo/resources/coupons", params: { coupon: { code: "newcode", discount_type: "fixed_amount", value: "500", active: "1" } }
      }.to change(Coupon, :count).by(1)
      expect(Coupon.find_by(code: "NEWCODE")).to be_present
    end

    it "opens a product in Avo by its slug" do
      product = Product.create!(name: "Avo Slug Tee", price: 1000, currency: "KES")
      get "/avo/resources/products/#{product.to_param}"
      expect(response).to have_http_status(:success)
      expect(response.body).to include("Avo Slug Tee")
    end

    it "renders the orders index resource" do
      get "/avo/resources/orders"
      expect(response).to have_http_status(:success)
    end

    it "renders the users index resource" do
      get "/avo/resources/users"
      expect(response).to have_http_status(:success)
    end

    it "renders the variants index resource" do
      get "/avo/resources/variants"
      expect(response).to have_http_status(:success)
    end

    it "renders the order items index resource" do
      get "/avo/resources/order_items"
      expect(response).to have_http_status(:success)
    end

    it "renders the payment transactions index resource" do
      get "/avo/resources/payment_transactions"
      expect(response).to have_http_status(:success)
    end

    it "shows what an M-Pesa callback paid next to what was asked for (#257)" do
      order = Order.create!(email: "buyer@example.com", phone: "0712345678", shipping_name: "Buyer", shipping_address: "1 St",
                            shipping_city: "Nairobi", shipping_country: "Kenya", subtotal: 1000, total: 1000,
                            status: "pending", payment_status: "failed", payment_review_required: true)
      order.payment_transactions.create!(transaction_type: "stk_push", status: "pending", amount: 1000,
                                         phone_number: "0712345678", external_reference: "ws_CO_1")
      callback = order.payment_transactions.create!(transaction_type: "callback", status: "failed", amount: 1,
                                                    phone_number: "0712345678", external_reference: "ws_CO_1",
                                                    error_message: "Amount mismatch: expected 1000.0, got 1")

      get "/avo/resources/orders/#{order.id}"
      expect(response).to have_http_status(:success)
      expect(response.body).to include("M-Pesa expected (KES)", "M-Pesa paid (KES)")

      get "/avo/resources/payment_transactions/#{callback.id}"
      expect(response).to have_http_status(:success)
      expect(callback.expected_amount).to eq(1000)
    end

    it "renders the contact messages index resource" do
      get "/avo/resources/contact_messages"
      expect(response).to have_http_status(:success)
    end
  end

  context "as a regular non-admin user" do
    it "denies access and redirects to root" do
      sign_in regular_user
      get "/avo/resources/products"
      expect(response).to redirect_to(root_path)
      follow_redirect!
      expect(flash[:alert]).to include("Admin privileges required")
    end
  end

  context "as an unauthenticated visitor" do
    it "redirects to login" do
      get "/avo/resources/products"
      expect(response).to redirect_to(new_user_session_path)
    end
  end
end
