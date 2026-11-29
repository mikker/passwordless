# frozen_string_literal: true

module Passwordless
  # Preview Passwordless emails in Rails' mailer preview UI
  # (e.g. /rails/mailers/passwordless/mailer/sign_in).
  class MailerPreview < ActionMailer::Preview
    def sign_in
      session = Passwordless::Session.new(
        authenticatable: preview_authenticatable,
        identifier: "12345678-1234-4123-8123-123456789abc",
        token: "A7K9P2"
      )

      Passwordless::Mailer.sign_in(session, session.token)
    end

    private

    def preview_authenticatable
      resource_name = Passwordless.context.resources.keys.first
      klass = resource_name.to_s.classify.constantize
      email_field = klass.passwordless_email_field
      klass.new(email_field => "user@example.com")
    end
  end
end
