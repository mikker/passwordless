# frozen_string_literal: true

require "test_helper"

module Passwordless
  class RouterHelpersTest < ActionDispatch::IntegrationTest
    test("map sign in for user") do
      assert_passwordless_routes("users", "passwordless/sessions")
      assert_equal "/users/sign_in", url_helpers.users_sign_in_path
    end

    test("map sign in for admin with a custom controller") do
      assert_passwordless_routes("admins", "admin/sessions")
      assert_equal "/admins/sign_in", url_helpers.admins_sign_in_path

      assert_raises(ActionController::RoutingError) do
        Rails.application.routes.recognize_path("/admins/sign_out", method: :get)
      end
    end

    test(":as and :at options") do
      defaults = {authenticatable: "dev", resource: "devs"}
      assert_recognizes(
        {controller: "passwordless/sessions", action: "new"}.merge(defaults),
        {method: :get, path: "/sign_in"},
        defaults
      )

      assert_equal "/sign_in", url_helpers.auth_sign_in_path
    end

    private

    def assert_passwordless_routes(resource, controller)
      defaults = {authenticatable: resource.singularize, resource: resource}

      {
        [:get, "sign_in"] => {action: "new"},
        [:post, "sign_in"] => {action: "create"},
        [:get, "sign_in/123"] => {action: "show", id: "123"},
        [:get, "sign_in/123/abc"] => {action: "confirm", id: "123", token: "abc"},
        [:patch, "sign_in/123"] => {action: "update", id: "123"},
        [:delete, "sign_out"] => {action: "destroy"}
      }.each do |(method, path), expected|
        assert_recognizes(
          {controller: controller, **expected, **defaults},
          {method: method, path: "/#{resource}/#{path}"},
          defaults
        )
      end
    end

    def url_helpers
      Rails.application.routes.url_helpers
    end
  end
end
