# Cleanup (#238):
# - line_items was replaced by order_items and nothing references it.
# - friendly_id_slugs (friendly_id's :history table) has an integer sluggable_id,
#   which can't point at our uuid records, and slug history isn't used.
class DropUnusedTables < ActiveRecord::Migration[8.1]
  def up
    drop_table :line_items
    drop_table :friendly_id_slugs
  end

  def down
    create_table :friendly_id_slugs do |t|
      t.string :slug, null: false
      t.integer :sluggable_id, null: false
      t.string :sluggable_type, limit: 50
      t.string :scope
      t.datetime :created_at
    end
    add_index :friendly_id_slugs, [ :sluggable_type, :sluggable_id ]
    add_index :friendly_id_slugs, [ :slug, :sluggable_type ], length: { slug: 140, sluggable_type: 50 }
    add_index :friendly_id_slugs, [ :slug, :sluggable_type, :scope ], length: { slug: 70, sluggable_type: 50, scope: 70 }, unique: true

    create_table :line_items, id: :uuid do |t|
      t.references :order, null: false, foreign_key: true, type: :uuid
      t.references :product, null: false, foreign_key: true, type: :uuid
      t.references :variant, foreign_key: true, type: :uuid
      t.integer :quantity, null: false, default: 1
      t.decimal :price, precision: 10, scale: 2, null: false
      t.timestamps
    end
    add_index :line_items, [ :order_id, :product_id ]
  end
end
