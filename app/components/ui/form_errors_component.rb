# Every rejected save says why in the same place, in the same box.
class Ui::FormErrorsComponent < ViewComponent::Base
  def initialize(record)
    @record = record
  end

  def render?
    @record.errors.any?
  end

  def call
    tag.div(role: "alert", class: "rounded-lg bg-red-50 px-4 py-3 text-body text-red-800 ring-1 ring-inset ring-red-600/20") do
      tag.ul(class: "list-disc pl-5") { safe_join(@record.errors.full_messages.map { tag.li(it) }) }
    end
  end
end
