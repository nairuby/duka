# frozen_string_literal: true

require "rails_helper"

RSpec.describe ProductImagesHelper, type: :helper do
  let(:product) { Product.create!(name: "Heritage Tee", price: 3000, currency: "KES", image_url: "https://example.com/legacy.jpg") }

  def upload(position: 0, **attrs)
    image = product.product_images.build(position: position, **attrs)
    image.file.attach(io: file_fixture("product.png").open, filename: "photo.png", content_type: "image/png")
    image.save!
    product.reload
    image
  end

  describe "#product_image_tag" do
    it "renders the uploaded image at the requested size, lazy-loaded with dimensions" do
      upload(alt_text: "Front")
      html = Nokogiri::HTML.fragment(helper.product_image_tag(product, size: :card)).at_css("img")

      expect(html["src"]).to include("/rails/active_storage/")
      expect(html["width"]).to eq("600")
      expect(html["height"]).to eq("600")
      expect(html["loading"]).to eq("lazy")
      expect(html["alt"]).to eq("Front")
    end

    it "falls back to the legacy image_url, then the ARC logo" do
      expect(helper.product_image_tag(product)).to include("https://example.com/legacy.jpg")

      product.update!(image_url: nil)
      expect(helper.product_image_tag(product)).to include("arc_logo_coloured")
    end
  end

  describe "#product_image?" do
    it "is true for an upload or a legacy URL" do
      expect(helper.product_image?(product)).to be(true)
      product.update!(image_url: nil)
      expect(helper.product_image?(product)).to be(false)
      upload
      expect(helper.product_image?(product)).to be(true)
    end
  end

  describe "#product_image_urls" do
    it "lists absolute URLs of every upload, else the legacy URL" do
      expect(helper.product_image_urls(product)).to eq([ "https://example.com/legacy.jpg" ])

      upload(position: 0)
      upload(position: 1)
      urls = helper.product_image_urls(product)
      expect(urls.size).to eq(2)
      expect(urls).to all(start_with("http://test.host/rails/active_storage/"))
    end
  end

  describe "#product_variants_json" do
    it "gives each variant the photo uploaded for it, else its legacy URL" do
      red = Variant.create!(product: product, size: "M", color: "Red", stock_quantity: 3, sku: "TEE-M-R")
      blue = Variant.create!(product: product, size: "M", color: "Blue", stock_quantity: 3, sku: "TEE-M-B",
                             image_url: "https://example.com/blue.jpg")
      red_photo = upload(variant: red)

      data = JSON.parse(helper.product_variants_json(product, [ red, blue ])).index_by { |v| v["sku"] }
      expect(data["TEE-M-R"]["image_id"]).to eq(red_photo.id)
      expect(data["TEE-M-R"]["image_url"]).to include("/rails/active_storage/")
      expect(data["TEE-M-B"]["image_id"]).to be_nil
      expect(data["TEE-M-B"]["image_url"]).to eq("https://example.com/blue.jpg")
    end
  end
end
