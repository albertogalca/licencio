# The search row above a list: free text, a select per facet that applies as soon as it
# changes, and a way back to everything once anything is filtering.
class Admin::FilterBarComponent < ViewComponent::Base
  Facet = Data.define(:name, :choices, :blank)

  def initialize(url:, params:, placeholder:, facets: [])
    @url = url
    @params = params
    @placeholder = placeholder
    @facets = facets.map { |name, choices, blank| Facet.new(name, choices, blank) }
  end

  # Lets the page say "nothing matched" instead of "nothing yet".
  def active?
    [ :q, *@facets.map(&:name) ].any? { |key| @params[key].present? }
  end
end
