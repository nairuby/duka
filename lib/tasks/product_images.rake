namespace :product_images do
  desc "Download legacy image_url photos into uploaded product images (safe to re-run)"
  task import_legacy: :environment do
    LegacyImageImporter.new.run
  end
end
