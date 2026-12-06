# A value the customer copies out, never edits: their license key.
class Ui::CopyFieldComponent < ViewComponent::Base
  def initialize(value, label: "Copy license key", id: nil)
    @value = value
    @label = label
    @id = id
  end
end
