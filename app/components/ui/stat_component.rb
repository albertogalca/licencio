# One headline figure: what it counts, the number, and how it moved against the period before.
# Most figures are better higher; for one that is better lower (refunds), pass good: :down so
# a rise reads as bad.
class Ui::StatComponent < ViewComponent::Base
  def initialize(label:, value:, trend: nil, compared_to: nil, good: :up)
    @label = label
    @value = value
    @percent = trend&.percent
    @compared_to = compared_to
    @good = good
  end

  private
    def change
      format("%+d%%", @percent)
    end

    def badge_class
      better = @good == :up ? @percent.positive? : @percent.negative?
      if @percent.zero? then "badge-gray"
      elsif better then "badge-lime"
      else "badge-pink"
      end
    end
end
