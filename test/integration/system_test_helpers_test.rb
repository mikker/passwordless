require "test_helper"
require "capybara/rails"
require "passwordless/test_helpers"

# A rack_test driver that behaves like an async browser: after a form
# submission it keeps reporting the previous URL for a few reads, as if the
# navigation were still in flight.
class LaggingRackTestDriver < Capybara::RackTest::Driver
  class Browser < Capybara::RackTest::Browser
    attr_reader :stale_reads

    def submit(...)
      stale_url = current_url
      super
      @stale_url = stale_url
      @stale_reads = 3
    end

    def current_url
      return super unless @stale_reads.to_i.positive?

      @stale_reads -= 1
      @stale_url
    end
  end

  def browser
    @browser ||= Browser.new(self)
  end

  def wait?
    true
  end
end

Capybara.register_driver(:lagging_rack_test) { |app| LaggingRackTestDriver.new(app) }

class SystemTestHelpersTest < ActionDispatch::SystemTestCase
  driven_by :lagging_rack_test

  fixtures :users

  test("passwordless_sign_in waits for the confirmation to finish navigating") do
    alice = users(:alice)

    passwordless_sign_in(alice)

    assert_equal 0, page.driver.browser.stale_reads
    assert_equal "/", current_path
    assert_content "Current user: #{alice.email}"
  end
end
