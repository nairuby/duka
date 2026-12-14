require "open-uri"

# Moves legacy photos (products.image_url / variants.image_url) into uploaded
# ProductImages (#240): downloads each URL and attaches it. Safe to re-run: a
# product that already has a main upload, or a variant that already has its
# own photo, is skipped. Failures are logged and skipped, never raised.
class LegacyImageImporter
  class DownloadError < StandardError; end

  Result = Struct.new(:imported, :skipped, :failed) do
    def to_s = "#{imported} imported, #{skipped} skipped, #{failed} failed"
  end

  # downloader: ->(url) { [io, content_type] }, swappable in tests
  def initialize(out: $stdout, downloader: nil)
    @out = out
    @downloader = downloader || method(:download)
    @result = Result.new(0, 0, 0)
  end

  def run
    Product.includes(:variants, product_images: { file_attachment: :blob }).find_each do |product|
      import_product_photo(product)
      product.variants.sort_by(&:created_at).each_with_index do |variant, index|
        import_variant_photo(product, variant, position: 10 + index)
      end
    end
    @out.puts "Legacy images: #{@result}"
    @result
  end

  private

  def import_product_photo(product)
    return if product.image_url.blank?
    return skip("#{product.name}: already has an uploaded main photo") if product.product_images.any? { |image| image.variant_id.nil? }

    import(product, product.image_url, position: 0, variant: nil, label: product.name)
  end

  def import_variant_photo(product, variant, position:)
    return if variant.image_url.blank?
    label = "#{product.name} (#{variant.sku})"
    return skip("#{label}: already has its own photo") if product.product_images.any? { |image| image.variant_id == variant.id }

    import(product, variant.image_url, position: position, variant: variant, label: label)
  end

  def import(product, url, position:, variant:, label:)
    io, content_type = @downloader.call(url)
    image = product.product_images.build(position: position, variant: variant)
    image.file.attach(io: io, filename: filename_for(url, content_type), content_type: content_type)
    image.save!
    @result.imported += 1
    @out.puts "imported #{label}"
  rescue StandardError => e
    product.product_images.delete(image) if image&.new_record?
    @result.failed += 1
    @out.puts "FAILED #{label} (#{url}): #{e.message}"
  end

  def skip(message)
    @result.skipped += 1
    @out.puts "skipped #{message}"
  end

  def download(url)
    uri = URI.parse(url)
    raise DownloadError, "not an http(s) URL" unless uri.is_a?(URI::HTTP)

    too_large = ->(bytes) { raise DownloadError, "larger than 5 MB" if bytes && bytes > ProductImage::MAX_FILE_SIZE }
    io = uri.open(open_timeout: 5, read_timeout: 20, redirect: true,
                  content_length_proc: too_large, progress_proc: too_large)
    [ io, io.content_type ]
  rescue URI::InvalidURIError, OpenURI::HTTPError, SocketError, Timeout::Error, SystemCallError => e
    raise DownloadError, e.message
  end

  def filename_for(url, content_type)
    extension = { "image/png" => "png", "image/webp" => "webp" }.fetch(content_type, "jpg")
    base = File.basename(URI.parse(url).path.to_s, ".*").parameterize.presence || "photo"
    "#{base.first(60)}.#{extension}"
  rescue URI::InvalidURIError
    "photo.#{extension}"
  end
end
