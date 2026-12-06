class Ui::FlashComponent < ViewComponent::Base
  TONES = {
    notice: { icon: :check_circle, toast: "bg-accent-50 text-accent-800 ring-accent-600/20", icon_color: "text-accent-600" },
    alert: { icon: :alert_circle, toast: "bg-red-50 text-red-800 ring-red-600/20", icon_color: "text-red-600" }
  }.freeze

  def initialize(flash)
    @messages = TONES.keys.filter_map { |kind| [ kind, flash[kind] ] if flash[kind].present? }
  end

  def render?
    @messages.any?
  end
end
