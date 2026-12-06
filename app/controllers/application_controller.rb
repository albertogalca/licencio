class ApplicationController < ActionController::Base
  allow_browser versions: :modern

  stale_when_importmap_changes

  default_form_builder FieldFormBuilder

  helper_method :branded_product

  private
    # The portal layout themes itself off this. Nothing is branded by default (admin).
    # Portal::BaseController overrides it.
    def branded_product
      nil
    end
end
