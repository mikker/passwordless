require "test_helper"

module Passwordless
  class PasswordlessTest < ActiveSupport::TestCase
    test(".digest(str)") do
      a = Passwordless.digest("string")
      b = Passwordless.digest("string")

      assert_equal 64, a.length
      assert_equal a, b
      refute_equal a, Passwordless.digest("other")
    end

    test("configure and reset_config!") do
      Passwordless.configure do |config|
        config.default_from_address = "hello"
      end

      assert_equal "hello", Passwordless.config.default_from_address

      Passwordless.reset_config!

      assert_equal "CHANGE_ME@example.com", Passwordless.config.default_from_address
    end

    test("reset_config! isolates mutable default collections") do
      Passwordless.config.preserve_session_keys << :cart_id
      Passwordless.config.redirect_to_response_options[:allow_other_host] = true

      Passwordless.reset_config!

      assert_equal [], Passwordless.config.preserve_session_keys
      assert_equal({}, Passwordless.config.redirect_to_response_options)
    end
  end
end
