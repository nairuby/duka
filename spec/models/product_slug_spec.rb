# frozen_string_literal: true

require "rails_helper"

# Readable product URLs (#238)
RSpec.describe Product, "slugs", type: :model do
  it "builds the slug from the name" do
    product = Product.create!(name: "Heritage Ruby Tee", price: 3500, currency: "KES")
    expect(product.slug).to eq("heritage-ruby-tee")
    expect(product.to_param).to eq("heritage-ruby-tee")
  end

  it "keeps the slug when the product is renamed, so shared links still work" do
    product = Product.create!(name: "Heritage Ruby Tee", price: 3500, currency: "KES")
    product.update!(name: "Heritage Ruby Tee (2027 edition)")
    expect(product.reload.slug).to eq("heritage-ruby-tee")
  end

  it "gives products with the same name different slugs" do
    first = Product.create!(name: "Ruby Mug", price: 1500, currency: "KES")
    second = Product.create!(name: "Ruby Mug", price: 1500, currency: "KES")
    expect(second.slug).not_to eq(first.slug)
    expect(second.slug).to start_with("ruby-mug-")
  end

  it "gives products named after reserved words (new, admin, images…) a suffixed slug instead of failing" do
    product = Product.create!(name: "Images", price: 1500, currency: "KES")
    expect(product).to be_persisted
    expect(product.slug).to start_with("images-")
  end

  it "finds a product by slug or by its old id" do
    product = Product.create!(name: "Ruby Mug", price: 1500, currency: "KES")
    expect(Product.friendly.find("ruby-mug")).to eq(product)
    expect(Product.friendly.find(product.id)).to eq(product)
  end
end
