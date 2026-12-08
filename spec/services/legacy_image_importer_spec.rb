# frozen_string_literal: true

require "rails_helper"

RSpec.describe LegacyImageImporter do
  let(:out) { StringIO.new }
  let(:png) { -> { [ StringIO.new(file_fixture("product.png").binread), "image/png" ] } }
  let(:downloads) { [] }
  let(:downloader) do
    lambda do |url|
      downloads << url
      raise LegacyImageImporter::DownloadError, "404 Not Found" if url.include?("missing")

      png.call
    end
  end
  let!(:product) { Product.create!(name: "Heritage Tee", price: 3000, currency: "KES", image_url: "https://example.com/tee.jpg") }
  let!(:variant) do
    Variant.create!(product: product, size: "M", color: "Red", stock_quantity: 1, sku: "TEE-M-R", image_url: "https://example.com/red.png")
  end

  def run
    described_class.new(out: out, downloader: downloader).run
  end

  it "attaches the product photo as the main image and the variant photo linked to its variant" do
    result = run

    expect(result.imported).to eq(2)
    images = product.reload.gallery_images
    expect(images.first.variant).to be_nil
    expect(images.first.position).to eq(0)
    expect(images.last.variant).to eq(variant)
    expect(images.map { |i| i.file.filename.to_s }).to eq(%w[tee.png red.png])
  end

  it "is safe to run again" do
    run
    result = run

    expect(result.imported).to eq(0)
    expect(result.skipped).to eq(2)
    expect(product.product_images.count).to eq(2)
  end

  it "logs and skips failed downloads, carrying on with the rest" do
    product.update!(image_url: "https://example.com/missing.jpg")

    result = run

    expect(result.failed).to eq(1)
    expect(result.imported).to eq(1)
    expect(out.string).to include("FAILED Heritage Tee (https://example.com/missing.jpg): 404 Not Found")
    expect(product.product_images.count).to eq(1)
  end

  it "refuses URLs that aren't http(s)" do
    product.update!(image_url: "file:///etc/passwd")
    variant.update!(image_url: nil)

    result = described_class.new(out: out).run

    expect(result.failed).to eq(1)
    expect(out.string).to include("not an http(s) URL")
  end
end
