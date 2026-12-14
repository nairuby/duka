# frozen_string_literal: true

require "rails_helper"

# /admin/products was an unauthenticated, half-built product admin. It's gone:
# old links go to Avo, which only signed-in admins can use.
RSpec.describe "Old /admin/products", type: :request do
  let!(:product) { Product.create!(name: "Test Product", price: 29.99, currency: "KES") }

  it "redirects old admin links to Avo's products" do
    [ "/admin/products", "/admin/products/new", "/admin/products/#{product.id}/edit" ].each do |path|
      get path
      expect(response).to redirect_to("/avo/resources/products")
    end
  end

  it "lets nobody create, edit or delete products through it" do
    expect {
      post "/admin/products", params: { product: { name: "Spam", price: 1, currency: "KES" } }
      patch "/admin/products/#{product.id}", params: { product: { name: "Defaced" } }
      delete "/admin/products/#{product.id}"
    }.not_to change(Product, :count)

    expect(product.reload.name).to eq("Test Product")
  end

  it "requires signing in to reach the products admin" do
    get "/admin/products"
    follow_redirect!
    expect(response).to redirect_to(new_user_session_path)
  end
end
