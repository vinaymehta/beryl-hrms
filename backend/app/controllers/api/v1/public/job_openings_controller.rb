module Api
  module V1
    module Public
      # Read-only — the careers website's source of openings: the active
      # openings of the company whose API key is sent (see
      # CareersApiAuthentication).
      #
      # Only active openings exist as far as this controller is concerned: a
      # paused one answers the same 404 as a slug that was never used.
      class JobOpeningsController < Api::V1::BaseController
        include CareersApiAuthentication

        # GET /api/v1/public/job_openings
        def index
          render_data(serialize(JobOpening.active.ordered))
        end

        # GET /api/v1/public/job_openings/:slug
        def show
          render_data(serialize(JobOpening.active.find_by!(slug: params[:slug].to_s.downcase)))
        end

        private
          def serialize(records)
            Api::V1::Public::JobOpeningSerializer.new(records).as_json
          end
      end
    end
  end
end
