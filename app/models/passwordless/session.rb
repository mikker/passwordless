# frozen_string_literal: true

module Passwordless
  # The session responsible for holding the connection between the record
  # trying to log in and the unique tokens.
  class Session < ApplicationRecord
    self.table_name = "passwordless_sessions"

    belongs_to(
      :authenticatable,
      polymorphic: true,
      inverse_of: :passwordless_sessions,
      autosave: false
    )

    validates(
      :authenticatable,
      :timeout_at,
      :expires_at,
      :token_digest,
      presence: true
    )

    before_validation :set_defaults

    scope(
      :available,
      lambda { where("expires_at > ?", Time.current) }
    )

    scope(
      :expired,
      lambda { where("expires_at <= ?", Time.current) }
    )

    # Deletes all expired sessions.
    # @return [Integer] number of deleted rows
    def self.prune
      expired.delete_all
    end

    # save the token in memory so we can put it in emails but only save the
    # hashed version in the database
    attr_reader :token

    def token=(plaintext)
      self.token_digest = Passwordless.digest(plaintext)
      @token = plaintext
    end

    def authenticate(token)
      digest = token_digest

      if (max = Passwordless.config.max_token_attempts)
        rows = self.class.where(id: id).where("failed_attempts < ?", max).update_all("failed_attempts = failed_attempts + 1")
        raise Errors::TooManyAttemptsError if rows == 0

        reload
      end

      return false if token.blank? || digest.blank?

      ActiveSupport::SecurityUtils.secure_compare(digest, Passwordless.digest(token))
    end

    def max_attempts_exceeded?
      max = Passwordless.config.max_token_attempts
      max && failed_attempts >= max
    end

    def expired?
      expires_at <= Time.current
    end

    def timed_out?
      timeout_at <= Time.current
    end

    def claim!
      rows_updated = self.class.where(id: id, claimed_at: nil).update_all(claimed_at: Time.current)
      raise Errors::TokenAlreadyClaimedError if rows_updated == 0

      reload
    end

    def claimed?
      !!claimed_at
    end

    def available?
      !expired?
    end

    def to_param
      identifier
    end

    private

    def set_defaults
      self.identifier ||= SecureRandom.uuid
      self.expires_at ||= Passwordless.config.expires_at.call
      self.timeout_at ||= Passwordless.config.timeout_at.call

      return if token_digest

      self.token = loop do
        token = Passwordless.config.token_generator.call(self)
        break token unless Session.available.exists?(token_digest: Passwordless.digest(token))
      end
    end
  end
end
