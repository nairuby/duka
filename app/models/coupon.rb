# A discount code customers enter at checkout (#239).
#
# All amounts (value for fixed_amount, min_order_amount, max_discount_amount)
# are in KES, the catalogue currency; the cart converts the discount for display
# like any other price. All the rules live here: #rejection_reason says why a
# cart can't use the code, #discount_for says how much it takes off.
# == Schema Information
#
# Table name: coupons
#
#  id                  :uuid             not null, primary key
#  active              :boolean          default(TRUE), not null
#  applies_to_category :string
#  code                :string           not null
#  discount_type       :string           not null
#  expires_at          :datetime
#  max_discount_amount :decimal(10, 2)
#  min_order_amount    :decimal(10, 2)
#  starts_at           :datetime
#  usage_count         :integer          default(0), not null
#  usage_limit         :integer
#  value               :decimal(10, 2)   not null
#  created_at          :datetime         not null
#  updated_at          :datetime         not null
#
# Indexes
#
#  index_coupons_on_code  (code) UNIQUE
#
class Coupon < ApplicationRecord
  DISCOUNT_TYPES = %w[percentage fixed_amount].freeze

  # Reported (not raised) when a paid order uses a coupon whose limit ran out meanwhile
  class LimitExceeded < StandardError; end

  has_many :orders, dependent: :nullify

  normalizes :code, with: ->(code) { code.to_s.strip.upcase }

  validates :code, presence: true, uniqueness: true, length: { maximum: 40 },
                   format: { with: /\A[A-Z0-9_-]+\z/, message: "can only use letters, numbers, - and _" }
  validates :discount_type, inclusion: { in: DISCOUNT_TYPES }
  validates :value, numericality: { greater_than: 0 }
  validates :value, numericality: { less_than_or_equal_to: 100 }, if: :percentage?
  validates :min_order_amount, :max_discount_amount, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :usage_limit, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :applies_to_category, inclusion: { in: Product::CATEGORIES }, allow_blank: true
  validate :expires_after_start

  scope :currently_active, -> {
    where(active: true)
      .where("starts_at IS NULL OR starts_at <= ?", Time.current)
      .where("expires_at IS NULL OR expires_at > ?", Time.current)
  }
  scope :expired, -> { where(expires_at: ..Time.current) }

  # Case-insensitive lookup ("rubyconf" finds RUBYCONF)
  def self.for_code(code)
    normalized = normalize_value_for(:code, code)
    normalized.present? ? find_by(code: normalized) : nil
  end

  def percentage?
    discount_type == "percentage"
  end

  def used_up?
    usage_limit.present? && usage_count >= usage_limit
  end

  # Why these cart items can't use the code, or nil when they can.
  # items: cart items (anything with #product, #subtotal in KES)
  def rejection_reason(items, at: Time.current)
    return "This code is no longer active." unless active?
    return "This code isn't valid yet." if starts_at && at < starts_at
    return "This code has expired." if expires_at && at >= expires_at
    return "This code has been fully used." if used_up?
    if applies_to_category.present? && eligible_subtotal(items).zero?
      return "This code only applies to #{applies_to_category.downcase}."
    end
    if min_order_amount.present? && subtotal_of(items) < min_order_amount
      return "Spend at least KES #{format_kes(min_order_amount)} to use this code."
    end

    nil
  end

  def applicable?(items, at: Time.current)
    rejection_reason(items, at: at).nil?
  end

  # Discount in KES for these items: never more than what it applies to, so a
  # coupon can't make a total negative
  def discount_for(items)
    eligible = eligible_subtotal(items)
    amount = percentage? ? eligible * value / 100 : value
    amount = [ amount, max_discount_amount ].min if percentage? && max_discount_amount.present?
    [ amount, eligible ].min.round(2)
  end

  # Counts one use, unless the limit was reached in the meantime. Returns false
  # when it was (the order is honoured anyway: the customer may already have paid).
  def redeem!
    Coupon.where(id: id)
          .where("usage_limit IS NULL OR usage_count < usage_limit")
          .update_all("usage_count = usage_count + 1") == 1
  end

  # Gives back one use (an order that used the code was cancelled)
  def release!
    Coupon.where(id: id).where("usage_count > 0").update_all("usage_count = usage_count - 1")
  end

  def summary
    amount = percentage? ? "#{value.to_s.sub(/\.0+\z/, '')}% off" : "KES #{format_kes(value)} off"
    applies_to_category.present? ? "#{amount} #{applies_to_category.downcase}" : amount
  end

  private

  def eligible_subtotal(items)
    eligible = applies_to_category.present? ? items.select { |item| item.product&.category == applies_to_category } : items
    subtotal_of(eligible)
  end

  def subtotal_of(items)
    items.sum { |item| item.subtotal.to_d }
  end

  def format_kes(amount)
    ActiveSupport::NumberHelper.number_to_delimited(amount.to_d.round(2).to_s.sub(/\.0+\z/, ""))
  end

  def expires_after_start
    return unless starts_at && expires_at && expires_at <= starts_at

    errors.add(:expires_at, "must be after the start")
  end
end
