# Readable product URLs (/products/heritage-ruby-tee) via friendly_id (#238).
# Old /products/<uuid> links keep working: friendly.find falls back to the id.
class AddSlugToProducts < ActiveRecord::Migration[8.1]
  class MigrationProduct < ActiveRecord::Base
    self.table_name = "products"
  end

  def up
    add_column :products, :slug, :string

    taken = Set.new
    MigrationProduct.order(:created_at).find_each do |product|
      base = product.name.to_s.parameterize.presence || "product"
      slug = taken.include?(base) ? "#{base}-#{product.id.first(8)}" : base
      taken << slug
      product.update_columns(slug: slug)
    end

    add_index :products, :slug, unique: true
  end

  def down
    remove_index :products, :slug
    remove_column :products, :slug
  end
end
