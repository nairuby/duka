# Converts amounts between the currencies the store supports.
#
# Catalogue prices are always stored in BASE_CURRENCY (KES); other currencies
# are for display and order totals only. Rates are fixed for now.
class CurrencyConverter
  class UnsupportedCurrency < ArgumentError; end

  BASE_CURRENCY = "KES"

  EXCHANGE_RATES = {
    "USD" => 1.0,
    "KES" => 129.0
  }.freeze

  # Currency codes customers can switch to and amounts can be converted between
  def self.supported
    EXCHANGE_RATES.keys
  end

  def self.convert(amount, from_currency, to_currency)
    [ from_currency, to_currency ].each do |code|
      raise UnsupportedCurrency, "Unsupported currency: #{code.inspect}" unless EXCHANGE_RATES.key?(code)
    end
    return amount if from_currency == to_currency

    # Convert to the pivot currency (USD) first, then to the target currency
    amount_in_usd = amount / EXCHANGE_RATES[from_currency]

    (amount_in_usd * EXCHANGE_RATES[to_currency]).round(2)
  end
end
