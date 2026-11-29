$LOAD_PATH.push(File.expand_path("../lib", __FILE__))

# Maintain your gem's version:
require "passwordless/version"

# Describe your gem and declare its dependencies:
Gem::Specification.new do |s|
  s.name = "passwordless"
  s.version = Passwordless::VERSION
  s.authors = ["Mikkel Malmberg"]
  s.email = ["mikkel@brnbw.com"]
  s.homepage = "https://github.com/mikker/passwordless"
  s.summary = "Add authentication to your app without all the ickyness of passwords."
  s.license = "MIT"

  s.files = Dir["{app,config,db,lib}/**/*", "MIT-LICENSE", "Rakefile", "README.md"]
  s.metadata = {
    "source_code_uri" => "https://github.com/mikker/passwordless",
    "changelog_uri" => "https://github.com/mikker/passwordless/blob/master/CHANGELOG.md",
    "bug_tracker_uri" => "https://github.com/mikker/passwordless/issues",
    "rubygems_mfa_required" => "true"
  }

  s.required_ruby_version = ">= 3.2"

  s.add_dependency("rails", ">= 7.2")
  s.add_dependency("bcrypt", ">= 3.1.11")
end
