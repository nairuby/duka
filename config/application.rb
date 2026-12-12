require_relative "boot"

require "rails/all"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Duka
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.0

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    config.paths.add "app/services", eager_load: true

    # Payment methods customers can choose at checkout. Order.enabled_payment_methods
    # is the one list both the payment page and CheckoutsController#process_payment
    # use. Override with a comma-separated PAYMENT_METHODS, e.g. "mpesa,cash_on_delivery".
    config.x.payment_methods = ENV.fetch("PAYMENT_METHODS", "mpesa").split(",").map(&:strip).reject(&:empty?)

    # app/avo is managed by Avo's engine autoloader, not Rails' main Zeitwerk loader.
    # Exclude it from Rails' Zeitwerk autoloader to avoid constant resolution conflicts.
    config.autoload_paths.delete(Rails.root.join("app/avo").to_s)
    config.eager_load_paths.delete(Rails.root.join("app/avo").to_s)

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")
  end
end
