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

    order.with_lock do
      if order.payment_status == "paid"
        # Usually the STK Query reconciliation job settled it first. Keep the
        # callback for the audit trail and fill in the receipt it couldn't get,
        # without confirming again (no second email or cart clear).
        if succeeded
          record_callback(order, body, callback, metadata, succeeded)
          backfill_receipt(order, metadata["MpesaReceiptNumber"])
        end
        return render json: { message: "Already processed" }, status: :ok
      end

      record_callback(order, body, callback, metadata, succeeded)

      # A failure for an earlier prompt mustn't fail the retry now in progress
      superseded = order.quikk_request_id != checkout_request_id
      if !succeeded && superseded
        return render json: { message: "Superseded" }, status: :ok
      end

      if succeeded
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

    Order.find_by(quikk_request_id: checkout_request_id) ||
      PaymentTransaction.find_by(transaction_type: "stk_push", external_reference: checkout_request_id)&.order
  end

  def record_callback(order, body, callback, metadata, succeeded)
    order.payment_transactions.create!(
      transaction_type: "callback",
      status: succeeded ? "success" : "failed",
      amount: metadata["Amount"].presence || order.total,
      phone_number: metadata["PhoneNumber"].present? ? metadata["PhoneNumber"].to_s : order.phone,
      external_reference: callback["CheckoutRequestID"],
      raw_response: body,
      error_message: callback["ResultDesc"]
    )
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
