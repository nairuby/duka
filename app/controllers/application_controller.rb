class ApplicationController < ActionController::Base
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  layout :layout_by_resource
  helper_method :current_cart

  before_action :set_current_attributes

  private

  def set_current_attributes
    Current.user = current_user if defined?(current_user)
    Current.request_id = request.uuid
    Current.user_agent = request.user_agent
    Current.ip_address = request.ip

    # The store ships from Kenya and nothing varies by visitor country, so there's
    # no IP geolocation (it used to call an external service on every request).
    Current.country_code = "KE"

    # Currency is the visitor's choice (CurrenciesController), defaulting to KES
    Current.currency = session[:currency] || "KES"
  end

  def layout_by_resource
    if devise_controller?
      "devise"
    else
      "application"
    end
  end

  def current_cart
    session[:cart_id] ||= SecureRandom.uuid
    @current_cart ||= CartService.new(session[:cart_id], coupon_code: session[:coupon_code])
  end
end
