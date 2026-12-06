# A generated value the admin can select and copy but not edit. The block, if any, is the hint.
class Ui::ReadonlyFieldComponent < ViewComponent::Base
  def initialize(label:, value:)
    @label = label
    @value = value
  end

  def call
    tag.label(class: "block") do
      safe_join([
        tag.span(@label, class: "field-label"),
        tag.input(type: "text", readonly: true, value: @value, class: "field-readonly"),
        (tag.p(content, class: "field-hint") if content?)
      ])
    end
  end
end
