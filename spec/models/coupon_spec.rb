# frozen_string_literal: true

require "rails_helper"

RSpec.describe Coupon, type: :model do
  let(:shirt) { Product.create!(name: "Tee", price: 2000, currency: "KES", category: "Shirts") }
  let(:mug) { Product.create!(name: "Mug", price: 1000, currency: "KES", category: "Mugs") }
  # Cart items only need #product and #subtotal (KES)
  let(:item) { Struct.new(:product, :subtotal) }
  let(:items) { [ item.new(shirt, 4000.0), item.new(mug, 1000.0) ] } # KES 5,000

  def coupon(**attrs)
    Coupon.create!({ code: "PROMO#{SecureRandom.hex(3)}", discount_type: "percentage", value: 10 }.merge(attrs))
  end

  describe "codes" do
    it "are stored in capitals and found case-insensitively" do
      created = coupon(code: "  rubyconf2027 ")
      expect(created.code).to eq("RUBYCONF2027")
      expect(Coupon.for_code("RubyConf2027")).to eq(created)
      expect(Coupon.for_code("")).to be_nil
    end

    it "are unique regardless of case" do
      coupon(code: "MEETUP")
      expect(Coupon.new(code: "meetup", discount_type: "percentage", value: 5)).not_to be_valid
    end
  end

  describe "validations" do
    it "keeps percentages between 1 and 100" do
      expect(Coupon.new(code: "X", discount_type: "percentage", value: 101)).not_to be_valid
      expect(Coupon.new(code: "X", discount_type: "fixed_amount", value: 101)).to be_valid
      expect(Coupon.new(code: "X", discount_type: "percentage", value: 0)).not_to be_valid
    end

    it "rejects unknown types, categories and an expiry before the start" do
      expect(Coupon.new(code: "X", discount_type: "bogo", value: 5)).not_to be_valid
      expect(Coupon.new(code: "X", discount_type: "percentage", value: 5, applies_to_category: "Cars")).not_to be_valid
      expect(Coupon.new(code: "X", discount_type: "percentage", value: 5,
                        starts_at: 1.day.from_now, expires_at: 1.hour.from_now)).not_to be_valid
    end
  end

  describe "#rejection_reason" do
    it "is nil for a usable code" do
      expect(coupon.rejection_reason(items)).to be_nil
    end

    it "gives a specific reason for each problem" do
      expect(coupon(active: false).rejection_reason(items)).to eq("This code is no longer active.")
      expect(coupon(starts_at: 1.day.from_now).rejection_reason(items)).to eq("This code isn't valid yet.")
      expect(coupon(expires_at: 1.minute.ago).rejection_reason(items)).to eq("This code has expired.")
      expect(coupon(usage_limit: 2, usage_count: 2).rejection_reason(items)).to eq("This code has been fully used.")
      expect(coupon(applies_to_category: "Hoodies").rejection_reason(items)).to eq("This code only applies to hoodies.")
      expect(coupon(min_order_amount: 6000).rejection_reason(items)).to eq("Spend at least KES 6,000 to use this code.")
    end
  end

  describe "#discount_for" do
    it "takes a percentage off" do
      expect(coupon(value: 10).discount_for(items)).to eq(500)
    end

    it "caps a percentage at max_discount_amount" do
      expect(coupon(value: 50, max_discount_amount: 750).discount_for(items)).to eq(750)
    end

    it "takes a fixed KES amount off, never more than the cart" do
      expect(coupon(discount_type: "fixed_amount", value: 1200).discount_for(items)).to eq(1200)
      expect(coupon(discount_type: "fixed_amount", value: 9000).discount_for(items)).to eq(5000)
    end

    it "only discounts the category it applies to" do
      expect(coupon(value: 50, applies_to_category: "Mugs").discount_for(items)).to eq(500)
      expect(coupon(discount_type: "fixed_amount", value: 3000, applies_to_category: "Mugs").discount_for(items)).to eq(1000)
    end
  end

  describe "#redeem!" do
    it "counts uses up to the limit" do
      limited = coupon(usage_limit: 1)
      expect(limited.redeem!).to be(true)
      expect(limited.redeem!).to be(false)
      expect(limited.reload.usage_count).to eq(1)
    end

    it "has no limit by default" do
      open_ended = coupon
      3.times { open_ended.redeem! }
      expect(open_ended.reload.usage_count).to eq(3)
    end
  end

  it "describes itself" do
    expect(coupon(value: 15).summary).to eq("15% off")
    expect(coupon(discount_type: "fixed_amount", value: 1500, applies_to_category: "Mugs").summary).to eq("KES 1,500 off mugs")
  end
end
