# frozen_string_literal: true

class AddFailedAttemptsAndIndexesToPasswordlessSessions < ActiveRecord::Migration[7.2]
  def change
    add_column(:passwordless_sessions, :failed_attempts, :integer, default: 0, null: false)
    # Many 1.x apps already added their own token_digest index.
    add_index(:passwordless_sessions, :token_digest, if_not_exists: true)
    add_index(:passwordless_sessions, :expires_at, if_not_exists: true)
  end
end
