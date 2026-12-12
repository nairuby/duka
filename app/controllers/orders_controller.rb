class OrdersController < ApplicationController
  include OrderAccess

  before_action :authenticate_user!, only: [ :index ]

  def index
    @orders = if current_user.orders.respond_to?(:page)
                current_user.orders.recent.page(params[:page]).per(10)
    else
                current_user.orders.recent.limit(20)
    end
  end

  # 404 unless the order is the visitor's (see OrderAccess)
  def show
    @order = find_authorized_order(params[:id])
  end
end
