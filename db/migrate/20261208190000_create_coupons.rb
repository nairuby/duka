# Coupon codes (#239). Amounts are in KES, the catalogue currency.
class CreateCoupons < ActiveRecord::Migration[8.1]
  def change
    create_table :coupons, id: :uuid do |t|
      t.string :code, null: false
      t.string :discount_type, null: false
      t.decimal :value, precision: 10, scale: 2, null: false
      t.decimal :min_order_amount, precision: 10, scale: 2
      t.decimal :max_discount_amount, precision: 10, scale: 2
      t.datetime :starts_at
      t.datetime :expires_at
      t.integer :usage_limit
      t.integer :usage_count, null: false, default: 0
      t.boolean :active, null: false, default: true
      t.string :applies_to_category
      t.timestamps
    end
    add_index :coupons, :code, unique: true

    change_table :orders, bulk: true do |t|
      t.decimal :discount_total, precision: 10, scale: 2, null: false, default: 0
      # Kept as text: the order still shows its code if the coupon is deleted later
      t.string :coupon_code
      # Set when the order counted as one use of its coupon (cleared if cancelled)
      t.datetime :coupon_redeemed_at
      # What M-Pesa is asked for, in whole shillings, fixed when the order is created
      t.integer :amount_due_kes
    end
    add_reference :orders, :coupon, type: :uuid, foreign_key: { on_delete: :nullify }
  end
end
