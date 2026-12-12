require 'rails_helper'

RSpec.describe "Payments::MpesaCallback", type: :request do
  let!(:order) do
    Order.create!(
      email: "mpesa_callback_#{SecureRandom.hex(4)}@example.com",
      phone: "254712345678",
      status: "pending",
      payment_status: "started",
      total: 1000.0,
      subtotal: 1000.0,
      shipping_cost: 0.0,
      shipping_name: "Callback Test",
      shipping_address: "123 Test St",
      shipping_city: "Nairobi",
      shipping_country: "Kenya",
      currency: "KES",
      order_number: "ORD-#{SecureRandom.hex(4).upcase}",
      checkout_request_id: "ws_CO_191220191020363925"
    )
  end

  let(:json_headers) { { 'CONTENT_TYPE' => 'application/json' } }

  describe "POST /payments/mpesa/callback" do
    let(:success_payload) do
      {
        Body: {
          stkCallback: {
            MerchantRequestID: "29115-34620561-1",
            CheckoutRequestID: "ws_CO_191220191020363925",
            ResultCode: 0,
            ResultDesc: "The service request is processed successfully.",
            CallbackMetadata: {
              Item: [
                { Name: "Amount", Value: 1000.0 },
                { Name: "MpesaReceiptNumber", Value: "NLJ7RT61SV" },
                { Name: "TransactionDate", Value: 20260914102115 },
                { Name: "PhoneNumber", Value: 254712345678 }
              ]
            }
          }
        }
      }
    end

    it "marks the order paid and records the callback" do
      post "/payments/mpesa/callback", params: success_payload.to_json, headers: json_headers

      expect(response).to have_http_status(:ok)
      order.reload
      expect(order.payment_status).to eq('paid')
      expect(order.mpesa_receipt).to eq('NLJ7RT61SV')
      expect(order.status).to eq('confirmed')

      transaction = order.payment_transactions.find_by(transaction_type: 'callback')
      expect(transaction.status).to eq('success')
      expect(transaction.amount).to eq(1000.0)
    end

    it "marks the order failed on a non-zero ResultCode" do
      failure_payload = {
        Body: {
          stkCallback: {
            MerchantRequestID: "29115-34620561-1",
            CheckoutRequestID: "ws_CO_191220191020363925",
            ResultCode: 1032,
            ResultDesc: "Request cancelled by user"
          }
        }
      }

      post "/payments/mpesa/callback", params: failure_payload.to_json, headers: json_headers

      expect(response).to have_http_status(:ok)
      order.reload
      expect(order.payment_status).to eq('failed')

      transaction = order.payment_transactions.find_by(transaction_type: 'callback')
      expect(transaction.status).to eq('failed')
      expect(transaction.error_message).to eq('Request cancelled by user')
    end

    it "returns 404 for a callback that maps to no known order" do
      payload = success_payload.deep_dup
      payload[:Body][:stkCallback][:CheckoutRequestID] = "ws_CO_unknown"

      post "/payments/mpesa/callback", params: payload.to_json, headers: json_headers

      expect(response).to have_http_status(:not_found)
    end

    context "when the reconciliation job settled the payment first (#230)" do
      before do
        ActiveJob::Base.queue_adapter = :test
        order.mark_as_paid!(nil) # what Mpesa::VerifyPaymentJob does on ResultCode 0
      end

      it "saves the receipt and records the callback without confirming again" do
        expect {
          post "/payments/mpesa/callback", params: success_payload.to_json, headers: json_headers
        }.not_to have_enqueued_mail(OrderMailer, :confirmation)

        expect(JSON.parse(response.body)["message"]).to eq("Already processed")
        order.reload
        expect(order.mpesa_receipt).to eq("NLJ7RT61SV")
        expect(order.payment_reference).to eq("NLJ7RT61SV")
        expect(order.payment_transactions.where(transaction_type: "callback").count).to eq(1)
      end

      it "doesn't overwrite a receipt that's already there" do
        order.update!(mpesa_receipt: "EXISTING01")

        post "/payments/mpesa/callback", params: success_payload.to_json, headers: json_headers

        expect(order.reload.mpesa_receipt).to eq("EXISTING01")
      end
    end

    it "keeps the receipt when the callback arrives before the reconciliation job" do
      ActiveJob::Base.queue_adapter = :test
      expect {
        post "/payments/mpesa/callback", params: success_payload.to_json, headers: json_headers
      }.to have_enqueued_mail(OrderMailer, :confirmation).exactly(:once)

      allow(Daraja::Client).to receive(:new).and_return(instance_double(Daraja::Client, stk_query: { "ResultCode" => 0 }))
      Mpesa::VerifyPaymentJob.perform_now(order.id)

      expect(order.reload.mpesa_receipt).to eq("NLJ7RT61SV")
    end

    context "after the order timed out (#231)" do
      before { order.update!(payment_status: "timed_out", payment_timeout_at: 1.minute.ago) }

      it "a late successful callback marks it paid" do
        post "/payments/mpesa/callback", params: success_payload.to_json, headers: json_headers

        order.reload
        expect(order.payment_status).to eq("paid")
        expect(order.mpesa_receipt).to eq("NLJ7RT61SV")
      end
    end

    context "after the customer retried with a new STK push" do
      before do
        order.payment_transactions.create!(transaction_type: "stk_push", status: "pending", amount: 1000,
                                           phone_number: order.phone, external_reference: "ws_CO_191220191020363925")
        order.update!(checkout_request_id: "ws_CO_newer_retry", payment_status: "started")
      end

      it "a late success for the first prompt still marks the order paid" do
        post "/payments/mpesa/callback", params: success_payload.to_json, headers: json_headers

        expect(response).to have_http_status(:ok)
        expect(order.reload.payment_status).to eq("paid")
      end

      it "a late failure for the first prompt doesn't fail the retry in progress" do
        payload = success_payload.deep_dup
        payload[:Body][:stkCallback][:ResultCode] = 1032
        payload[:Body][:stkCallback].delete(:CallbackMetadata)

        post "/payments/mpesa/callback", params: payload.to_json, headers: json_headers

        expect(response).to have_http_status(:ok)
        expect(order.reload.payment_status).to eq("started")
      end
    end

    # The callback is only believed if M-Pesa took what we asked for (#257)
    describe "the paid amount" do
      let(:variant) { Variant.create!(product: product, size: "M", color: "Red", stock_quantity: 5, sku: "AMT-M-RED") }
      let(:product) { Product.create!(name: "Amount Tee", price: 1000, currency: "KES", category: "Shirts") }

      before do
        ActiveJob::Base.queue_adapter = :test
        order.order_items.create!(product: product, variant: variant, quantity: 1, price: 1000, subtotal: 1000,
                                  product_name: product.name, variant_details: "M / Red")
        order.payment_transactions.create!(transaction_type: "stk_push", status: "pending", amount: 1000,
                                           phone_number: order.phone, external_reference: "ws_CO_191220191020363925")
      end

      def callback_with_amount(amount)
        payload = success_payload.deep_dup
        items = payload[:Body][:stkCallback][:CallbackMetadata][:Item]
        if amount.nil?
          items.reject! { |item| item[:Name] == "Amount" }
        else
          items.find { |item| item[:Name] == "Amount" }[:Value] = amount
        end
        payload
      end

      def expect_not_paid(message)
        order.reload
        expect(order.payment_status).to eq("failed")
        expect(order.status).to eq("pending")
        expect(order.payment_review_required).to be(true)
        expect(order.stock_deducted_at).to be_nil
        expect(variant.reload.stock_quantity).to eq(5)

        transaction = order.payment_transactions.find_by!(transaction_type: "callback")
        expect(transaction.status).to eq("failed")
        expect(transaction.error_message).to eq(message)
      end

      it "marks the order paid when the amount matches what the STK push asked for" do
        expect {
          post "/payments/mpesa/callback", params: callback_with_amount(1000).to_json, headers: json_headers
        }.to have_enqueued_mail(OrderMailer, :confirmation)

        order.reload
        expect(order.payment_status).to eq("paid")
        expect(order.payment_review_required).to be(false)
        expect(variant.reload.stock_quantity).to eq(4)
      end

      it "doesn't mark it paid for less, and flags it for review" do
        expect(Rails.logger).to receive(:error).with(/needs review: Amount mismatch: expected 1000.0, got 1/)

        expect {
          post "/payments/mpesa/callback", params: callback_with_amount(1).to_json, headers: json_headers
        }.not_to have_enqueued_mail(OrderMailer, :confirmation)

        expect(response).to have_http_status(:ok)
        expect_not_paid("Amount mismatch: expected 1000.0, got 1")
        expect(order.payment_transactions.find_by!(transaction_type: "callback").amount).to eq(1)
      end

      it "checks against what was asked for, not the order's current amount" do
        order.update!(amount_due_kes: 500) # the order changed after the prompt went out

        post "/payments/mpesa/callback", params: callback_with_amount(500).to_json, headers: json_headers

        expect_not_paid("Amount mismatch: expected 1000.0, got 500")
      end

      it "doesn't mark it paid when a successful callback has no amount" do
        expect {
          post "/payments/mpesa/callback", params: callback_with_amount(nil).to_json, headers: json_headers
        }.not_to have_enqueued_mail(OrderMailer, :confirmation)

        expect_not_paid("Amount missing from successful callback: expected 1000.0")
        expect(order.payment_transactions.find_by!(transaction_type: "callback").amount).to be_nil
      end

      it "doesn't backfill a receipt from a short callback on an order already paid" do
        order.mark_as_paid!(nil)

        post "/payments/mpesa/callback", params: callback_with_amount(1).to_json, headers: json_headers

        order.reload
        expect(order.payment_status).to eq("paid")
        expect(order.mpesa_receipt).to be_nil
        expect(order.payment_review_required).to be(true)
      end

      it "flags a short late payment for an earlier prompt without failing the retry in progress" do
        order.update!(checkout_request_id: "ws_CO_newer_retry")

        post "/payments/mpesa/callback", params: callback_with_amount(1).to_json, headers: json_headers

        order.reload
        expect(order.payment_status).to eq("started")
        expect(order.payment_review_required).to be(true)
      end

      it "falls back to the order's amount due when the push wasn't recorded" do
        order.payment_transactions.destroy_all
        order.update!(amount_due_kes: 1000)

        post "/payments/mpesa/callback", params: callback_with_amount(1000).to_json, headers: json_headers

        expect(order.reload.payment_status).to eq("paid")
      end
    end

    it "handles duplicate callbacks gracefully" do
      order.update!(payment_status: 'paid')

      post "/payments/mpesa/callback", params: success_payload.to_json, headers: json_headers

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)['message']).to eq('Already processed')
    end
  end
end
