# Several uploaded photos per product (#240). The file itself is an Active
# Storage attachment; this row adds order, alt text and an optional variant
# (so picking a colour can show that colour's photo).
class CreateProductImages < ActiveRecord::Migration[8.1]
  def change
    create_table :product_images, id: :uuid do |t|
      t.references :product, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.references :variant, type: :uuid, foreign_key: { on_delete: :nullify }
      t.integer :position, null: false, default: 0
      t.string :alt_text
      t.timestamps
    end
    add_index :product_images, %i[product_id position]
  end
end
