module Careers
  # A company's key for its careers website. The website's server sends it as
  # `Authorization: Bearer <key>` (see CareersApiAuthentication), and the key
  # alone says which company is asking — there is nothing else to configure.
  #
  # Generated in Settings → Careers API by an admin. Only a SHA-256 digest is
  # stored: the key is random and long, so a plain digest is as good as a slow
  # password hash and can be looked up by index. The full key is in exactly
  # one response, the one that generates it. Generating again replaces the
  # digest, so the old key stops working at once; revoking clears it.
  module ApiKey
    PREFIX = "hrms_careers_".freeze
    RANDOM_LENGTH = 40
    # Kept in the clear so Settings can show which key is current:
    # hrms_careers_ and the first four random characters.
    DISPLAY_LENGTH = PREFIX.length + 4
    # How stale "last used" may get — written at most this often, not on
    # every request.
    LAST_USED_PRECISION = 1.minute

    module_function

    # The new key. Replaces the company's current one, if any.
    def generate!(company)
      key = PREFIX + SecureRandom.alphanumeric(RANDOM_LENGTH)
      company.update!(
        careers_api_key_digest: digest(key),
        careers_api_key_prefix: key.first(DISPLAY_LENGTH),
        careers_api_key_created_at: Time.current,
        careers_api_key_last_used_at: nil
      )
      key
    end

    def revoke!(company)
      company.update!(careers_api_key_digest: nil, careers_api_key_prefix: nil,
                      careers_api_key_created_at: nil, careers_api_key_last_used_at: nil)
    end

    def digest(token)
      OpenSSL::Digest::SHA256.hexdigest(token)
    end

    # The bearer token from an Authorization header, or nil.
    def token_from(header)
      header.to_s[/\ABearer\s+(\S+)\z/, 1]
    end

    # The company whose key this is, or nil. Companies aren't tenant-scoped,
    # but the lookup is the one that decides the tenant, so it is made
    # outside any.
    def authenticate(token)
      return nil unless token.is_a?(String) && token.start_with?(PREFIX)

      expected = digest(token)
      company = ActsAsTenant.without_tenant { Company.find_by(careers_api_key_digest: expected) }
      company if company && ActiveSupport::SecurityUtils.secure_compare(company.careers_api_key_digest, expected)
    end

    def record_use(company)
      last_used = company.careers_api_key_last_used_at
      return if last_used && last_used > LAST_USED_PRECISION.ago

      company.update_column(:careers_api_key_last_used_at, Time.current)
    end
  end
end
