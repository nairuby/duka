# Who may see an order's pages (#256): its owner, an admin, or, for a guest
# order, the browser session that placed it. Anyone else gets a 404, the same
# as for an order that doesn't exist, so ids can't be probed.
module OrderAccess
  extend ActiveSupport::Concern

  # How many of this session's guest orders are remembered
  SESSION_ORDER_LIMIT = 10

  private

  # The order, or ActiveRecord::RecordNotFound (a 404) if the request may not see it
  def find_authorized_order(id)
    order = Order.find(id)
    raise ActiveRecord::RecordNotFound, "Couldn't find Order with 'id'=#{id}" unless order_accessible?(order)

    order
  end

  def order_accessible?(order)
    return true if current_user&.admin?
    return order.user_id == current_user&.id if order.user_id.present?

    session_order_ids.include?(order.id)
  end

  # Remembers an order placed in this session. Kept apart from :cart_id and
  # :pending_order_id, so it outlives clear_cart.
  def remember_session_order(order)
    session[:order_ids] = (session_order_ids - [ order.id ] + [ order.id ]).last(SESSION_ORDER_LIMIT)
  end

  def session_order_ids
    Array(session[:order_ids])
  end
end
