# The admin's navigation: brand at the top, the sections, the signed-in account at the
# bottom. The layout shows it fixed beside the page from lg up and in a drawer below that.
class Admin::SidebarComponent < ViewComponent::Base
  ITEM = "flex w-full items-center gap-3 rounded-lg px-2 py-2.5 text-left text-base/6 font-medium text-zinc-950 transition-colors hover:bg-zinc-950/5 sm:py-2 sm:text-sm/5 [&_svg]:stroke-2".freeze

  def initialize(admin:, current:)
    @admin = admin
    @current = current
  end

  private
    def current?(section) = section == @current
end
