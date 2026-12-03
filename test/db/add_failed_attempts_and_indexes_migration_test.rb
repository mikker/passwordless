require "test_helper"
require File.expand_path("../../db/migrate/20171104221735_create_passwordless_sessions", __dir__)
require File.expand_path("../../db/migrate/20260401000000_add_failed_attempts_and_indexes_to_passwordless_sessions", __dir__)

class AddFailedAttemptsAndIndexesMigrationTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  class ScratchDatabase < ActiveRecord::Base
    self.abstract_class = true
    establish_connection(adapter: "sqlite3", database: ":memory:")
  end

  setup do
    @verbose = ActiveRecord::Migration.verbose
    ActiveRecord::Migration.verbose = false
    @connection = ScratchDatabase.lease_connection
    migrate(CreatePasswordlessSessions, :up)
  end

  teardown do
    @connection.drop_table(:passwordless_sessions, if_exists: true)
    ActiveRecord::Migration.verbose = @verbose
  end

  test("adds failed_attempts and indexes to a fresh 1.x table") do
    migrate(AddFailedAttemptsAndIndexesToPasswordlessSessions, :up)

    assert @connection.column_exists?(:passwordless_sessions, :failed_attempts, :integer, null: false)
    assert @connection.index_exists?(:passwordless_sessions, :token_digest)
    assert @connection.index_exists?(:passwordless_sessions, :expires_at)
  end

  test("succeeds when a 1.x app already indexed token_digest") do
    @connection.add_index(:passwordless_sessions, :token_digest)
    assert @connection.index_name_exists?(:passwordless_sessions, "index_passwordless_sessions_on_token_digest")

    migrate(AddFailedAttemptsAndIndexesToPasswordlessSessions, :up)

    assert @connection.column_exists?(:passwordless_sessions, :failed_attempts)
    assert_equal 1, @connection.indexes(:passwordless_sessions).count { |index| index.columns == ["token_digest"] }
    assert @connection.index_exists?(:passwordless_sessions, :expires_at)
  end

  private

  def migrate(migration, direction)
    migration.new.exec_migration(@connection, direction)
  end
end
