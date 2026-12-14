# Tracks stock deduction so it happens exactly once per order and can be
# reversed precisely on cancellation (#233).
class AddStockTrackingToOrders < ActiveRecord::Migration[8.1]
  def change
    add_column :orders, :stock_deducted_at, :datetime
    add_column :orders, :oversold, :boolean, default: false, null: false
    add_column :order_items, :stock_deducted_quantity, :integer, default: 0, null: false
  end
end
