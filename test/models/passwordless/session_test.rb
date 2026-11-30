require "test_helper"

module Passwordless
  class SessionTest < ActiveSupport::TestCase
    test("scope: available") do
      available = create_session
      _timed_out = create_session(expires_at: 1.hour.ago)

      assert_equal [available], Session.available.all
    end

    test("scope: expired and .prune") do
      available = create_session
      expired = create_session(expires_at: 1.hour.ago)

      assert_includes Session.expired, expired
      refute_includes Session.expired, available

      expected_count = Session.expired.count
      assert_equal expected_count, Session.prune
      assert_empty Session.expired
      assert_includes Session.all, available
    end

    test("#authenticate increments failed_attempts and raises TooManyAttemptsError at limit") do
      session = create_session(token: "hi")

      with_config(max_token_attempts: 2) do
        refute session.authenticate("wrong")
        assert_equal 1, session.failed_attempts

        refute session.authenticate("wrong-again")
        assert_equal 2, session.failed_attempts

        assert_raises(Passwordless::Errors::TooManyAttemptsError) do
          session.authenticate("hi")
        end
      end
    end

    test("#authenticate enforces max_token_attempts atomically against stale references") do
      session_a = create_session(token: "hi")
      session_b = Session.find(session_a.id)

      with_config(max_token_attempts: 1) do
        refute session_a.authenticate("wrong")

        assert_raises(Passwordless::Errors::TooManyAttemptsError) do
          session_b.authenticate("hi")
        end
      end
    end

    test("preserves identifier on subsequent updates") do
      session = create_session
      original_identifier = session.identifier

      session.update!(expires_at: Time.current)
      assert_equal original_identifier, session.reload.identifier
    end

    test("#authenticate") do
      session = create_session(token: "hi")

      assert session.authenticate("hi")
      refute session.authenticate("no")
      refute session.authenticate(nil)
      refute session.authenticate("")

      session.token_digest = nil
      refute session.authenticate("hi")
    end

    test("#expired?, #available?, #timed_out? and #claimed?") do
      fresh = create_session
      refute fresh.expired?
      assert fresh.available?
      refute fresh.timed_out?
      refute fresh.claimed?

      assert create_session(expires_at: 1.hour.ago).expired?
      refute create_session(expires_at: 1.hour.ago).available?
      assert create_session(timeout_at: 1.hour.ago).timed_out?
      assert create_session(claimed_at: 1.hour.ago).claimed?
    end

    test("sets defaults") do
      session = Session.new
      session.validate

      refute_nil session.expires_at
      refute_nil session.timeout_at
      refute_nil session.token
      refute_nil session.token_digest
    end

    test("with a custom token generator") do
      class AlwaysMeGenerator
        def call(_session)
          "ALWAYS ME"
        end
      end

      session = Session.new
      with_config(token_generator: AlwaysMeGenerator.new) { session.validate }

      assert_equal "ALWAYS ME", session.token
      assert_equal Passwordless.digest("ALWAYS ME"), session.token_digest
    end

    test("setting token manually") do
      session = Session.new(token: "hi")
      assert_equal "hi", session.token
      assert_equal Passwordless.digest("hi"), session.token_digest
    end

    test("with custom expires_at and timeout_at functions") do
      expires_at = Time.utc(2100, 1, 1)
      timeout_at = Time.utc(2099, 1, 1)

      session = Session.new
      with_config(expires_at: -> { expires_at }, timeout_at: -> { timeout_at }) { session.validate }

      assert_equal expires_at, session.expires_at
      assert_equal timeout_at, session.timeout_at
    end

    test("#claim! - with unclaimed session") do
      unclaimed_session = create_session
      unclaimed_session.claim!

      refute_nil unclaimed_session.claimed_at
    end

    test("#claim! - with claimed session") do
      claimed_session = create_session(claimed_at: 1.hour.ago)

      assert_raises(Passwordless::Errors::TokenAlreadyClaimedError) do
        claimed_session.claim!
      end
    end

    test("#claim! - raises when already claimed in database by another reference") do
      session_a = create_session
      session_b = Session.find(session_a.id)

      session_a.claim!
      refute_nil session_a.claimed_at

      assert_raises(Passwordless::Errors::TokenAlreadyClaimedError) do
        session_b.claim!
      end
    end

    def create_session(attrs = {})
      user = User.create(email: next_email("valid"))
      Session.create!(attrs.reverse_merge(authenticatable: user))
    end
  end
end
