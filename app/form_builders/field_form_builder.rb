# Adds `form.field`, so a form lists its fields rather than restating the label, control
# and hint markup for each one. A block, when given, is the hint, for hints that need markup.
class FieldFormBuilder < ActionView::Helpers::FormBuilder
  def field(attribute, as: :text_field, label: nil, hint: nil, choices: nil, include_blank: nil, selected: nil, **html, &block)
    hint = @template.capture(&block) if block
    select_options = { include_blank:, selected: }.compact
    @template.render Ui::FieldComponent.new(form: self, attribute:, as:, label:, hint:, choices:, select_options:, html:)
  end
end
