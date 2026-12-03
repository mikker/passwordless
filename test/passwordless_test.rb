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

    test("removed 1.x options raise an error pointing to the upgrade guide") do
      {
        restrict_token_reuse: "Tokens are always single-use now.",
        combat_brute_force_attacks: "config.max_token_attempts"
      }.each do |option, reason|
        error = assert_raises(NoMethodError) do
          Passwordless.configure { |config| config.public_send("#{option}=", true) }
        end

        assert_equal :"#{option}=", error.name
        assert_includes error.message, "Passwordless 2.0 removed `config.#{option}`."
        assert_includes error.message, reason
        assert_includes error.message, "docs/upgrading_to_2_0.md"

        error = assert_raises(NoMethodError) { Passwordless.config.public_send(option) }
        assert_includes error.message, "Passwordless 2.0 removed `config.#{option}`."
        refute Passwordless.config.respond_to?("#{option}=")
      end
    end

    test("unknown options still raise a plain NoMethodError") do
      error = assert_raises(NoMethodError) { Passwordless.config.not_an_option = true }

      assert_equal :not_an_option=, error.name
      refute_includes error.message, "upgrading_to_2_0"
    end
  end
end
