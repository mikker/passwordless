# frozen_string_literal: true

module Passwordless
  # Base for Passwordless controllers
  class ApplicationController < ::ApplicationController
    helper Rails.application.routes.url_helpers

    def self.inherited(subclass)
      super
      Passwordless.deprecator.warn(
        "`Passwordless::ApplicationController` is deprecated and will be removed in Passwordless 2.0. Inherit from `Passwordless::SessionsController` or your app's `ApplicationController` instead."
      )
    end

    # Always returns true. Use to check if <Some>Controller inherits
    # from ApplicationController.
    # @return [boolean]
    def passwordless_controller?
      Passwordless.deprecator.warn(
        "`#passwordless_controller?` is deprecated and will be removed in Passwordless 2.0."
      )
      true
    end
  end
end
