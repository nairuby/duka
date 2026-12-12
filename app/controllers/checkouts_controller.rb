class CheckoutsController < ApplicationController
  before_action :ensure_cart_not_empty, only: [ :new, :create, :apply_coupon, :remove_coupon ]

  def new
    @order = Order.new(
      email: current_user&.email,
      shipping_country: "Kenya",
      currency: "KES"
    )
  end

  def create
    shortages = current_cart.stock_shortages
    if shortages.any?
      return redirect_to cart_path, alert: stock_shortage_message(shortages)
    end

    # The applied code may have expired or run out since it was applied
    if (coupon_error = current_cart.coupon_error)
      session.delete(:coupon_code)
      @order = Order.new(checkout_params)
      @coupon_alert = "Your code was removed: #{coupon_error}"
      return render :new, status: :unprocessable_content
    end

    @order = Order.create_from_cart(
      current_cart,
      current_user,
      checkout_params
    )

    if @order.persisted?
      # Store order ID in session for payment processing
      session[:pending_order_id] = @order.id
      # The order keeps the code and discount; a new checkout starts without one
      session.delete(:coupon_code)

      # Redirect to payment selection
      redirect_to payment_checkout_path, notice: "Order created successfully. Please select payment method."
    else
      flash.now[:alert] = "There was an error creating your order."
      render :new, status: :unprocessable_content
    end
  end

  # POST /checkout/apply_coupon (from the order summary's Turbo Frame, so the
  # shipping details already typed stay put)
  def apply_coupon
    coupon = Coupon.for_code(params[:coupon_code])
    reason = coupon ? coupon.rejection_reason(current_cart.items) : "That code isn't valid."

    if reason
      session.delete(:coupon_code)
      flash[:coupon_alert] = reason
    else
      session[:coupon_code] = coupon.code
      flash[:coupon_notice] = "#{coupon.code} applied: #{coupon.summary}."
    end
    redirect_to new_checkout_path
  end

  # DELETE /checkout/remove_coupon
  def remove_coupon
    session.delete(:coupon_code)
    flash[:coupon_notice] = "Code removed."
    redirect_to new_checkout_path
  end

  def payment
    @order = Order.find(session[:pending_order_id])
    @payment_methods = Order.enabled_payment_methods
  rescue ActiveRecord::RecordNotFound
    redirect_to cart_path, alert: "Order not found. Please try again."
  end

  def process_payment
    @order = Order.find(session[:pending_order_id])
    payment_method = params[:payment_method].to_s

    # The page only offers enabled methods, but the request can name any
    unless Order.payment_method_enabled?(payment_method)
      return redirect_to payment_checkout_path, alert: "Please select a valid payment method."
    end

    if @order.payment_method == "mpesa" &&
        (@order.payment_status == "pending" || @order.payment_status == "started") &&
        @order.updated_at > 2.minutes.ago
      return redirect_to mpesa_status_checkout_path(id: @order.id), alert: "A payment is already in progress for this order."
    end

    case payment_method
    when "cash_on_delivery"
      # Mark as cash on delivery
      @order.update(payment_method: "cash_on_delivery")
      @order.confirm!
      clear_cart
      redirect_to order_confirmation_path(@order), notice: "Order confirmed! Pay on delivery."
    when "mpesa"
      initiate_mpesa_payment
    end
  rescue ActiveRecord::RecordNotFound
    redirect_to cart_path, alert: "Order not found. Please try again."
  end

  def mpesa_status
    @order = Order.find(params[:id])
    @payment = @order.payment_transactions.by_type("stk_push").recent.first

    # Reconciliation for a lost callback is handled out-of-band by
    # Mpesa::VerifyPaymentJob polling Daraja's STK Query endpoint — see
    # docs/DARAJA_SETUP.md. Nothing to trigger from this action.

    respond_to do |format|
      format.html
      format.json { render json: { status: @order.payment_status, payment_status: @payment&.status } }
    end
  end

  def confirmation
    @order = Order.find(params[:id])
    # Clear cart for any terminal payment state, not just "paid"
    if @order.payment_status == "paid" || @order.payment_method == "cash_on_delivery"
      clear_cart
    end
  rescue ActiveRecord::RecordNotFound
    redirect_to root_path, alert: "Order not found."
  end

  private

  def initiate_mpesa_payment
    phone = params[:mpesa_phone]
    if phone.blank?
      return redirect_to payment_checkout_path, alert: "Please provide an M-Pesa phone number."
    end

    @order.update!(
      payment_method: "mpesa",
      payment_status: "started",
      payment_initiated_at: Time.current,
      # Forget the previous prompt's request id: until ChargeJob stores the new
      # one, an old VerifyPaymentJob chain must not match (and fail or time out)
      # this attempt. A late callback for the old prompt is still found through
      # its stk_push payment transaction.
      quikk_request_id: nil
    )

    Mpesa::ChargeJob.perform_later(@order.id, phone)
    redirect_to mpesa_status_checkout_path(id: @order.id)
  rescue => e
    Rails.logger.error("M-Pesa Initiation Error: #{e.message}")
    redirect_to payment_checkout_path, alert: "An error occurred while initiating M-Pesa payment."
  end

  def checkout_params
    params.require(:order).permit(
      :email,
      :phone,
      :shipping_name,
      :shipping_address,
      :shipping_city,
      :shipping_postal_code,
      :shipping_country,
      :notes
    )
  end

  def ensure_cart_not_empty
    if current_cart.empty?
      redirect_to cart_path, alert: "Your cart is empty. Add some products first!"
    end
  end

  def stock_shortage_message(shortages)
    details = shortages.map do |item|
      "#{item.product.name} (#{item.variant.size} / #{item.variant.color}): only #{item.variant.stock_quantity} left"
    end
    "Some items no longer have enough stock. Please update your cart: #{details.join('; ')}."
  end

  def clear_cart
    current_cart.clear
    session.delete(:cart_id)
    session.delete(:pending_order_id)
  end
end
