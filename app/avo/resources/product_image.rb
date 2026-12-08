class Avo::Resources::ProductImage < Avo::BaseResource
  self.title = :alt
  self.includes = [ :product, :variant, { file_attachment: :blob } ]
  self.default_sort_column = :position
  self.default_sort_direction = :asc

  def fields
    field :id, as: :id, hide_on: [ :index ]
    field :file, as: :file, is_image: true, required: true,
      accept: ProductImage::CONTENT_TYPES.join(","),
      help: "JPEG, PNG or WebP, up to #{ProductImage::MAX_FILE_SIZE / 1.megabyte} MB. Up to #{ProductImage::MAX_PER_PRODUCT} photos per product."
    field :product, as: :belongs_to, required: true, searchable: true
    field :position, as: :number, sortable: true, default: 0,
      help: "Order in the gallery: lowest first. The first photo is the product's main image."
    field :alt_text, as: :text,
      help: "Describe the photo for screen readers and search engines, e.g. \"Heritage Tee, back print\". Defaults to the product name."
    field :variant, as: :belongs_to, include_blank: true,
      attach_scope: -> { parent&.product_id ? query.where(product_id: parent.product_id) : query },
      help: "Optional: show this photo when a customer picks this variant's colour."
    field :created_at, as: :date_time, sortable: true, hide_on: [ :new, :edit ]
  end
end
