# Set when M-Pesa reports a successful payment we can't accept as is (wrong or
# missing amount), so an admin checks it before anything ships (#257)
class AddPaymentReviewRequiredToOrders < ActiveRecord::Migration[8.0]
  def change
    add_column :orders, :payment_review_required, :boolean, default: false, null: false
  end
end
