# One uploaded product photo (#240). Ordered by position (lowest first; the
# first is the product's main image), with alt text for screen readers and
# search engines, and optionally tied to a variant so choosing that colour shows it.
# == Schema Information
#
# Table name: product_images
#
#  id         :uuid             not null, primary key
#  alt_text   :string
#  position   :integer          default(0), not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  product_id :uuid             not null
#  variant_id :uuid
#
# Indexes
#
#  index_product_images_on_product_id               (product_id)
#  index_product_images_on_product_id_and_position  (product_id,position)
#  index_product_images_on_variant_id               (variant_id)
#
# Foreign Keys
#
#  fk_rails_...  (product_id => products.id) ON DELETE => cascade
#  fk_rails_...  (variant_id => variants.id) ON DELETE => nullify
#
class ProductImage < ApplicationRecord
  CONTENT_TYPES = %w[image/jpeg image/png image/webp].freeze
  MAX_FILE_SIZE = 5.megabytes
  MAX_PER_PRODUCT = 10
  # Bounding-box sizes, in pixels, used for width/height attributes.
  # :thumb is cropped square; :card and :large keep the whole image.
  SIZES = { thumb: 150, card: 600, large: 1600 }.freeze

  belongs_to :product, touch: true
  belongs_to :variant, optional: true

  has_one_attached :file do |attachable|
    attachable.variant :thumb, resize_to_fill: [ 150, 150 ], format: :webp
    attachable.variant :card, resize_to_limit: [ 600, 600 ], format: :webp
    attachable.variant :large, resize_to_limit: [ 1600, 1600 ], format: :webp
  end

  validates :position, numericality: { only_integer: true }
  validates :alt_text, length: { maximum: 200 }
  validate :file_is_an_acceptable_image
  validate :within_product_limit, on: :create
  validate :variant_belongs_to_product

  scope :ordered, -> { order(:position, :created_at) }

  def alt
    alt_text.presence || product&.name.to_s
  end

  private

  def file_is_an_acceptable_image
    return errors.add(:file, "must be attached") unless file.attached?

    unless CONTENT_TYPES.include?(file.blob.content_type)
      errors.add(:file, "must be a JPEG, PNG or WebP image")
    end
    if file.blob.byte_size > MAX_FILE_SIZE
      errors.add(:file, "must be smaller than #{MAX_FILE_SIZE / 1.megabyte} MB")
    end
  end

  def within_product_limit
    return unless product && product.product_images.where.not(id: id).count >= MAX_PER_PRODUCT

    errors.add(:base, "A product can have at most #{MAX_PER_PRODUCT} images")
  end

  def variant_belongs_to_product
    return if variant.nil? || variant.product_id == product_id

    errors.add(:variant, "must belong to the same product")
  end
end
