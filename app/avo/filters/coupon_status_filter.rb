class Avo::Filters::CouponStatusFilter < Avo::Filters::SelectFilter
  self.name = "Status"

  def apply(request, query, value)
    case value
    when "active" then query.currently_active
    when "expired" then query.expired
    when "inactive" then query.where(active: false)
    else query
    end
  end

  def options
    { "active" => "Active now", "expired" => "Expired", "inactive" => "Switched off" }
  end
end
