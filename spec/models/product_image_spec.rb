# frozen_string_literal: true

require "rails_helper"

RSpec.describe ProductImage, type: :model do
  let(:product) { Product.create!(name: "Heritage Tee", price: 3000, currency: "KES", category: "Shirts") }

  def build_image(fixture: "product.png", content_type: "image/png", io: nil, **attrs)
    image = product.product_images.build(**attrs)
    image.file.attach(io: io || file_fixture(fixture).open, filename: "photo", content_type: content_type)
    image
  end

  it "accepts a PNG" do
    expect(build_image).to be_valid
  end

  it "rejects other file types, even when sent as a PNG" do
    image = build_image(fixture: "animation.gif", content_type: "image/png")
    expect(image).not_to be_valid
    expect(image.errors[:file]).to include("must be a JPEG, PNG or WebP image")
  end

  it "rejects files over 5 MB" do
    big = StringIO.new(file_fixture("product.png").binread + ("\0" * (5.megabytes + 1)))
    image = build_image(io: big)
    expect(image).not_to be_valid
    expect(image.errors[:file]).to include("must be smaller than 5 MB")
  end

  it "needs a file" do
    image = product.product_images.build
    expect(image).not_to be_valid
    expect(image.errors[:file]).to include("must be attached")
  end

  it "allows at most 10 images per product" do
    10.times { |i| build_image(position: i).save! }
    extra = build_image(position: 11)
    expect(extra).not_to be_valid
    expect(extra.errors[:base]).to include("A product can have at most 10 images")
  end

  it "only links variants of the same product" do
    other = Product.create!(name: "Mug", price: 1000, currency: "KES")
    foreign_variant = Variant.create!(product: other, size: "One", color: "Red", stock_quantity: 1, sku: "MUG-R")
    expect(build_image(variant: foreign_variant)).not_to be_valid
  end

  it "uses the product name as alt text unless given" do
    expect(build_image.alt).to eq("Heritage Tee")
    expect(build_image(alt_text: "Back print").alt).to eq("Back print")
  end

  describe "on the product" do
    it "orders images by position, the first being the main image" do
      back = build_image(position: 2, alt_text: "Back").tap(&:save!)
      front = build_image(position: 1, alt_text: "Front").tap(&:save!)

      product.reload
      expect(product.gallery_images).to eq([ front, back ])
      expect(product.primary_image).to eq(front)
    end

    it "has no main image before anything is uploaded" do
      expect(product.primary_image).to be_nil
    end

    it "removes images with the product" do
      build_image.save!
      expect { product.destroy }.to change(ProductImage, :count).by(-1)
    end
  end
end
