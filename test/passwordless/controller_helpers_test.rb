# frozen_string_literal: true

require "test_helper"

module Passwordless
  class ControllerHelpersTest < ActiveSupport::TestCase
    class Helpers
      extend ControllerHelpers
    end

    test("#build_passwordless_session") do
      alice = users(:alice)
      session = Helpers.build_passwordless_session(alice)

      assert_equal alice, session.authenticatable
      assert session.new_record?
      refute session.persisted?
    end

    test("#create_passwordless_session") do
      alice = users(:alice)

      assert Helpers.create_passwordless_session(alice)
      assert_equal alice, Session.last!.authenticatable

      refute Helpers.create_passwordless_session(nil)
    end

    test("#create_passwordless_session!") do
      alice = users(:alice)

      session = Helpers.create_passwordless_session!(alice)
      assert_equal alice, session.authenticatable

      assert_raise do
        Helpers.create_passwordless_session!(nil)
      end
    end
    test("#sign_in resets session and only preserves allowlisted keys") do
      alice = users(:alice)
      pwless_session = Session.create!(authenticatable: alice)

      controller_class = Class.new do
        include ControllerHelpers

        attr_reader :session

        def initialize(initial_session)
          @session = initial_session
        end

        def reset_session
          @session = {}
        end
      end

      redirect_key = Helpers.redirect_session_key(User)
      controller = controller_class.new({
        redirect_key => "/secret",
        "flash" => {"notice" => "hi"},
        "attacker_key" => "evil",
        cart_id: 42
      })

      with_config(preserve_session_keys: [:cart_id]) do
        controller.sign_in(pwless_session)
      end

      assert_equal pwless_session.id, controller.session[Helpers.session_key(User)]
      assert_equal "/secret", controller.session[redirect_key]
      assert_equal({"notice" => "hi"}, controller.session["flash"])
      assert_equal 42, controller.session[:cart_id]
      assert_nil controller.session["attacker_key"]
    end

    test("#authenticate_by_session enforces subclass check for STI models") do
      super_user_class = Class.new(User)

      alice = users(:alice)
      pwless_session = Session.create!(authenticatable: alice)
      session_store = {Helpers.session_key(User) => pwless_session.id}

      assert_equal alice, Helpers.authenticate_by_session(User, session_store)
      assert_nil Helpers.authenticate_by_session(super_user_class, session_store)
    end
  end
end
