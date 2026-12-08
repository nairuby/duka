# frozen_string_literal: true

require "rails_helper"

RSpec.describe CurrencyConverter do
  describe ".convert" do
    it "returns the same amount when from and to currencies match" do
      expect(CurrencyConverter.convert(100.0, "KES", "KES")).to eq(100.0)
      expect(CurrencyConverter.convert(50.0, "USD", "USD")).to eq(50.0)
    end

    it "converts USD to KES at current exchange rate" do
      # 10 USD * 129.0 = 1290 KES
      expect(CurrencyConverter.convert(10.0, "USD", "KES")).to eq(1290.0)
    end

    it "converts KES to USD at current exchange rate and rounds to 2 decimals" do
      # 129 KES / 129.0 = 1.0 USD
      expect(CurrencyConverter.convert(129.0, "KES", "USD")).to eq(1.0)
      # 258 KES / 129.0 = 2.0 USD
      expect(CurrencyConverter.convert(258.0, "KES", "USD")).to eq(2.0)
    end

    it "converts between every pair of supported currencies and back" do
      CurrencyConverter.supported.product(CurrencyConverter.supported).each do |from, to|
        there = CurrencyConverter.convert(1290.0, from, to)
        expect(CurrencyConverter.convert(there, to, from)).to be_within(0.01).of(1290.0)
      end
    end

    it "raises a clear error for an unsupported currency" do
      expect { CurrencyConverter.convert(10, "EUR", "KES") }
        .to raise_error(CurrencyConverter::UnsupportedCurrency, /EUR/)
      expect { CurrencyConverter.convert(10, "KES", "GBP") }
        .to raise_error(CurrencyConverter::UnsupportedCurrency, /GBP/)
    end
  end

  describe ".supported" do
    it "lists KES and USD" do
      expect(CurrencyConverter.supported).to contain_exactly("KES", "USD")
    end
  end
end
