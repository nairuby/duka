# app/jobs/mpesa/verify_payment_job.rb
module Mpesa
  # Reconciliation fallback: polls Daraja's STK Push Query endpoint in case the
  # callback to /payments/mpesa/callback never arrives (server briefly down,
  # network blip, etc). The callback is still the primary/fast path — this
  # only acts on orders still stuck at "started".
  class VerifyPaymentJob < ApplicationJob
    queue_as :default

    MAX_ATTEMPTS = 6 # ~2 minutes of polling at 20s apart before giving up

    # checkout_request_id ties the job to one STK push: if the customer retried,
    # the order now has a newer request and this job's chain stops. (Optional
    # for jobs enqueued before it was added.)
    def perform(order_id, attempt = 1, checkout_request_id = nil)
      order = Order.find(order_id)
      return unless order.payment_status == "started" # callback already resolved it

      checkout_request_id ||= order.checkout_request_id
      return unless order.checkout_request_id == checkout_request_id # superseded by a retry

      response = Daraja::Client.new.stk_query(checkout_request_id)
      result_code = response["ResultCode"]

      if result_code.nil?
        # No ResultCode means Safaricom hasn't settled the transaction yet
        # (typically an errorCode like "500.001.1001 - transaction is being
        # processed"), not a real error — keep waiting.
        return retry_or_give_up(order, attempt, checkout_request_id)
      end

      record_query_transaction(order, response, result_code)

      order.with_lock do
        next unless order.payment_status == "started" && order.checkout_request_id == checkout_request_id

        if result_code.to_s == "0"
          # STK Query returns no amount, so there's nothing to check it against
          # (WebhooksController#mpesa does that for the callback). A success
          # here means the push we sent succeeded, and that push asked for the
          # amount ChargeJob recorded on its stk_push transaction (#257).
          order.mark_as_paid!(nil) # STK Query never returns the receipt; WebhooksController#mpesa backfills it if the callback arrives later
        else
          order.update!(payment_status: "failed")
        end
      end
    rescue ActiveRecord::RecordNotFound
      # order was removed; nothing to reconcile
    end

    private

    def retry_or_give_up(order, attempt, checkout_request_id)
      if attempt < MAX_ATTEMPTS
        self.class.set(wait: 20.seconds).perform_later(order.id, attempt + 1, checkout_request_id)
      else
        Rails.logger.warn("Mpesa::VerifyPaymentJob: gave up reconciling order #{order.id} after #{MAX_ATTEMPTS} query attempts")
        order.mark_as_timed_out!(checkout_request_id)
      end
    end

    def record_query_transaction(order, response, result_code)
      order.payment_transactions.create!(
        transaction_type: "query",
        status: result_code.to_s == "0" ? "success" : "failed",
        amount: order.mpesa_amount_requested(order.checkout_request_id),
        phone_number: order.phone,
        external_reference: order.checkout_request_id,
        raw_response: response,
        error_message: response["ResultDesc"]
      )
    end
  end
end
