# Nothing to show yet, or nothing matched a filter. The block, if any, is the way forward.
class Ui::EmptyStateComponent < ViewComponent::Base
  def initialize(message, icon: nil)
    @message = message
    @icon = icon
  end

  def call
    tag.div(class: "empty-state") do
      safe_join([
        (tag.span(render(Ui::IconComponent.new(@icon, class: "size-5")), class: "mx-auto mb-4 flex size-10 items-center justify-center rounded-full bg-white text-zinc-500 shadow-xs ring-1 ring-zinc-950/10") if @icon),
        tag.p(@message, class: "mx-auto max-w-[48ch]"),
        (tag.div(content, class: "mt-5") if content?)
      ])
    end
  end
end
