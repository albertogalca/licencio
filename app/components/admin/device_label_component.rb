# A device as the admin reads it down a column: live-or-freed dot, then its name.
class Admin::DeviceLabelComponent < ViewComponent::Base
  def initialize(activation)
    @activation = activation
  end

  def call
    live = @activation.deactivated_at.nil?
    tag.span(class: "flex min-w-0 items-center gap-2") do
      safe_join([
        tag.span(class: "size-1.5 shrink-0 rounded-full #{live ? "bg-accent-500" : "bg-zinc-300"}",
          title: live ? "active" : "deactivated", aria: { hidden: true }),
        tag.span(@activation.device_name.presence || @activation.hardware_id, class: "truncate #{"text-zinc-500" unless live}")
      ])
    end
  end
end
