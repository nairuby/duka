# frozen_string_literal: true

require "rails_helper"

# Order pages are for the order's owner only (#256): a signed-in owner, the
# guest session that placed it, or an admin. Everyone else gets a 404, the
# same as for an order that doesn't exist.
RSpec.describe "Order access", type: :request do
  let(:product) { Product.create!(name: "Test Shirt", price: 1500.0, currency: "KES", category: "Shirts") }
  let(:user) { User.create!(email: "owner_#{SecureRandom.hex(4)}@example.com", password: "password123") }
  let(:other_user) { User.create!(email: "other_#{SecureRandom.hex(4)}@example.com", password: "password123") }
  let(:admin) { User.create!(email: "admin_#{SecureRandom.hex(4)}@example.com", password: "password123", admin: true) }

  let(:shipping) do
    { email: "buyer@example.com", phone: "0712345678", shipping_name: "Buyer", shipping_address: "1 Street",
      shipping_city: "Nairobi", shipping_postal_code: "00100", shipping_country: "Kenya" }
  end

  # Checks out in the current session, as a guest unless someone is signed in
  def place_order
    post add_item_cart_path, params: { product_id: product.id, quantity: 1 }
    post checkout_path, params: { order: shipping }
    Order.order(:created_at).last
  end

  def user_order
    Order.create!(shipping.merge(user: user, email: user.email, subtotal: 1500, total: 1500,
                                 status: "pending", payment_status: "pending"))
  end

  pages = {
    "order page" => ->(order) { order_path(order) },
    "confirmation page" => ->(order) { order_confirmation_path(order) },
    "M-Pesa status page" => ->(order) { mpesa_status_checkout_path(id: order.id) },
    "M-Pesa status poll (JSON)" => ->(order) { mpesa_status_checkout_path(id: order.id, format: :json) }
  }

  pages.each do |name, path_for|
    describe name do
      context "for a guest order" do
        it "is shown to the guest who placed it" do
          order = place_order
          get instance_exec(order, &path_for)
          expect(response).to have_http_status(:ok)
        end

        it "is still shown after the cart is cleared" do
          order = place_order
          order.update!(payment_status: "paid", status: "confirmed")
          get order_confirmation_path(order) # clears the cart and the pending order

          get instance_exec(order, &path_for)
          expect(response).to have_http_status(:ok)
        end

        it "is a 404 for another guest" do
          order = place_order
          reset! # a fresh session, i.e. someone else's browser

          get instance_exec(order, &path_for)
          expect(response).to have_http_status(:not_found)
        end

        it "is a 404 for a signed-in user who didn't place it" do
          order = place_order
          reset!
          sign_in other_user

          get instance_exec(order, &path_for)
          expect(response).to have_http_status(:not_found)
        end
      end

      context "for a user's order" do
        it "is shown to its owner" do
          sign_in user
          get instance_exec(user_order, &path_for)
          expect(response).to have_http_status(:ok)
        end

        it "is shown to the owner who placed it while signed in" do
          sign_in user
          order = place_order
          expect(order.user).to eq(user)

          get instance_exec(order, &path_for)
          expect(response).to have_http_status(:ok)
        end

        it "is a 404 for a different user" do
          sign_in other_user
          get instance_exec(user_order, &path_for)
          expect(response).to have_http_status(:not_found)
        end

        it "is a 404 when signed out, even in the session that placed it" do
          sign_in user
          order = place_order
          sign_out user # the Devise test helper leaves the session's order ids in place

          get instance_exec(order, &path_for)
          expect(response).to have_http_status(:not_found)
        end
      end

      it "is shown to an admin for any order" do
        sign_in admin
        get instance_exec(user_order, &path_for)
        expect(response).to have_http_status(:ok)
      end

      it "is a 404 for an order that doesn't exist" do
        sign_in admin
        get instance_exec(Order.new(id: SecureRandom.uuid), &path_for)
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  it "keeps only the session's most recent orders" do
    orders = Array.new(OrderAccess::SESSION_ORDER_LIMIT + 1) { place_order }

    get order_confirmation_path(orders.last)
    expect(response).to have_http_status(:ok)
    get order_confirmation_path(orders.first)
    expect(response).to have_http_status(:not_found)
  end

  it "lets a guest follow an M-Pesa payment from prompt to confirmation" do
    ActiveJob::Base.queue_adapter = :test
    order = place_order

    post process_payment_checkout_path, params: { payment_method: "mpesa", mpesa_phone: "0712345678" }
    expect(response).to redirect_to(mpesa_status_checkout_path(id: order.id))

    get mpesa_status_checkout_path(id: order.id)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(order_confirmation_path(order))

    get mpesa_status_checkout_path(id: order.id, format: :json)
    expect(response.parsed_body["status"]).to eq("started")

    order.reload.mark_as_paid!("RCPT123")
    get mpesa_status_checkout_path(id: order.id, format: :json)
    expect(response.parsed_body["status"]).to eq("paid")

    get order_confirmation_path(order)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Order Confirmed!")
  end
end
