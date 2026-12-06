# One form field: label, control, hint. A checkbox puts its label beside the box instead of
# above it. Reached through FieldFormBuilder#field, not rendered directly.
class Ui::FieldComponent < ViewComponent::Base
  CONTROL_CLASS = { select: "field-select", check_box: "field-checkbox" }.freeze

  def initialize(form:, attribute:, as:, label:, hint:, choices:, select_options:, html:)
    @form = form
    @attribute = attribute
    @as = as
    @label = label
    @hint = hint
    @choices = choices
    @select_options = select_options
    @html = html
  end

  private
    def check_box?
      @as == :check_box
    end

    def control
      html = { class: CONTROL_CLASS.fetch(@as, "field-input") }.merge(@html) { |_, base, extra| [ base, extra ].compact.join(" ") }
      case @as
      when :select then @form.select(@attribute, @choices, @select_options, html)
      when :check_box then @form.check_box(@attribute, html)
      else @form.public_send(@as, @attribute, html)
      end
    end
end
