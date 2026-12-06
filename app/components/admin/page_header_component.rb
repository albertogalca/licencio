# The top of every admin page: its title and one line on what it holds, with the page's
# actions to the right. A record's page (back: true) also links back to its section. It names
# the browser tab too, so a page states its title once.
class Admin::PageHeaderComponent < ViewComponent::Base
  renders_one :actions

  def initialize(title:, description: nil, back: false)
    @title = title
    @description = description
    @back = back
  end

  def before_render
    helpers.content_for(:title, "#{@title} — Licencio")
    @section = Admin::Navigation.section_for(helpers.controller_path) if @back
  end
end
