class Avo::Resources::Product < Avo::BaseResource
  self.title = :name
  # Product URLs use friendly_id slugs; Avo links with to_param, so look up by slug (or id)
  self.find_record_method = -> {
    id.is_a?(Array) ? query.where(id: id).or(query.where(slug: id)) : query.friendly.find(id)
  }
  self.includes = [ :variants ]

  self.search = {
    query: -> { query.where("name ILIKE ? OR description ILIKE ?", "%#{q}%", "%#{q}%") }
  }

  def fields
    field :id, as: :id, link_to_record: true
    field :name, as: :text, required: true, sortable: true
    field :description, as: :textarea, rows: 4
    field :price, as: :number, required: true, min: 0, step: 0.01, sortable: true,
      help: "In #{CurrencyConverter::BASE_CURRENCY}. The store converts it for customers who choose another currency."
    field :currency, as: :select,
      options: { CurrencyConverter::BASE_CURRENCY => CurrencyConverter::BASE_CURRENCY },
      default: CurrencyConverter::BASE_CURRENCY,
      required: true
    field :category, as: :select,
      options: Product::CATEGORIES.map { |c| [ c, c ] }.to_h,
      include_blank: "Select Category",
      filterable: true,
      sortable: true
    field :image_url, as: :text,
      help: "Legacy: only used while the product has no uploaded photos. Upload photos under \"Product images\" instead."
    field :product_images, as: :has_many, show_on: :show
    field :variants, as: :has_many, show_on: :show
    field :created_at, as: :date_time, sortable: true, hide_on: [ :new, :edit ]
    field :updated_at, as: :date_time, sortable: true, hide_on: [ :new, :edit ]
  end

  def filters
    filter Avo::Filters::CategoryFilter
  end
end
