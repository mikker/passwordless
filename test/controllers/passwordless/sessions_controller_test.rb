require "test_helper"

module Passwordless
  module SessionsControllerTestHelpers
    class Helpers
      extend Passwordless::ControllerHelpers
    end

    def create_user(attrs = {})
      User.create!(attrs.reverse_merge(email: next_email))
    end

    def create_pwless_session(authenticatable: create_user, **attrs)
      Session.create!(authenticatable: authenticatable, **attrs)
    end

    def pwless_session(cls)
      session[Helpers.session_key(cls)]
    end
  end

  class SessionsControllerTest < ActionDispatch::IntegrationTest
    include SessionsControllerTestHelpers

    test("GET /:passwordless_for/sign_in") do
      get "/users/sign_in"

      assert_equal 200, status
      assert_template "passwordless/sessions/new"
      assert_match "E-mail address", response.body
    end

    test("GET /:passwordless_for/sign_in/:id") do
      passwordless_session = create_pwless_session

      get("/users/sign_in/#{passwordless_session.identifier}")

      assert_equal 200, status
      assert_template "passwordless/sessions/show"
    end

    test("POST /:passwordless_for/sign_in -> SUCCESS") do
      create_user(email: "a@a")

      post("/users/sign_in", params: {passwordless: {email: "a@a"}})
      assert_equal 302, status

      assert_equal 1, ActionMailer::Base.deliveries.size

      follow_redirect!
      assert_equal "/users/sign_in/#{Session.last!.identifier}", path
    end

    test("POST /:passwordless_for/sign_in -> SUCCESS / malformed email") do
      create_user(email: "a_XYZ@a")

      post("/users/sign_in", params: {passwordless: {email: "     a_xyZ@a "}})
      assert_equal 302, status

      assert_equal 1, ActionMailer::Base.deliveries.size

      follow_redirect!
      assert_equal "/users/sign_in/#{Session.last!.identifier}", path
    end

    test("POST /:passwordless_for/sign_in -> SUCCESS / custom delivery method") do
      called = false

      touch = lambda do |session, req|
        assert_equal(Session, session.class)
        assert_equal(ActionDispatch::Request, req.class)

        called = true
      end

      create_user(email: "a@a")

      with_config(after_session_save: touch) do
        post(
          "/users/sign_in",
          params: {passwordless: {email: "A@a"}}
        )
      end

      assert_equal true, called
    end

    test("POST /:passwordless_for/sign_in -> SUCCESS / custom User.fetch_resource_for_passwordless method") do
      def User.fetch_resource_for_passwordless(email)
        User.find_by(email: "heres the trick")
      end

      User.create!(email: "heres the trick")

      post("/users/sign_in", params: {passwordless: {email: "something else"}})

      assert_equal 1, ActionMailer::Base.deliveries.size
      assert_equal "heres the trick", ActionMailer::Base.deliveries.last.to
    ensure
      class << User
        remove_method :fetch_resource_for_passwordless
      end
    end

    test("POST /:passwordless_for/sign_in -> SUCCESS / not found and paranoid enabled") do
      assert_no_difference("Session.count") do
        with_config(paranoid: true) do
          post("/users/sign_in", params: {passwordless: {email: "a@a"}})
        end
      end

      assert_equal 302, status
      assert_equal 0, ActionMailer::Base.deliveries.size

      with_config(paranoid: true, max_token_attempts: 2) do
        follow_redirect!
        verify_path = path
        assert_equal 200, status
        assert_template "passwordless/sessions/show"
        assert_match %r{^/users/sign_in/[0-9a-f-]{36}$}, verify_path

        # Confirm GET route renders form instead of 404 (no existence oracle)
        get("#{verify_path}/ANYTOK")
        assert_equal 200, status
        assert_template "passwordless/sessions/confirm"

        # Failed attempts match real session lockout behavior (403 then 303)
        patch(verify_path, params: {passwordless: {token: "ANYTOK"}})
        assert_equal 403, status
        assert_template "passwordless/sessions/show"
        assert_match "Token is invalid", flash.alert
        assert_nil pwless_session(User)

        patch(verify_path, params: {passwordless: {token: "ANYTOK"}})
        assert_equal 303, status
        assert_redirected_to "/"
        assert_match "Too many invalid attempts", flash.alert
        assert_nil pwless_session(User)
      end
    end

    test("POST /:passwordless_for/sign_in -> SUCCESS / paranoid hides a lookup that raises RecordNotFound") do
      def User.fetch_resource_for_passwordless(email)
        User.find_by!(email: email)
      end

      with_config(paranoid: true) do
        post("/users/sign_in", params: {passwordless: {email: "nobody@example.com"}})
      end

      assert_equal 302, status
      assert_match %r{^/users/sign_in/[0-9a-f-]{36}$}, URI(response.location).path
    ensure
      class << User
        remove_method :fetch_resource_for_passwordless
      end
    end

    test("POST /:passwordless_for/sign_in -> ERROR / missing email param returns 404 instead of 500") do
      post("/users/sign_in", params: {passwordless: {token: "only-token"}})

      assert_equal 404, status
      assert_equal 0, ActionMailer::Base.deliveries.size
      assert_template "passwordless/sessions/new"
    end

    test("POST /:passwordless_for/sign_in -> ERROR / not found and paranoid disabled does not persist alert") do
      post("/users/sign_in", params: {passwordless: {email: "A@a"}})

      assert_equal 404, status
      assert_equal "/users/sign_in", path
      assert_equal 0, ActionMailer::Base.deliveries.size

      assert_template "passwordless/sessions/new"
      assert_match "We couldn't find a user with that email address", flash.alert

      get "/users/sign_in"
      assert_no_match "We couldn't find a user with that email address", flash.alert
    end

    test("POST /:passwordless_for/sign_in -> ERROR / other error does not persist alert") do
      create_user(email: "a@a")

      with_config(expires_at: lambda { nil }) do
        post("/users/sign_in", params: {passwordless: {email: "a@a"}})
      end

      assert_equal 422, status
      assert_equal "/users/sign_in", path
      assert_equal 0, ActionMailer::Base.deliveries.size

      assert_template "passwordless/sessions/new"
      assert_match "An error occurred", flash.alert

      get "/users/sign_in"
      assert_no_match "An error occurred", flash.alert
    end

    test("PATCH /:passwordless_for/sign_in/:id -> SUCCESS") do
      passwordless_session = create_pwless_session(token: "hi")

      patch("/users/sign_in/#{passwordless_session.identifier}", params: {passwordless: {token: "hi"}})

      assert_equal 303, status

      follow_redirect!
      assert_equal 200, status
      assert_equal "/", path

      assert_equal pwless_session(User), Session.last!.id
    end

    test("PATCH /:passwordless_for/sign_in/:id -> SUCCESS / callable success path with no args") do
      passwordless_session = create_pwless_session(token: "hi")

      with_config(success_redirect_path: lambda { "/secret-alt" }) do
        patch("/users/sign_in/#{passwordless_session.identifier}", params: {passwordless: {token: "hi"}})
      end

      assert_redirected_to "/secret-alt"
    end

    test("PATCH /:passwordless_for/sign_in/:id -> SUCCESS / callable success path with 1 arg") do
      passwordless_session = create_pwless_session(token: "hi")

      with_config(success_redirect_path: lambda { |user| "/users/#{user.id}" }) do
        patch("/users/sign_in/#{passwordless_session.identifier}", params: {passwordless: {token: "hi"}})
      end

      follow_redirect!
      assert_equal "/users/#{passwordless_session.authenticatable.id}", path
    end

    test("PATCH /:passwordless_for/sign_in/:id -> SUCCESS / allows safe relative destination_path") do
      passwordless_session = create_pwless_session(token: "hi")

      patch(
        "/users/sign_in/#{passwordless_session.identifier}",
        params: {passwordless: {token: "hi"}, destination_path: "/secret?tab=1"}
      )

      assert_equal 303, status
      assert_redirected_to "/secret?tab=1"
    end

    test("PATCH /:passwordless_for/sign_in/:id -> SUCCESS / allows same-origin destination_path") do
      passwordless_session = create_pwless_session(token: "hi")

      patch(
        "/users/sign_in/#{passwordless_session.identifier}",
        params: {passwordless: {token: "hi"}, destination_path: "http://www.example.com/secret"}
      )

      assert_equal 303, status
      assert_redirected_to "http://www.example.com/secret"
    end

    test("PATCH /:passwordless_for/sign_in/:id -> SUCCESS / rejects unsafe destination_path schemes and hosts") do
      %w[
        javascript:alert(1)
        data:text/html,hi
        https:evil.com
        //evil.com/phish
        ///evil.com
        https://evil.com/phish
        http://www.example.com:8080/other-port
        relative-no-slash
      ].each do |unsafe_destination|
        passwordless_session = create_pwless_session(token: "hi")

        patch(
          "/users/sign_in/#{passwordless_session.identifier}",
          params: {passwordless: {token: "hi"}, destination_path: unsafe_destination}
        )

        assert_equal 303, status, "expected redirect for #{unsafe_destination}"
        assert_redirected_to "/", "expected fallback to / for #{unsafe_destination.inspect}"
      end
    end

    test("PATCH /:passwordless_for/sign_in/:id -> ERROR / missing token param returns 403") do
      passwordless_session = create_pwless_session(token: "hi")

      patch(
        "/users/sign_in/#{passwordless_session.identifier}",
        params: {passwordless: {email: "a@a"}}
      )

      assert_equal 403, status
      assert_nil pwless_session(User)
    end

    test("PATCH /:passwordless_for/sign_in/:id -> ERROR / locks session after max_token_attempts") do
      passwordless_session = create_pwless_session(token: "hi")

      with_config(max_token_attempts: 2) do
        patch("/users/sign_in/#{passwordless_session.identifier}", params: {passwordless: {token: "wrong1"}})
        assert_equal 403, status

        patch("/users/sign_in/#{passwordless_session.identifier}", params: {passwordless: {token: "wrong2"}})
        assert_equal 303, status
        assert_redirected_to "/"
        assert_match "Too many invalid attempts", flash.alert

        # Even the valid token is now rejected
        patch("/users/sign_in/#{passwordless_session.identifier}", params: {passwordless: {token: "hi"}})
        assert_equal 303, status
        assert_redirected_to "/"
        assert_nil pwless_session(User)
      end
    end

    test("PATCH /:passwordless_for/sign_in/:id -> ERROR / token already claimed") do
      passwordless_session = create_pwless_session(token: "hi")
      passwordless_session.claim!

      with_config(restrict_token_reuse: true) do
        patch(
          "/users/sign_in/#{passwordless_session.identifier}",
          params: {passwordless: {token: "hi"}}
        )
      end

      assert_equal 303, status

      follow_redirect!
      assert_equal 200, status
      assert_equal "/", path
      assert_match "This link has already been used, try requesting the link again", flash.alert

      assert_nil pwless_session(User)
    end

    test("PATCH /:passwordless_for/sign_in/:id -> ERROR / session is timed out") do
      passwordless_session = create_pwless_session(token: "hi")
      passwordless_session.update!(timeout_at: Time.current - 1.day)

      patch(
        "/users/sign_in/#{passwordless_session.identifier}",
        params: {passwordless: {token: "hi"}}
      )

      assert_equal 303, status

      follow_redirect!
      assert_equal 200, status
      assert_equal "/", path
      assert_match "Your session has expired", flash.alert

      assert_nil pwless_session(User)
      assert_not passwordless_session.reload.claimed?
    end

    test("PATCH /:passwordless_for/sign_in/:id -> after_session_confirm with request object") do
      user = create_user(email: "test@example.com")
      passwordless_session = create_pwless_session(authenticatable: user, token: "valid_token")

      confirm_called = false

      with_config(after_session_confirm: ->(session, request) {
        confirm_called = true
        assert_equal user, session.authenticatable
        assert_kind_of ActionDispatch::Request, request
      }) do
        patch(
          "/users/sign_in/#{passwordless_session.identifier}",
          params: {passwordless: {token: "valid_token"}}
        )
      end

      assert_equal 303, status
      assert confirm_called, "after_session_confirm hook was not called"
    end

    test("PATCH /:passwordless_for/sign_in/:id -> after_session_confirm handles false/nil without raising") do
      passwordless_session = create_pwless_session(token: "valid_token")

      with_config(after_session_confirm: false) do
        patch(
          "/users/sign_in/#{passwordless_session.identifier}",
          params: {passwordless: {token: "valid_token"}}
        )
      end

      assert_equal 303, status
      assert_equal passwordless_session.id, pwless_session(User)
    end

    test("PATCH /:passwordless_for/sign_in/:id -> after_session_confirm not called on invalid token") do
      user = create_user(email: "test@example.com")
      passwordless_session = create_pwless_session(authenticatable: user, token: "valid_token")

      confirm_called = false

      with_config(after_session_confirm: ->(_) { confirm_called = true }) do
        patch(
          "/users/sign_in/#{passwordless_session.identifier}",
          params: {passwordless: {token: "invalid_token"}}
        )
      end

      assert_equal 403, status
      assert_not confirm_called, "after_session_confirm hook was called with invalid token"
    end

    test("PATCH /:passwordless_for/sign_in/:id -> ERROR / invalid token") do
      passwordless_session = create_pwless_session(token: "valid_token")

      patch(
        "/users/sign_in/#{passwordless_session.identifier}",
        params: {passwordless: {token: "invalid_token"}}
      )

      assert_equal 403, status
      assert_template "passwordless/sessions/show"
      assert_match "Token is invalid", flash.alert
      assert_nil pwless_session(User)

      get "/users/sign_in"
      assert_no_match "Token is invalid", flash.alert
    end

    test("GET /:passwordless_for/sign_in/:id/:token renders confirmation form without claiming token") do
      passwordless_session = create_pwless_session(token: "hi")

      get "/users/sign_in/#{passwordless_session.identifier}/hi"

      assert_equal 200, status
      assert_template "passwordless/sessions/confirm"
      assert_nil pwless_session(User)
      assert_not passwordless_session.reload.claimed?
    end

    test("GET /:passwordless_for/sign_in/:id/:token preserves destination_path in confirmation form") do
      passwordless_session = create_pwless_session(token: "hi")

      get "/users/sign_in/#{passwordless_session.identifier}/hi", params: {destination_path: "/secret"}

      assert_equal 200, status
      assert_includes response.body, 'name="destination_path"'
      assert_includes response.body, 'value="/secret"'
    end

    test("GET /:passwordless_for/sign_in/:id/:token signs in immediately when confirm_on_get is true") do
      passwordless_session = create_pwless_session(token: "hi")

      with_config(confirm_on_get: true) do
        get "/users/sign_in/#{passwordless_session.identifier}/hi"
      end

      assert_equal 303, status
      assert_equal passwordless_session.id, pwless_session(User)
      assert passwordless_session.reload.claimed?
    end

    test("DELETE /:passwordless_for/sign_out") do
      passwordless_session = create_pwless_session(token: "hi")

      patch "/users/sign_in/#{passwordless_session.identifier}", params: {passwordless: {token: passwordless_session.token}}
      assert_not_nil pwless_session(User)

      delete "/users/sign_out"
      follow_redirect!

      assert_equal 200, status
      assert_equal "/", path
      assert_match "Signed out successfully", flash[:notice]
      assert pwless_session(User).blank?
      assert_not passwordless_session.reload.available?
    end

    test("DELETE /:passwordless_for/sign_out :: When response options are configured ") do
      with_config(redirect_to_response_options: {notice: "my custom notice"}) do
        delete "/users/sign_out"
        assert_match "my custom notice", flash[:notice]
      end
    end

    test("custom parent") do
      class Passwordless::CustomParentController < ActionController::Base
      end

      with_config({parent_controller: "Passwordless::CustomParentController"}) do
        reload_controller!

        assert_equal Passwordless::CustomParentController, Passwordless::SessionsController.superclass
      end

    ensure
      reload_controller!
      Passwordless.send(:remove_const, :CustomParentController)
    end
  end

  class SessionsControllerParamsTest < ActionDispatch::IntegrationTest
    include SessionsControllerTestHelpers

    class Passwordless::LocaleParentController < ActionController::Base
      around_action :switch_locale

      def default_url_options
        {locale: I18n.locale}
      end

      def switch_locale(&action)
        locale = params[:locale] || I18n.default_locale
        I18n.with_locale(locale, &action)
      end
    end

    setup do
      with_config({parent_controller: "Passwordless::LocaleParentController"}) do
        reload_controller!
      end
    end

    teardown do
      reload_controller!
    end

    test("GET /locale/en/:passwordless_for/sign_in") do
      get "/locale/en/users/sign_in"

      assert_match "E-mail address", response.body
    end

    test("GET /locale/test/:passwordless_for/sign_in") do
      get "/locale/test/users/sign_in"

      assert_match "Gimme dat email", response.body
    end

    test("GET /locale/test/:passwordless_for/sign_in/:id") do
      passwordless_session = create_pwless_session

      get("/locale/test/users/sign_in/#{passwordless_session.identifier}")

      assert_equal "/locale/test/users/sign_in/#{passwordless_session.to_param}", path
    end

    test("POST /locale/test/:passwordless_for/sign_in -> SUCCESS ") do
      create_user(email: "a@a")

      post("/locale/test/users/sign_in", params: {passwordless: {email: "a@a"}})

      assert_equal 302, status
    end
  end
end
