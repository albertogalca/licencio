# The admin's sections, grouped as the sidebar shows them. The sidebar draws from this and
# the page header names the current section from it, so a new section is one line here.
module Admin::Navigation
  # controllers: every admin controller whose pages belong to this section. Products have no
  # list of their own: the overview is it, so their new and edit pages sit under Overview.
  Section = Data.define(:label, :icon, :route, :controllers)

  GROUPS = [
    [
      Section.new("Overview", :home, :admin_root_path, %w[admin/dashboard admin/products])
    ],
    [
      Section.new("Licenses", :key, :admin_licenses_path, %w[admin/licenses]),
      Section.new("Customers", :users, :admin_customers_path, %w[admin/customers]),
      Section.new("Devices", :device, :admin_activations_path, %w[admin/activations]),
      Section.new("Codes", :ticket, :admin_redemption_codes_path, %w[admin/redemption_codes])
    ]
  ].freeze

  def self.section_for(controller_path)
    GROUPS.flatten.find { |section| section.controllers.include?(controller_path) }
  end
end
