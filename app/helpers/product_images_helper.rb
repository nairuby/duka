# The one place product images are rendered from (#240). Uses the uploaded
# images first, then the legacy image_url column, then the ARC logo, so pages
# keep working while photos are moved over.
module ProductImagesHelper
  FALLBACK_IMAGE = "arc_logo_coloured.png"

  # Whether there's a real photo to show (uploaded or legacy URL)
  def product_image?(product)
    product.primary_image.present? || product.image_url.present?
  end

  # <img> for the product's main image (or the given one) at :thumb, :card or
  # :large. Lazy-loaded by default, with width/height so the page doesn't jump.
  def product_image_tag(product, size: :card, image: nil, **options)
    image ||= product.primary_image
    options = { alt: image&.alt.presence || product.name, loading: "lazy", decoding: "async" }.merge(options)

    if image
      pixels = ProductImage::SIZES.fetch(size)
      image_tag image.file.variant(size), width: pixels, height: pixels, **options
    else
      image_tag product.image_url.presence || FALLBACK_IMAGE, **options
    end
  end

  # Path of an image at a size, for JavaScript (gallery, variant switching)
  def product_image_path(image, size: :large)
    url_for(image.file.variant(size))
  end

  # Absolute URL of the main image, for link previews, JSON-LD and the sitemap
  def product_image_url(product, size: :large)
    product_image_urls(product, size: size).first
  end

  # Absolute URLs of every image (the main one first)
  def product_image_urls(product, size: :large)
    images = product.gallery_images
    return images.map { |image| polymorphic_url(image.file.variant(size)) } if images.any?
    return [ product.image_url ] if product.image_url.present?

    [ asset_url(FALLBACK_IMAGE) ]
  end

  # Variants for the product page's JavaScript, each with the photo of its
  # colour: an uploaded image tied to the variant, else its legacy image_url.
  # (Call .to_json in the view: Rails escapes <, > and & in JSON.)
  def product_variants_data(product, variants)
    images_by_variant = product.gallery_images.select(&:variant_id).group_by(&:variant_id)
    variants.map do |variant|
      image = images_by_variant[variant.id]&.first
      variant.as_json(only: %i[id size color stock_quantity sku]).merge(
        "image_id" => image&.id,
        "image_url" => image ? product_image_path(image) : variant.image_url.presence
      )
    end
  end
end
