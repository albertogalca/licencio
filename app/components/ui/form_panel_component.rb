# A page that is one short form: centred title, a sentence of context, the form on a card.
# Sign-in, recovery, redemption and the self-serve checkout pages all take this shape.
class Ui::FormPanelComponent < ViewComponent::Base
  renders_one :footer

  def initialize(title:, subtitle: nil)
    @title = title
    @subtitle = subtitle
  end
end
