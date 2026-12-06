# A figure beside the same figure one period earlier.
Trend = Data.define(:current, :previous) do
  # Whole-percent change. Nil when there was nothing before: growth from zero has no percentage.
  def percent
    ((current - previous) * 100.0 / previous).round unless previous.zero?
  end
end
