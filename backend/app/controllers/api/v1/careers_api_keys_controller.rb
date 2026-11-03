module Api
  module V1
    # Settings → Careers API: the current company's key for its careers
    # website (see Careers::ApiKey). The full key is in one response only —
    # the one that generates it — and never in a log or the audit trail, which
    # record its displayed prefix instead.
    class CareersApiKeysController < Api::V1::BaseController
      before_action -> { authorize current_company, policy_class: CareersApiKeyPolicy }
      after_action -> { response.headers["Cache-Control"] = "no-store" }

      # GET /api/v1/careers_api_key
      def show
        render_data({
          prefix: current_company.careers_api_key_prefix,
          createdAt: current_company.careers_api_key_created_at,
          lastUsedAt: current_company.careers_api_key_last_used_at,
          active: current_company.careers_api_key_digest.present?
        })
      end

      # POST /api/v1/careers_api_key — a new key, replacing the current one.
      # Locked so two admins regenerating at once can't both be shown a key
      # only one of them holds.
      def create
        key = nil
        current_company.with_lock do
          previous = current_company.careers_api_key_prefix
          key = ::Careers::ApiKey.generate!(current_company)
          audit(previous ? "careers_api_key.regenerated" : "careers_api_key.generated",
                before_changes: previous && { "prefix" => previous })
        end
        render_data({
          key: key,
          prefix: current_company.careers_api_key_prefix,
          createdAt: current_company.careers_api_key_created_at
        }, status: :created)
      end

      # DELETE /api/v1/careers_api_key — revoked at once. Nothing to do
      # without a key, which answers the same.
      def destroy
        current_company.with_lock do
          previous = current_company.careers_api_key_prefix
          next unless previous

          ::Careers::ApiKey.revoke!(current_company)
          audit("careers_api_key.revoked", before_changes: { "prefix" => previous })
        end
        head :no_content
      end

      private
        def audit(action, before_changes: nil)
          ::Audit::Record.call(
            action: action, auditable: current_company, request: request, before_changes: before_changes,
            after_changes: current_company.careers_api_key_prefix && { "prefix" => current_company.careers_api_key_prefix }
          )
        end
    end
  end
end
