# == Schema Information
#
# Table name: products
#
#  id          :uuid             not null, primary key
#  category    :string
#  currency    :string
#  description :text
#  image_url   :string
#  name        :string
#  price       :decimal(10, 2)
#  created_at  :datetime         not null
#  updated_at  :datetime         not null
#
# Indexes
#
#  index_products_on_category  (category)
#
class Product < ApplicationRecord
  include Sluggable

  has_many :variants, dependent: :destroy
  # Uploaded photos, main image first (#240). The legacy image_url column is
  # still used as a fallback until every product's photos have been moved over.
  has_many :product_images, -> { ordered }, dependent: :destroy, inverse_of: :product

  # /products/heritage-ruby-tee. The slug is set once from the name and kept if
  # the product is renamed, so shared links don't break.
  friendly_slug_scope to_slug: :name

  CATEGORIES = %w[Shirts Hoodies Hats Bags Mugs Stickers Accessories].freeze

  validates :name, presence: true
  validates :price, presence: true, numericality: { greater_than: 0 }
  # Prices are always entered in KES; the storefront converts them for display.
  # (Prices are converted *from* KES everywhere, so any other code would be wrong.)
  attribute :currency, :string, default: CurrencyConverter::BASE_CURRENCY
  validates :currency, inclusion: { in: [ CurrencyConverter::BASE_CURRENCY ],
                                    message: "must be #{CurrencyConverter::BASE_CURRENCY}: enter prices in KES, the store converts them for display" }
  validates :category, inclusion: { in: CATEGORIES }, allow_nil: true

  scope :by_category, ->(category) { where(category: category) }
  # Preloads uploaded images for listings (avoids a query per product card)
  scope :with_images, -> { includes(product_images: { file_attachment: :blob }) }

  # Uploaded images in display order
  def gallery_images
    product_images.select { |image| image.file.attached? }
  end

  # The main image, or nil when nothing has been uploaded yet
  def primary_image
    gallery_images.first
  end

  def should_generate_new_friendly_id?
    slug.blank?
  end
end
