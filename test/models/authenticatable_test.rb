# frozen_string_literal: true

require "test_helper"

class AuthenticatableTest < ActiveSupport::TestCase
  test("passwordless_with") do
    assert_equal :email, User.passwordless_email_field
    assert_equal [passwordless_sessions(:john)], users(:john).passwordless_sessions
  end
end
