# A titled part of a page: its subheading and a line of context on the left, its actions on
# the right, its content below.
class Ui::SectionComponent < ViewComponent::Base
  renders_one :actions

  def initialize(title:, description: nil)
    @title = title
    @description = description
  end

  private
    # A block that only fills the actions slot still counts as content to ViewComponent.
    def body?
      content.present?
    end
end
