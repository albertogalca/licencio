class Ui::PaginationComponent < ViewComponent::Base
  def initialize(pagination)
    @pagination = pagination
  end

  def render?
    @pagination.total_pages > 1
  end

  private
    def page_link(label, icon, target)
      body = icon_label(label, icon)
      if target.between?(1, @pagination.total_pages)
        link_to body, "#{request.path}?#{request.query_parameters.merge(page: target).to_query}", class: "btn-plain"
      else
        tag.span body, class: "btn-plain pointer-events-none opacity-50", aria: { disabled: true }
      end
    end

    def icon_label(label, icon)
      icon_tag = render(Ui::IconComponent.new(icon, class: "size-4"))
      icon == :chevron_left ? safe_join([ icon_tag, label ]) : safe_join([ label, icon_tag ])
    end
end
