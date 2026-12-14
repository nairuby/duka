# == Schema Information
#
# Table name: orders
#
#  id                      :uuid             not null, primary key
#  amount_due_kes          :integer
#  billing_address         :jsonb
#  coupon_code             :string
#  coupon_redeemed_at      :datetime
#  currency                :string           default("KES")
#  discount_total          :decimal(10, 2)   default(0.0), not null
#  email                   :string
#  mpesa_receipt           :string
#  notes                   :text
#  order_number            :string
#  oversold                :boolean          default(FALSE), not null
#  payment_completed_at    :datetime
#  payment_initiated_at    :datetime
#  payment_method          :string
#  payment_reference       :string
#  payment_review_required :boolean          default(FALSE), not null
#  payment_status          :string           default("pending")
#  payment_timeout_at      :datetime
#  phone                   :string
#  session_token           :string
#  shipping_address        :jsonb
#  shipping_city           :string
#  shipping_cost           :decimal(10, 2)   default(0.0)
#  shipping_country        :string           default("Kenya")
#  shipping_name           :string
#  shipping_postal_code    :string
#  status                  :string           default("cart"), not null
#  stock_deducted_at       :datetime
#  subtotal                :decimal(10, 2)
#  total                   :decimal(10, 2)   default(0.0), not null
#  user_email              :string
#  created_at              :datetime         not null
#  updated_at              :datetime         not null
#  checkout_request_id     :string
#  coupon_id               :uuid
#  user_id                 :uuid
#
# Indexes
#
#  index_orders_on_checkout_request_id  (checkout_request_id)
#  index_orders_on_coupon_id            (coupon_id)
#  index_orders_on_email                (email)
#  index_orders_on_order_number         (order_number) UNIQUE
#  index_orders_on_payment_status       (payment_status)
#  index_orders_on_session_token        (session_token)
#  index_orders_on_status               (status)
#  index_orders_on_user_id              (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (coupon_id => coupons.id) ON DELETE => nullify
#  fk_rails_...  (user_id => users.id)
#
class Order < ApplicationRecord
  # Raised (and reported, not thrown) when an order needs more stock than is left
  class OversoldError < StandardError; end

  belongs_to :user, optional: true
  belongs_to :coupon, optional: true
  has_many :order_items, dependent: :destroy
  has_many :payment_transactions, dependent: :destroy

  # Status constants
  STATUSES = %w[pending confirmed processing shipped delivered cancelled].freeze
  PAYMENT_STATUSES = %w[pending paid failed refunded started timed_out].freeze
  PAYMENT_METHODS = %w[card cash_on_delivery mpesa bank_transfer].freeze
  # Methods checkout can actually process. Card isn't built and bank transfers
  # were withdrawn, so neither can be enabled by configuration alone.
  CHECKOUT_PAYMENT_METHODS = %w[mpesa cash_on_delivery].freeze

  # Validations
  validates :order_number, presence: true, uniqueness: true
  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :phone, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :payment_status, inclusion: { in: PAYMENT_STATUSES }
  validates :payment_method, inclusion: { in: PAYMENT_METHODS }, allow_nil: true
  validates :subtotal, :total, presence: true, numericality: { greater_than_or_equal_to: 0 }
  validates :shipping_cost, numericality: { greater_than_or_equal_to: 0 }
  validates :shipping_name, :shipping_address, :shipping_city, :shipping_country, presence: true
  validate :payment_method_not_bank_transfer, on: :create

  # Callbacks
  before_validation :generate_order_number, on: :create
  before_save :calculate_total

  # Scopes
  scope :recent, -> { order(created_at: :desc) }
  scope :by_status, ->(status) { where(status: status) }
  scope :pending_payment, -> { where(payment_status: "pending") }
  scope :paid, -> { where(payment_status: "paid") }

  # The methods offered at checkout: config.x.payment_methods (see
  # config/application.rb), limited to the ones checkout can process
  def self.enabled_payment_methods
    CHECKOUT_PAYMENT_METHODS & Array(Rails.configuration.x.payment_methods).map(&:to_s)
  end

  def self.payment_method_enabled?(method)
    enabled_payment_methods.include?(method.to_s)
  end

  def self.create_from_cart(cart, user, checkout_params)
    transaction do
      target_currency = cart.currency || Current.currency || "KES"

      order = new(
        user: user,
        email: checkout_params[:email],
        phone: checkout_params[:phone],
        shipping_name: checkout_params[:shipping_name],
        shipping_address: checkout_params[:shipping_address],
        shipping_city: checkout_params[:shipping_city],
        shipping_postal_code: checkout_params[:shipping_postal_code],
        shipping_country: checkout_params[:shipping_country].presence || "Kenya",
        notes: checkout_params[:notes],
        currency: target_currency,
        session_token: cart.session_id,
        status: "pending",
        payment_status: "pending"
      )

      # Create order items from cart
      cart.items.each do |cart_item|
        # Convert product price to target currency
        price_in_target_currency = CurrencyConverter.convert(cart_item.product.price, "KES", target_currency)
        subtotal_in_target_currency = CurrencyConverter.convert(cart_item.subtotal, "KES", target_currency)

        order.order_items.build(
          product: cart_item.product,
          variant: cart_item.variant,
          quantity: cart_item.quantity,
          price: price_in_target_currency,
          subtotal: subtotal_in_target_currency,
          product_name: cart_item.product.name,
          variant_details: cart_item.variant ? "#{cart_item.variant.size} / #{cart_item.variant.color}" : nil
        )
      end

      # Convert totals to target currency
      order.subtotal = CurrencyConverter.convert(cart.subtotal, "KES", target_currency)
      discount_kes = cart.discount
      if cart.coupon
        order.coupon = cart.coupon
        order.coupon_code = cart.coupon.code
        order.discount_total = CurrencyConverter.convert(discount_kes, "KES", target_currency)
      end

      # Shipping calculation (if strict 0.0, conversion is trivial, but good practice to handle)
      shipping_cost_value = calculate_shipping(order)
      # If shipping calculation ever returns non-zero in specific currency, we might need conversion here too.
      # For now, assuming calculate_shipping returns 0.0 or a value in base currency (if we change it later).
      # Since it's 0.0, we just assign it.
      order.shipping_cost = shipping_cost_value

      # What M-Pesa charges: computed in KES (not converted back from a display
      # currency) and rounded to whole shillings, as Daraja only takes integers
      order.amount_due_kes = [ (cart.subtotal - discount_kes + shipping_cost_value).round, 0 ].max

      order.save!

      order
    end
  end

  def self.calculate_shipping(order)
    # Simple shipping calculation - can be enhanced later
    if order.shipping_country == "Kenya"
      0.0 # Free shipping for now
      # if order.shipping_city&.downcase == "nairobi"
      #   200.0 # KES 200 for Nairobi
      # else
      #   500.0 # KES 500 for other Kenyan cities
      # end
    else
      0.0 # Free shipping for international too for now
      # 1500.0 # KES 1500 for international
    end
  end

  # payment_ref is the M-Pesa receipt when known. The STK Query reconciliation
  # path has none, so never overwrite a receipt we already have with nil.
  def mark_as_paid!(payment_ref = nil)
    update!(
      payment_status: "paid",
      mpesa_receipt: payment_ref || mpesa_receipt,
      payment_reference: payment_ref || payment_reference
    )
    confirm!
  end

  # Reconciliation gave up without a final answer from Safaricom. A late
  # successful callback can still mark the order paid.
  # request_id: only time out that STK push, not a newer retry.
  def mark_as_timed_out!(request_id = checkout_request_id)
    with_lock do
      next false unless payment_status == "started" && checkout_request_id == request_id

      update!(payment_status: "timed_out", payment_timeout_at: Time.current)
    end
  end

  # Confirms the order and takes its items out of stock. Runs its side effects
  # (stock, cart clear, email) only once, even if called again for the same order.
  def confirm!
    first_confirmation = false

    with_lock do
      first_confirmation = stock_deducted_at.nil?
      # Nothing has been paid yet for cash on delivery
      completed_at = payment_completed_at || (Time.current unless payment_method == "cash_on_delivery")
      update!(status: "confirmed", payment_completed_at: completed_at)
      if first_confirmation
        deduct_stock!
        redeem_coupon!
      end
    end
    return false unless first_confirmation

    CartService.new(session_token).clear if session_token.present?
    OrderMailer.confirmation(self).deliver_later
    true
  end

  def mark_as_failed!
    update!(payment_status: "failed")
  end

  # What the STK push with this CheckoutRequestID asked M-Pesa for, in whole
  # KES. Falls back to the amount due for a push recorded without one.
  def mpesa_amount_requested(request_id)
    push = payment_transactions.find_by(transaction_type: "stk_push", external_reference: request_id)
    push&.amount || amount_due_in_kes
  end

  # The latest STK callback, for comparing what was paid with what was asked
  def last_mpesa_callback
    payment_transactions.by_type("callback").recent.first
  end

  # Whole shillings to ask M-Pesa for. Orders from before amount_due_kes
  # existed are converted from their own currency (they may be in USD).
  def amount_due_in_kes
    amount_due_kes || CurrencyConverter.convert(total, currency.presence || "KES", "KES").round
  end

  def can_be_cancelled?
    %w[pending confirmed].include?(status) && payment_status != "paid"
  end

  def cancel!
    return false unless can_be_cancelled?

    with_lock do
      update!(status: "cancelled")
      restore_stock!
      release_coupon!
    end
    true
  end

  def can_retry_payment?
    %w[failed timed_out].include?(payment_status)
  end

  private

  # Takes each item out of stock. Variant rows are locked (in id order, to avoid
  # deadlocks) so two orders can't both take the last unit. An item that can't be
  # fully covered is not refused, since the customer may already have paid: the
  # order is flagged as oversold for an admin to resolve.
  def deduct_stock!
    shortfalls = []

    items = order_items.select(&:variant_id)
    variants = lock_variants(items)
    items.sort_by(&:variant_id).each do |item|
      variant = variants[item.variant_id]
      next unless variant

      deducted = [ variant.stock_quantity, item.quantity ].min
      variant.update!(stock_quantity: variant.stock_quantity - deducted)
      item.update!(stock_deducted_quantity: deducted)
      shortfalls << "#{item.product_name} (#{item.variant_details}): #{item.quantity - deducted} short" if deducted < item.quantity
    end

    update!(stock_deducted_at: Time.current, oversold: shortfalls.any?)
    report_oversold(shortfalls) if shortfalls.any?
  end

  # Puts back exactly what deduct_stock! took
  def restore_stock!
    return if stock_deducted_at.nil?

    items = order_items.select { |item| item.variant_id && item.stock_deducted_quantity.positive? }
    variants = lock_variants(items)
    items.sort_by(&:variant_id).each do |item|
      variant = variants[item.variant_id]
      next unless variant

      variant.update!(stock_quantity: variant.stock_quantity + item.stock_deducted_quantity)
      item.update!(stock_deducted_quantity: 0)
    end
    update!(stock_deducted_at: nil)
  end

  # Locks the items' variant rows in one query, in id order (so two orders
  # locking the same variants can't deadlock), keyed by id
  def lock_variants(items)
    Variant.where(id: items.map(&:variant_id).uniq).order(:id).lock.index_by(&:id)
  end

  def report_oversold(shortfalls)
    message = "Order #{order_number} oversold: #{shortfalls.join('; ')}"
    Rails.logger.warn(message)
    Rails.error.report(OversoldError.new(message), handled: true, context: { order_id: id })
  end

  def payment_method_not_bank_transfer
    if payment_method == "bank_transfer"
      errors.add(:payment_method, "Bank transfers are no longer supported")
    end
  end

  def generate_order_number
    self.order_number ||= "ORD-#{Time.current.strftime('%Y%m%d')}-#{SecureRandom.hex(4).upcase}"
  end

  def calculate_total
    self.total = [ (subtotal || 0) - (discount_total || 0) + (shipping_cost || 0), 0 ].max
  end

  # A cancelled order gives its coupon use back, if it counted as one
  def release_coupon!
    return if coupon.nil? || coupon_redeemed_at.nil?

    coupon.release!
    update!(coupon_redeemed_at: nil)
  end

  # Counts the coupon once, when the order is first confirmed (paid or cash on
  # delivery). Abandoned and failed orders never count.
  def redeem_coupon!
    return if coupon.nil?
    return update!(coupon_redeemed_at: Time.current) if coupon.redeem!

    message = "Coupon #{coupon_code} used past its limit by order #{order_number}"
    Rails.logger.warn(message)
    Rails.error.report(Coupon::LimitExceeded.new(message), handled: true, context: { order_id: id, coupon_id: coupon_id })
  end
end
