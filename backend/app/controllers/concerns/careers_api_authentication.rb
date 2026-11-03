# For the careers website's endpoints (Api::V1::Public::*): server-to-server,
# authenticated by the company's careers API key (`Authorization: Bearer
# <key>`, see Careers::ApiKey) instead of a session. The key says which
# company is asking, and each action runs inside that company's tenant, so
# it only ever sees that company's openings.
#
# No session, no cookies, no CSRF — the key is the credential, so the CSRF
# cookie every other response mints is skipped too. Throttled in
# config/initializers/rack_attack.rb.
module CareersApiAuthentication
  extend ActiveSupport::Concern

  included do
    allow_unauthenticated_access
    skip_before_action :set_current_tenant
    skip_before_action :ensure_csrf_cookie
    skip_before_action :verify_csrf_token
    around_action :within_careers_company
  end

  private
    # A missing, unknown and revoked key all get the same answer.
    def within_careers_company
      @careers_company = ::Careers::ApiKey.authenticate(::Careers::ApiKey.token_from(request.authorization))
      unless @careers_company
        return render json: { errors: [ { code: "unauthorized", message: "Missing or invalid API key." } ] },
                      status: :unauthorized
      end

      ::Careers::ApiKey.record_use(@careers_company)
      ActsAsTenant.with_tenant(@careers_company) { yield }
    end

    # There is no signed-in user for BaseController's version to read the
    # company from.
    def append_info_to_payload(payload)
      super
      payload[:company_id] ||= @careers_company&.id
    end
end
