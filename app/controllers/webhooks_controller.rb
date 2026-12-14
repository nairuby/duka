class WebhooksController < ApplicationController
  skip_before_action :verify_authenticity_token

  # Daraja's STK callback. Like Quikk, Safaricom does not sign this request —
  # the endpoint is protected the same way: only a callback that resolves to
  # an order we actually initiated (via CheckoutRequestID) can touch anything.
  def mpesa
    body = JSON.parse(request.raw_post.presence || "{}")
    callback = body.dig("Body", "stkCallback") || {}
    checkout_request_id = callback["CheckoutRequestID"]

    Rails.logger.info("Daraja Webhook Payload: #{callback.inspect}")

    order = find_order(checkout_request_id)

    if order.nil?
      Rails.logger.error("Order not found for Daraja callback: CheckoutRequestID=#{checkout_request_id}")
      return render json: { message: "Order not found" }, status: :not_found
    end

    result_code = callback["ResultCode"]
    metadata = extract_metadata(callback)
    succeeded = result_code.to_s == "0"
    # A success only counts if M-Pesa took what we asked for (#257)
    amount_problem = succeeded ? amount_problem(order, checkout_request_id, metadata) : nil

    order.with_lock do
      if order.payment_status == "paid"
        # Usually the STK Query reconciliation job settled it first. Keep the
        # callback for the audit trail and fill in the receipt it couldn't get,
        # without confirming again (no second email or cart clear).
        if succeeded
          record_callback(order, body, callback, metadata, amount_problem)
          if amount_problem
            flag_for_review(order, amount_problem)
          else
            backfill_receipt(order, metadata["MpesaReceiptNumber"])
          end
        end
        return render json: { message: "Already processed" }, status: :ok
      end

      record_callback(order, body, callback, metadata, amount_problem)

      # A failure for an earlier prompt mustn't fail the retry now in progress
      superseded = order.checkout_request_id != checkout_request_id
      if (!succeeded || amount_problem) && superseded
        flag_for_review(order, amount_problem) if amount_problem
        return render json: { message: "Superseded" }, status: :ok
      end

      if amount_problem
        # Not paid: no confirmation, email or stock. An admin sorts it out.
        flag_for_review(order, amount_problem)
        order.update!(payment_status: "failed")
      elsif succeeded
        order.mark_as_paid!(metadata["MpesaReceiptNumber"])
      else
        order.update!(payment_status: "failed")
      end
    end

    render json: { message: "OK" }, status: :ok
  rescue JSON::ParserError
    Rails.logger.warn("Unparseable Daraja callback body from IP: #{request.remote_ip}")
    render json: { error: "Bad Request" }, status: :bad_request
  end

  private

  # The order's current request id, or an earlier one if the customer retried
  # after a timeout and the first prompt was paid late.
  def find_order(checkout_request_id)
    return nil if checkout_request_id.blank?

    Order.find_by(checkout_request_id: checkout_request_id) ||
      PaymentTransaction.find_by(transaction_type: "stk_push", external_reference: checkout_request_id)&.order
  end

  # amount_problem turns a successful callback into a failed transaction
  def record_callback(order, body, callback, metadata, amount_problem = nil)
    succeeded = callback["ResultCode"].to_s == "0" && amount_problem.nil?
    order.payment_transactions.create!(
      transaction_type: "callback",
      status: succeeded ? "success" : "failed",
      # What M-Pesa reports, or nothing: never stand in our own figure for it
      amount: metadata["Amount"].presence,
      phone_number: metadata["PhoneNumber"].present? ? metadata["PhoneNumber"].to_s : order.phone,
      external_reference: callback["CheckoutRequestID"],
      raw_response: body,
      error_message: amount_problem || callback["ResultDesc"]
    )
  end

  # Why a successful callback can't mark the order paid, or nil if it can.
  # The target is the amount the STK push for this CheckoutRequestID asked for
  # (Mpesa::ChargeJob records it), so a later change to the order can't move it.
  def amount_problem(order, checkout_request_id, metadata)
    expected = order.mpesa_amount_requested(checkout_request_id)
    reported = metadata["Amount"]
    return "Amount missing from successful callback: expected #{expected}" if reported.blank?

    paid = BigDecimal(reported.to_s, exception: false)
    return "Amount mismatch: expected #{expected}, got #{reported}" if paid.nil? || paid < expected

    nil
  end

  def flag_for_review(order, problem)
    Rails.logger.error("Daraja callback for order #{order.order_number} needs review: #{problem}")
    order.update!(payment_review_required: true)
  end

  def backfill_receipt(order, receipt)
    return if receipt.blank? || order.mpesa_receipt.present?

    order.update!(mpesa_receipt: receipt, payment_reference: receipt)
  end

  def extract_metadata(callback)
    items = callback.dig("CallbackMetadata", "Item") || []
    items.each_with_object({}) { |item, hash| hash[item["Name"]] = item["Value"] }
  end
end
