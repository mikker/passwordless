module Passwordless
  class TokenDigest
    ALGORITHM = "SHA256"

    def initialize(str, _internal: false)
      unless _internal
        Passwordless.deprecator.warn(
          "`Passwordless::TokenDigest` is deprecated and will be removed in Passwordless 2.0. Use `Passwordless.digest(token)` instead."
        )
      end
      @str = str
    end

    def digest
      key = self.class.key()
      OpenSSL::HMAC.hexdigest(ALGORITHM, key, @str.to_s)
    end

    def self.key
      @key ||= ActiveSupport::KeyGenerator.new(Rails.application.secret_key_base).generate_key("passwordless")
    end
  end
end
