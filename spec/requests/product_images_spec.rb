# frozen_string_literal: true

require "rails_helper"

# Product photos on the storefront (#240)
RSpec.describe "Product images", type: :request do
  let!(:product) { Product.create!(name: "Heritage Tee", description: "Soft tee", price: 3000, currency: "KES", category: "Shirts") }

  def upload(position:, alt_text:)
    image = product.product_images.build(position: position, alt_text: alt_text)
    image.file.attach(io: file_fixture("product.png").open, filename: "photo.png", content_type: "image/png")
    image.save!
    image
  end

  context "with several uploaded photos" do
    before do
      upload(position: 0, alt_text: "Front")
      upload(position: 1, alt_text: "Back print")
    end

    it "shows the main photo and a thumbnail for each" do
      get product_path(product)
      page = Nokogiri::HTML(response.body)

      main = page.at_css("img[data-gallery-target='main']")
      expect(main["alt"]).to eq("Front")
      expect(main["loading"]).to eq("eager")
      thumbs = page.css("#product-thumbnails button[data-gallery-target='thumb']")
      expect(thumbs.map { |t| t["data-alt"] }).to eq([ "Front", "Back print" ])
      expect(thumbs.first["aria-current"]).to eq("true")
      expect(thumbs.last["aria-label"]).to eq("Show photo 2 of 2: Back print")
    end

    it "uses the uploads for link previews and structured data" do
      get product_path(product)
      page = Nokogiri::HTML(response.body)

      expect(page.at_css("meta[property='og:image']")["content"]).to include("/rails/active_storage/")
      product_ld = page.css("script[type='application/ld+json']").map { |s| JSON.parse(s.text) }.find { |d| d["@type"] == "Product" }
      expect(product_ld["image"].size).to eq(2)
    end

    it "uses the main photo on listings and in the sitemap" do
      get products_path
      expect(Nokogiri::HTML(response.body).at_css("img[alt='Front']")["src"]).to include("/rails/active_storage/")

      get "/sitemap.xml"
      expect(response.body.scan("<image:loc>").size).to eq(2)
    end
  end

  it "keeps showing the legacy image_url until photos are uploaded" do
    product.update!(image_url: "https://example.com/legacy.jpg")

    get product_path(product)
    page = Nokogiri::HTML(response.body)

    expect(page.at_css("img[data-gallery-target='main']")["src"]).to eq("https://example.com/legacy.jpg")
    expect(page.at_css("#product-thumbnails")).to be_nil
  end
end
