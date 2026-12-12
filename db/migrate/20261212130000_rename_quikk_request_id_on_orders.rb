# The column holds Daraja's CheckoutRequestID (Quikk is gone), and the
# callback looks orders up by it, so it gets an index too (#238)
class RenameQuikkRequestIdOnOrders < ActiveRecord::Migration[8.0]
  def change
    rename_column :orders, :quikk_request_id, :checkout_request_id
    add_index :orders, :checkout_request_id
  end
end
