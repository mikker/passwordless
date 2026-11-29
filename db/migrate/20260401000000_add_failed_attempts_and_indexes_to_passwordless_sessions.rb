# frozen_string_literal: true

class AddFailedAttemptsAndIndexesToPasswordlessSessions < ActiveRecord::Migration[7.2]
  def change
    add_column(:passwordless_sessions, :failed_attempts, :integer, default: 0, null: false)
    add_index(:passwordless_sessions, :token_digest)
    add_index(:passwordless_sessions, :expires_at)
  end
end
