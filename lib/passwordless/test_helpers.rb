module Passwordless
  module TestHelpers
    module ControllerTestCase
      class H
        extend ControllerHelpers
      end

      def passwordless_sign_out(cls = nil)
        cls ||= ::User
        @request.session.delete(H.session_key(cls))
      end

      def passwordless_sign_in(resource)
        session = Passwordless::Session.create!(authenticatable: resource)
        @request.session[H.session_key(resource.class)] = session.id
      end
    end

    module RequestTestCase
      def passwordless_sign_out(cls = nil)
        cls ||= ::User
        resource = cls.model_name.to_s.tableize

        dest = Passwordless.context.path_for(resource, action: "destroy")
        delete(dest)

        follow_redirect!
      end

      def passwordless_sign_in(resource)
        session = Passwordless::Session.create!(authenticatable: resource)

        update_path = Passwordless.context.path_for(
          session,
          action: "update",
          id: session.to_param
        )

        patch(update_path, params: {passwordless: {token: session.token}})
        follow_redirect!
      end
    end

    module SystemTestCase
      def passwordless_sign_out(cls = nil, only_path: false)
        cls ||= ::User
        resource = cls.model_name.to_s.tableize
        sign_out_url = Passwordless.context.url_for(resource, action: "destroy", only_path: only_path)

        if respond_to?(:page) && page.driver.respond_to?(:submit)
          page.driver.submit(:delete, sign_out_url, {})
        else
          visit(sign_out_url)
        end
      end

      def passwordless_sign_in(resource, only_path: false)
        session = Passwordless::Session.create!(authenticatable: resource)

        magic_link = Passwordless.context.url_for(
          session,
          action: "confirm",
          id: session.to_param,
          token: session.token,
          only_path: only_path
        )

        visit(magic_link)
        click_button(I18n.t("passwordless.sessions.confirm.confirm"))

        # Async drivers return from click_button before the confirmation
        # finishes, so wait until the browser has left this session's sign-in
        # pages. Otherwise the test's next visit races the sign-in request.
        sign_in_path = Passwordless.context.path_for(session, action: "update", id: session.to_param)
        page.assert_no_current_path(%r{\A#{Regexp.escape(sign_in_path)}(/|\z)})
      end
    end
  end
end

if defined?(ActiveSupport::TestCase)
  ActiveSupport::TestCase.include(::Passwordless::TestHelpers::ControllerTestCase)
end

if defined?(ActionDispatch::SystemTestCase)
  ActionDispatch::SystemTestCase.include(::Passwordless::TestHelpers::SystemTestCase)
end

if defined?(ActionDispatch::IntegrationTest)
  ActionDispatch::IntegrationTest.include(::Passwordless::TestHelpers::RequestTestCase)
end

if defined?(RSpec)
  RSpec.configure do |config|
    config.include(::Passwordless::TestHelpers::ControllerTestCase, type: :controller)
    config.include(::Passwordless::TestHelpers::RequestTestCase, type: :request)
    config.include(::Passwordless::TestHelpers::SystemTestCase, type: :system)
  end
end
