require "test_helper"

module Passwordless
  class PasswordlessTest < ActiveSupport::TestCase
    test(".digest(str)") do
      a = Passwordless.digest("string")
      b = Passwordless.digest("string")

      assert_equal a, b
    end

    test("configure and reset_config!") do
      Passwordless.configure do |config|
        config.default_from_address = "hello"
      end

      assert_equal "hello", Passwordless.config.default_from_address

      Passwordless.reset_config!

      assert_equal "CHANGE_ME@example.com", Passwordless.config.default_from_address
    end
  end
end
