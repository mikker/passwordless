require "test_helper"

class GemspecTest < ActiveSupport::TestCase
  test("packages the upgrade guides but not internal docs") do
    spec = Dir.chdir(File.expand_path("..", __dir__)) { Gem::Specification.load("passwordless.gemspec") }
    docs = spec.files.grep(%r{\Adocs/})

    assert_equal %w[docs/upgrading_to_1_0.md docs/upgrading_to_2_0.md], docs.sort
  end
end
