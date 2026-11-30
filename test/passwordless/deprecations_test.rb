# frozen_string_literal: true

require "test_helper"

module Passwordless
  class DeprecationsTest < ActionDispatch::IntegrationTest
    test("setting restrict_token_reuse emits a deprecation warning") do
      assert_deprecated(/restrict_token_reuse/, Passwordless.deprecator) do
        with_config(restrict_token_reuse: false) {}
      end
    end

    test("setting combat_brute_force_attacks emits a deprecation warning") do
      assert_deprecated(/combat_brute_force_attacks/, Passwordless.deprecator) do
        with_config(combat_brute_force_attacks: false) {}
      end
    end

    test("signing out via GET emits a deprecation warning") do
      assert_deprecated(/Signing out via GET/, Passwordless.deprecator) do
        get "/users/sign_out"
      end
    end

    test("signing out via DELETE does not emit a deprecation warning") do
      assert_not_deprecated(Passwordless.deprecator) do
        delete "/users/sign_out"
      end
    end

    test("instantiating TokenDigest directly emits a deprecation warning") do
      assert_deprecated(/TokenDigest/, Passwordless.deprecator) do
        TokenDigest.new("secret").digest
      end
    end

    test("Passwordless.digest does not emit a deprecation warning") do
      assert_not_deprecated(Passwordless.deprecator) do
        Passwordless.digest("secret")
      end
    end

    test("subclassing Passwordless::ApplicationController emits a deprecation warning") do
      assert_deprecated(/ApplicationController/, Passwordless.deprecator) do
        Class.new(Passwordless::ApplicationController)
      end
    end
  end
end
