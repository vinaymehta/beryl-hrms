class Rack::Attack
  # Login-specific throttling is already handled by Rails' built-in
  # `rate_limit` on the sessions/passwords controllers (see
  # docs/ARCHITECTURE.md). This is the broader net: general API abuse across
  # every endpoint, by IP.
  throttle("api/ip", limit: 300, period: 5.minutes) do |req|
    req.ip if req.path.start_with?("/api/") && !req.path.start_with?("/api/v1/public/")
  end

  # The careers website's endpoints (Api::V1::Public::*) have their own
  # budgets rather than sharing the one above: they are server-to-server, so
  # a website sends all its visitors' requests from one IP, and they are
  # authenticated by a company's careers API key, not a session.
  #
  # Metered per key, by its SHA-256 digest (see Careers::ApiKey) — never the
  # key itself, which would otherwise sit in Redis as part of the counter's
  # name. An unknown key gets a bucket of its own here, so hammering with
  # made-up keys is what careers/unauthenticated below is for.
  CAREERS_PATH_PREFIX = "/api/v1/public/".freeze
  CAREERS_APPLICATION_PATH = %r{\A/api/v1/public/job_openings/[^/]+/applications/?\z}

  class Request < ::Rack::Request
    def careers?
      path.start_with?(CAREERS_PATH_PREFIX)
    end

    def careers_application?
      post? && path.match?(CAREERS_APPLICATION_PATH)
    end

    def careers_token
      Careers::ApiKey.token_from(get_header("HTTP_AUTHORIZATION"))
    end

    def careers_key_digest
      token = careers_token
      Careers::ApiKey.digest(token) if token
    end

    # The company whose key was sent, or nil — looked up once per request,
    # however many throttles ask.
    def careers_company
      return env["hrms.careers_company"] if env.key?("hrms.careers_company")

      env["hrms.careers_company"] = Careers::ApiKey.authenticate(careers_token)
    end
  end

  throttle("careers/key/read", limit: 120, period: 1.minute) do |req|
    req.careers_key_digest if req.careers? && req.get?
  end

  throttle("careers/key/apply", limit: 60, period: 1.minute) do |req|
    req.careers_key_digest if req.careers_application?
  end

  # Applications arrive from the website's server, so its IP says nothing
  # about who is applying: the server forwards the applicant's own as
  # `applicant_ip`. That value is only trusted alongside a valid key —
  # otherwise anyone could spend a real applicant's allowance by sending
  # their address — and without one the request IP counts instead. Per
  # company, so applying through one company's website doesn't use up an
  # allowance on another's.
  throttle("careers/applicant", limit: 5, period: 10.minutes) do |req|
    next unless req.careers_application?

    company = req.careers_company
    forwarded = begin
      req.params["applicant_ip"] if company
    rescue StandardError
      # A malformed body is the controller's to refuse, not this filter's.
      nil
    end
    forwarded.is_a?(String) && forwarded.strip.present? ? "applicant:#{company.id}:#{forwarded.strip}" : "ip:#{req.ip}"
  end

  # Requests without a valid key, by IP: a website that is set up right never
  # sends one, so this can be tight.
  throttle("careers/unauthenticated", limit: 30, period: 5.minutes) do |req|
    req.ip if req.careers? && req.careers_company.nil?
  end

  # And a ceiling on everything one IP sends, keys or not — above what a
  # single key may use, as one host can serve more than one company's site.
  throttle("careers/ip", limit: 600, period: 1.minute) do |req|
    req.ip if req.careers?
  end

  self.throttled_responder = lambda do |request|
    [
      429,
      { "Content-Type" => "application/json" },
      [ { errors: [ { code: "rate_limited", message: "Too many requests. Please try again shortly." } ] }.to_json ]
    ]
  end
end

# Redis everywhere EXCEPT test. Pointing the test suite at the same Redis as
# the dev server made the throttle counter shared and persistent across runs:
# a suite that legitimately makes a few hundred authenticated requests would
# trip the 300/5min limit and fail unrelated examples with 429s, and running
# the suite twice inside five minutes could fail it outright. An in-memory
# store per test process keeps Rack::Attack exercised while making the suite
# hermetic. (config/environments/test.rb already sets cache_store :null_store
# for the app's own cache; Rack::Attack keeps its own store, hence this line.)
Rack::Attack.cache.store =
  if Rails.env.test?
    ActiveSupport::Cache::MemoryStore.new
  else
    ActiveSupport::Cache::RedisCacheStore.new(url: ENV.fetch("REDIS_URL"))
  end
