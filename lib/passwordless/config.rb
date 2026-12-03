require "passwordless/short_token_generator"

module Passwordless
  module Options
    module ClassMethods
      def option(name, default: nil)
        attr_accessor(name)
        schema[name] = default
      end

      def schema
        @schema ||= {}
      end
    end

    def set_defaults!
      self.class.schema.each do |name, default|
        value = default.is_a?(Array) || default.is_a?(Hash) ? default.dup : default
        instance_variable_set("@#{name}", value)
      end
    end

    def self.included(cls)
      cls.extend(ClassMethods)
    end
  end

  class Configuration
    include Options

    option :default_from_address, default: "CHANGE_ME@example.com"
    option :parent_controller, default: "ApplicationController"
    option :parent_mailer, default: "ActionMailer::Base"
    option :token_generator, default: ShortTokenGenerator.new
    option :max_token_attempts, default: 5

    option :expires_at, default: lambda { 1.year.from_now }
    option :timeout_at, default: lambda { 10.minutes.from_now }

    option :redirect_back_after_sign_in, default: true
    option :preserve_session_keys, default: []
    option :redirect_to_response_options, default: {}
    option :success_redirect_path, default: "/"
    option :failure_redirect_path, default: "/"
    option :sign_out_redirect_path, default: "/"
    option(
      :after_session_save,
      default: lambda do |session, _request|
        Mailer.sign_in(session, session.token).deliver_later
      end
    )

    option :paranoid, default: false

    option(
      :after_session_confirm,
      default: lambda do |_session, _request|
      end
    )

    REMOVED_OPTIONS = {
      restrict_token_reuse: "Tokens are always single-use now.",
      combat_brute_force_attacks: "Failed guesses are capped per session by `config.max_token_attempts` instead."
    }.freeze

    def initialize
      set_defaults!
    end

    private

    def method_missing(name, *args)
      option = name.to_s.delete_suffix("=").to_sym
      return super unless REMOVED_OPTIONS.key?(option)

      raise(
        NoMethodError.new(
          "Passwordless 2.0 removed `config.#{option}`. #{REMOVED_OPTIONS[option]} " \
          "Remove it from your Passwordless configuration. See docs/upgrading_to_2_0.md " \
          "(https://github.com/mikker/passwordless/blob/master/docs/upgrading_to_2_0.md).",
          name,
          receiver: self
        )
      )
    end
  end

  module Configurable
    attr_writer :config

    def config
      @config ||= Configuration.new
    end

    def configure
      yield(config)
    end

    def reset_config!
      @config = Configuration.new
    end
  end
end
