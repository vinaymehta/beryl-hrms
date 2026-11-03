module Api
  module V1
    module Public
      # Server-to-server: the careers website's own server forwards each
      # application form here with the company's API key (see
      # CareersApiAuthentication), so the key never reaches a browser. The
      # applicant becomes a candidate of the key's company.
      #
      # snake_case in and out, like Public::JobOpeningsController. Checked in
      # this order, so nothing about openings is revealed without the key:
      #   401 bad key → 404 unknown or paused opening → 422 invalid fields →
      #   409 already applied → 201 received
      class JobApplicationsController < Api::V1::BaseController
        include CareersApiAuthentication

        # POST /api/v1/public/job_openings/:job_opening_slug/applications
        def create
          opening = JobOpening.active.find_by!(slug: params[:job_opening_slug].to_s.downcase)
          result = ::JobApplications::Submit.call(opening: opening, params: params, request_ip: request.remote_ip)

          case result.status
          when :created
            render json: { data: { application_id: result.application.id, status: "received" } }, status: :created
          when :duplicate
            render json: { errors: [ { code: "already_applied", message: "You've already applied for this role." } ] },
                   status: :conflict
          else
            render json: { errors: result.errors }, status: :unprocessable_content
          end
        end
      end
    end
  end
end
