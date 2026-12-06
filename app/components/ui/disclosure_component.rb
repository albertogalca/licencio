# A native <details> that reads as a card in both states. Settings filled in once and never
# touched again fold away in here, with a status that says whether they're filled in.
class Ui::DisclosureComponent < ViewComponent::Base
  def initialize(title:, status:, open: false)
    @title = title
    @status = status
    @open = open
  end

  def call
    tag.details(class: "disclosure", open: @open) do
      safe_join([
        tag.summary { safe_join([ tag.span(@title, class: "section-title"), tag.span(@status, class: "ml-auto text-meta text-zinc-500") ]) },
        tag.div(content, class: "disclosure-body")
      ])
    end
  end
end
