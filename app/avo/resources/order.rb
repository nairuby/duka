class Avo::Resources::Order < Avo::BaseResource
  self.title = :order_number
  self.includes = [ :user, :order_items ]

  self.search = {
    query: -> { query.where("order_number ILIKE ? OR email ILIKE ? OR phone ILIKE ?", "%#{q}%", "%#{q}%", "%#{q}%") }
  }

  def fields
    field :id, as: :id, link_to_record: true
    field :order_number, as: :text, sortable: true, link_to_record: true
    field :user, as: :belongs_to, searchable: true
    field :email, as: :text, sortable: true
    field :phone, as: :text

    field :status, as: :select,
      options: Order::STATUSES.map { |s| [ s.titleize, s ] }.to_h,
      filterable: true,
      sortable: true

    field :payment_status, as: :select,
      options: Order::PAYMENT_STATUSES.map { |s| [ s.titleize, s ] }.to_h,
      filterable: true,
      sortable: true

    field :payment_method, as: :select,
      options: Order::PAYMENT_METHODS.map { |m| [ m.titleize, m ] }.to_h,
      filterable: true

    field :payment_reference, as: :text
    field :checkout_request_id, as: :text, readonly: true, hide_on: [ :index ],
      help: "Daraja's CheckoutRequestID for the latest STK push"

    field :subtotal, as: :number, sortable: true, format_using: -> { number_to_currency(value, unit: record.currency + " ") }
    field :discount_total, as: :number, readonly: true, format_using: -> { number_to_currency(value, unit: record.currency + " ") }
    field :coupon_code, as: :text, readonly: true
    field :coupon, as: :belongs_to, readonly: true, hide_on: [ :index ]
    field :amount_due_kes, as: :number, readonly: true, hide_on: [ :index ], help: "What M-Pesa is asked for, in whole KES"
    field :shipping_cost, as: :number, format_using: -> { number_to_currency(value, unit: record.currency + " ") }
    field :total, as: :number, sortable: true, format_using: -> { number_to_currency(value, unit: record.currency + " ") }
    field :currency, as: :text

    field :shipping_name, as: :text
    field :shipping_address, as: :textarea, hide_on: [ :index ]
    field :shipping_city, as: :text
    field :shipping_postal_code, as: :text, hide_on: [ :index ]
    field :shipping_country, as: :text

    field :notes, as: :textarea, hide_on: [ :index ]
    field :oversold, as: :boolean, readonly: true,
      help: "Set when the order needed more stock than was left at confirmation. Check the order items and contact the customer."
    field :stock_deducted_at, as: :date_time, readonly: true, hide_on: [ :index, :new, :edit ]
    field :payment_review_required, as: :boolean,
      help: "Set when M-Pesa reported a successful payment for the wrong amount, or none. " \
            "The order wasn't marked paid: compare the amounts below with the M-Pesa statement, then clear this."
    field :mpesa_expected, as: :number, name: "M-Pesa expected (KES)", only_on: :show, help: "What the latest STK push asked for, in KES" do
      callback = record.last_mpesa_callback
      callback ? callback.expected_amount : record.amount_due_kes
    end
    field :mpesa_paid, as: :number, name: "M-Pesa paid (KES)", only_on: :show, help: "What the latest M-Pesa callback reports was paid, in KES" do
      record.last_mpesa_callback&.amount
    end

    field :order_items, as: :has_many, show_on: :show
    field :payment_transactions, as: :has_many, show_on: :show

    field :created_at, as: :date_time, sortable: true, hide_on: [ :new, :edit ]
    field :updated_at, as: :date_time, sortable: true, hide_on: [ :new, :edit ]
  end

  def filters
    filter Avo::Filters::OrderStatusFilter
    filter Avo::Filters::PaymentStatusFilter
  end
end
