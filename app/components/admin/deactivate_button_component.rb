# Frees a device's seat, or says it already was. Used wherever an admin sees a device.
class Admin::DeactivateButtonComponent < ViewComponent::Base
  def initialize(activation)
    @activation = activation
  end

  def call
    if @activation.deactivated_at
      tag.span("deactivated", class: "text-meta text-zinc-500")
    else
      button_to "Deactivate", admin_activation_path(@activation), method: :delete,
        form: { data: { turbo_confirm: "Deactivate this device? It frees a seat; the customer can reactivate." } },
        class: "link-danger"
    end
  end
end
