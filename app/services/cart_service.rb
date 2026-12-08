class CartService
  # Raised when a cart quantity is more than the variant has in stock. Its
  # message is safe to show to the customer.
  class OutOfStockError < StandardError; end

  attr_reader :session_id, :coupon_code

  # coupon_code: the code the customer applied (kept in the session)
  def initialize(session_id, coupon_code: nil)
    @session_id = session_id
    @coupon_code = coupon_code.presence
  end

  def items
    @items ||= CartItem.where(session_id: session_id).includes(:variant, product: { product_images: { file_attachment: :blob } }).order(created_at: :desc)
  end

  def add_item(product_id, variant_id: nil, quantity: 1)
    item = CartItem.find_or_initialize_by(
      session_id: session_id,
      product_id: product_id,
      variant_id: variant_id
    )

    new_quantity = item.persisted? ? item.quantity + quantity : quantity

    # Check stock availability
    if variant_id.present?
      variant = Variant.find(variant_id)
      if new_quantity > variant.stock_quantity
        raise OutOfStockError, "Only #{variant.stock_quantity} items available in stock"
      end
    end

    item.quantity = new_quantity
    item.save!
    item
  end

  def update_quantity(cart_item_id, quantity)
    item = items.find(cart_item_id)

    if quantity > 0
      # Check stock availability
      if item.variant_id.present?
        variant = Variant.find(item.variant_id)
        if quantity > variant.stock_quantity
          raise OutOfStockError, "Only #{variant.stock_quantity} items available in stock"
        end
      end

      item.update!(quantity: quantity)
    else
      item.destroy!
    end
    item
  end

  def remove_item(cart_item_id)
    item = items.find(cart_item_id)
    item.destroy!
  end

  def clear
    items.destroy_all
  end

  def total_items
    items.sum(:quantity)
  end

  def subtotal
    items.sum(&:subtotal)
  end

  # The applied coupon, when it exists and this cart can use it
  def coupon
    return @coupon if defined?(@coupon)

    found = Coupon.for_code(coupon_code)
    @coupon = found&.applicable?(items) ? found : nil
  end

  # Why the applied code doesn't work for this cart (nil when it does, or none applied)
  def coupon_error
    return if coupon_code.blank? || coupon

    Coupon.for_code(coupon_code)&.rejection_reason(items) || "That code isn't valid."
  end

  # Discount in KES (0 without a usable coupon)
  def discount
    coupon ? coupon.discount_for(items) : 0
  end

  def total
    [ subtotal - discount, 0 ].max
  end

  def empty?
    items.empty?
  end

  # Cart items whose quantity is more than their variant has in stock right now
  def stock_shortages
    items.select { |item| item.variant && item.quantity > item.variant.reload.stock_quantity }
  end

  def currency
    # Prefer Current.currency if available, then product's currency, then default KES
    Current.currency || items.first&.product&.currency || "KES"
  end

  def suggested_products(limit: 4)
    return Product.with_images.order("RANDOM()").limit(limit) if empty?

    # Get products from same categories as cart items
    categories = items.map { |item| item.product.category }.compact.uniq
    product_ids = items.pluck(:product_id)

    Product.with_images.where(category: categories)
           .where.not(id: product_ids)
           .order("RANDOM()")
           .limit(limit)
  end
end
