class Avo::Resources::Coupon < Avo::BaseResource
  self.title = :code
  self.default_sort_column = :created_at
  self.search = {
    query: -> { query.where("code ILIKE ?", "%#{q}%") }
  }

  def fields
    field :id, as: :id, hide_on: [ :index ]
    field :code, as: :text, required: true, sortable: true, link_to_record: true,
      help: "Customers type this at checkout. Not case-sensitive; saved in capitals."
    field :active, as: :boolean, sortable: true, help: "Untick to switch the code off without deleting it."
    field :discount_type, as: :select, required: true,
      options: { "Percentage off" => "percentage", "Fixed amount off (KES)" => "fixed_amount" }
    field :value, as: :number, required: true, min: 0, step: 0.01,
      help: "Percentage (1–100), or the amount in KES for a fixed discount."
    field :max_discount_amount, as: :number, min: 0, step: 0.01, hide_on: [ :index ],
      help: "Optional cap in KES for percentage codes."
    field :min_order_amount, as: :number, min: 0, step: 0.01, hide_on: [ :index ],
      help: "Optional minimum cart subtotal in KES."
    field :applies_to_category, as: :select, include_blank: "All products",
      options: Product::CATEGORIES.map { |c| [ c, c ] }.to_h,
      help: "Optional: only products in this category are discounted."
    field :starts_at, as: :date_time, hide_on: [ :index ], help: "Optional."
    field :expires_at, as: :date_time, sortable: true, help: "Optional. The code stops working at this time."
    field :usage_limit, as: :number, min: 1, help: "Optional total number of paid or confirmed orders."
    field :usage_count, as: :number, readonly: true, sortable: true, hide_on: [ :new ],
      help: "Paid or confirmed orders that used this code."
    field :orders, as: :has_many, show_on: :show
    field :created_at, as: :date_time, sortable: true, hide_on: [ :new, :edit ]
  end

  def filters
    filter Avo::Filters::CouponStatusFilter
  end
end
