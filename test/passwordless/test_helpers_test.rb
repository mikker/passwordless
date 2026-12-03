require "test_helper"
require "passwordless/test_helpers"
require "ostruct"

module Passwordless
  class MockTest
    include Rails.application.routes.url_helpers

    def initialize
      @actions = []
    end

    attr_reader :actions
  end

  class MockControllerTest < MockTest
    include Passwordless::TestHelpers::ControllerTestCase

    def initialize
      super
      @request = OpenStruct.new(session: {})
    end

    attr_reader :request
  end

  class MockRequestTest < MockTest
    include Passwordless::TestHelpers::RequestTestCase

    def get(*args)
      @actions << [:get, args]
    end

    def patch(*args)
      @actions << [:patch, args]
    end

    def delete(*args)
      @actions << [:delete, args]
    end

    def follow_redirect!
      @actions << [:follow_redirect!]
    end
  end

  class MockSystemTest < MockTest
    include Passwordless::TestHelpers::SystemTestCase

    class Page
      def initialize(actions)
        @actions = actions
      end

      def driver
      end

      def assert_no_current_path(*args)
        @actions << [:assert_no_current_path, args]
      end
    end

    def page
      Page.new(@actions)
    end

    def visit(*args)
      @actions << [:visit, args]
    end

    def click_button(*args)
      @actions << [:click_button, args]
    end
  end

  class PasswordlessTestHelpersTest < ActiveSupport::TestCase
    class H
      extend ControllerHelpers
    end

    test("request test") do
      alice = users(:alice)
      controller = MockRequestTest.new

      controller.passwordless_sign_in(alice)

      assert_equal alice, Session.last!.authenticatable
      assert_equal :patch, controller.actions.first.first
      assert_match(
        %r{/users/sign_in/[a-z0-9-]{36}}i,
        controller.actions.first.last.first
      )

      controller.passwordless_sign_out

      assert_match(
        %r{/users/sign_out},
        controller.actions[-2].last.first
      )
    end

    test("controller test") do
      alice = users(:alice)
      controller = MockControllerTest.new

      controller.passwordless_sign_in(alice)

      assert_equal alice, Session.last!.authenticatable
      assert_equal Session.last!.id, controller.request.session[H.session_key(User)]

      controller.passwordless_sign_out(User)
      assert_nil controller.request.session[H.session_key(User)]
    end

    test("system test") do
      alice = users(:alice)
      controller = MockSystemTest.new

      controller.passwordless_sign_in(alice)

      assert_equal alice, Session.last!.authenticatable
      assert_equal [:visit, :click_button, :assert_no_current_path], controller.actions.map(&:first)
      assert_match(
        %r{^http://.*/users/sign_in/[a-z0-9-]{36}/[a-z0-9]+}i,
        controller.actions[0].last.first
      )
      assert_equal [:click_button, ["Sign in"]], controller.actions[1]

      controller.passwordless_sign_out

      assert_match(
        %r{^http://.*/users/sign_out},
        controller.actions.last.last.first
      )
    end

    test("system test sign in waits until the browser leaves the sign-in pages") do
      controller = MockSystemTest.new

      controller.passwordless_sign_in(users(:alice))

      session = Session.last!
      action, args = controller.actions.last
      pattern = args.first
      assert_equal :assert_no_current_path, action

      # Still on the magic link, or on the re-rendered form after a failed confirm.
      assert_match pattern, URI(controller.actions.first.last.first).path
      assert_match pattern, "/users/sign_in/#{session.identifier}"

      # Anywhere the confirmation might redirect to.
      refute_match pattern, "/"
      refute_match pattern, "/secret"
      refute_match pattern, "/users/sign_in"
      refute_match pattern, "/users/sign_in/#{SecureRandom.uuid}"
    end
  end
end
