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

  def should_generate_new_friendly_id?
    slug.blank?
  end
end
