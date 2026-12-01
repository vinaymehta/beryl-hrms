module Api
  module V1
    # The workflow surface. Every action authorizes the specific move against
    # AppraisalPolicy, which knows both the viewer's relationship to the
    # appraisal AND the stage it is currently sitting at — so a final manager
    # can't file a calibration while the primary review is still outstanding.
    class AppraisalsController < Api::V1::BaseController
      rescue_from ::Appraisals::Workflow::Error, with: :render_unprocessable
      rescue_from ::Appraisals::SubmitRevision::Error, with: :render_unprocessable
      rescue_from ::Appraisals::Release::Error, with: :render_unprocessable
      rescue_from ::Appraisals::OverrideScore::Error, with: :render_unprocessable
      rescue_from ::Appraisals::SelfAppraisalImport::Error, with: :render_unprocessable
      rescue_from ::Appraisals::SignLetter::Error, with: :render_unprocessable
      rescue_from ::Appraisals::LetterPdf::Error, with: :render_unprocessable

      # Ten is what fits on a screen without scrolling past the controls. The
      # cap exists so `?perPage=100000` can't be used to pull the whole table
      # and undo the point of paginating.
      DEFAULT_PER_PAGE = 10
      MAX_PER_PAGE = 100

      def index
        authorize Appraisal
        scope = policy_scope(Appraisal).includes(
          :appraisal_cycle, :employee, :revisions
        )
        scope = scope.where(appraisal_cycle_id: params[:cycleId]) if params[:cycleId].present?
        scope = scope.where(status: params[:status]) if params[:status].present?
        scope = scope.where(employee_id: params[:employeeId]) if params[:employeeId].present?

        # ?scope=mine  — the employee's own appraisals ("My Appraisal").
        # ?scope=pending — what is waiting on THIS user as a reviewer, right now.
        case params[:scope]
        when "mine" then scope = scope.where(employee_id: own_employee_id)
        when "pending" then scope = pending_for_reviewer(scope)
        end

        scope = search(scope, params[:q])

        # Paginated in SQL, not in the browser. A company with two thousand
        # employees has two thousand appraisals per cycle, and sending all of
        # them so the client can show ten is a page that gets slower every year
        # until somebody notices.
        page = [ params[:page].to_i, 1 ].max
        per_page = (params[:perPage].presence || DEFAULT_PER_PAGE).to_i.clamp(1, MAX_PER_PAGE)
        # Counted before the limit, and on a scope with no `includes` join
        # duplicating rows — `count` on an eager-loaded relation over a
        # has_many would over-report.
        total_count = scope.reorder(nil).distinct.count
        records = scope.order(created_at: :desc).limit(per_page).offset((page - 1) * per_page)

        render json: {
          # The viewer's own row carries no scores (AppraisalPolicy#hide_scores?).
          data: Api::V1::AppraisalSummarySerializer.new(records, params: list_serializer_params).as_json,
          meta: {
            page: page,
            perPage: per_page,
            totalPages: (total_count / per_page.to_f).ceil,
            totalCount: total_count
          }
        }
      end

      def show
        appraisal = find_appraisal
        authorize appraisal
        render_data(::Appraisals::DetailPresenter.call(appraisal: appraisal, user: Current.user))
      end

      # The employee's own V1.
      #
      # This always CREATES the revision. Passing submit=false used to create one
      # too and merely skip the workflow move, which meant a draft was a numbered
      # immutable version — untenable now the form saves at every step, and
      # already wrong: the manager's read-only reference is the first
      # self_appraisal revision, so a stale draft was what they reviewed against.
      # Work in progress goes to #save_draft instead.
      def submit_self
        appraisal = find_appraisal
        authorize appraisal, :submit_self?

        missing = appraisal.employee.missing_identity_documents
        if missing.any?
          return render json: { errors: [ {
            code: "identity_documents_missing",
            message: "Upload your #{missing.to_sentence} on your profile (Documents) before submitting your self-appraisal."
          } ] }, status: :unprocessable_content
        end

        ActiveRecord::Base.transaction do
          ::Appraisals::SubmitRevision.call(
            appraisal: appraisal, stage: :self_appraisal, author_user: Current.user,
            answers: answer_params, narrative: narrative_params, responses: response_params
          )
          # The draft has served its purpose; leaving it would reopen the
          # half-finished text next time the employee looks at the appraisal.
          appraisal.update!(self_appraisal_draft: {}, self_appraisal_draft_saved_at: nil)
          # Not in review yet, so it takes the employee's chain as it stands now.
          appraisal.employee.refresh_open_appraisal_reviewers
          appraisal.reload

          ::Appraisals::Workflow.new(appraisal: appraisal, to: :employee_submitted, actor: Current.user).call
          to, level = appraisal.first_review_step
          ::Appraisals::Workflow.new(appraisal: appraisal, to: to, level: level, actor: Current.user).call
        end

        ::Audit::Record.call(action: "appraisal.self_submitted", auditable: appraisal, request: request)
        render_detail(appraisal)
      end

      # Work in progress: mutable, unversioned, overwritten on every save, and
      # visible to nobody but its author (DetailPresenter sends it to the
      # subject alone). Nothing here has been submitted, so the workflow does
      # not move and no reviewer ever sees it.
      def save_draft
        appraisal = find_appraisal
        authorize appraisal, :save_self_draft?

        appraisal.update!(
          self_appraisal_draft: {
            "answers" => answer_params.map { |answer| answer.transform_keys(&:to_s) },
            "narrative" => narrative_params.transform_keys(&:to_s),
            "responses" => response_params,
            "step" => params[:step].presence&.to_i
          },
          self_appraisal_draft_saved_at: Time.current
        )

        render_detail(appraisal)
      end

      # A reviewer's work in progress at the stage they own — saved as they step
      # through the form, so leaving half-way loses nothing. Mutable,
      # unversioned, and visible to its author alone (DetailPresenter). The
      # workflow does not move; only #submit_review does that.
      def save_review_draft
        appraisal = find_appraisal
        authorize appraisal, :save_review_draft?

        drafts = appraisal.review_drafts.merge(
          appraisal.review_draft_key => {
            "author_user_id" => Current.user.id,
            "answers" => answer_params.map { |answer| answer.transform_keys(&:to_s) },
            "narrative" => narrative_params.transform_keys(&:to_s),
            "responses" => response_params,
            "step" => params[:step].presence&.to_i,
            "saved_at" => Time.current.iso8601
          }
        )
        appraisal.update!(review_drafts: drafts)

        render_detail(appraisal)
      end

      # Discussion: Admin/HR record the increment and whether to promote, having
      # read every level's recommendation. Stored on the appraisal's
      # compensation decision; the workflow does not move — Release does that.
      #
      # The decision is the appraisal letter's content: the current and new
      # MONTHLY gross, the monthly breakdown printed in the letter's table
      # (which the model checks adds up to the new gross), and the effective
      # and next-appraisal dates the letter states.
      def discussion
        appraisal = find_appraisal
        authorize appraisal, :save_discussion?

        decision = appraisal.compensation_decision || appraisal.build_compensation_decision
        promote = ActiveModel::Type::Boolean.new.cast(params[:promote])
        decision.assign_attributes(
          actor_user: Current.user,
          # Current monthly gross → new monthly gross. The new one arrives as
          # the form computed it (or as HR overrode it); it is not re-derived
          # from the increment here.
          current_compensation: params[:current_compensation].presence,
          approved_increment_percentage: params[:increment_percentage].presence,
          approved_compensation: params[:approved_compensation].presence,
          compensation_breakdown: ::Appraisals::SalaryStructure.normalize_breakdown(breakdown_params) || {},
          effective_date: params[:effective_date].presence,
          next_appraisal_on: params[:next_appraisal_on].presence,
          promotion_recommendation: if promote.nil? then :none elsif promote then :recommended else :not_recommended end,
          proposed_designation_id: promote ? params[:proposed_designation_id].presence : nil,
          promotion_reason: params[:promotion_reason].presence
        )
        decision.save!
        ::Audit::Record.call(action: "appraisal.discussion_saved", auditable: appraisal, request: request)
        render_detail(appraisal)
      end

      # A reviewer's own independent version, at the stage they own.
      def submit_review
        appraisal = find_appraisal
        authorize appraisal, :submit_review?

        ActiveRecord::Base.transaction do
          draft_key = appraisal.review_draft_key
          ::Appraisals::SubmitRevision.call(
            appraisal: appraisal, stage: appraisal.status, author_user: Current.user,
            answers: answer_params, narrative: narrative_params, responses: response_params
          )
          # Submitted, so the draft for this level has served its purpose.
          appraisal.update!(review_drafts: appraisal.review_drafts.except(draft_key))
          to, level = next_step_after_review(appraisal)

          # The last manager is also an Admin/HR final reviewer: they would be
          # asked to review the same appraisal twice in a row. Their manager
          # review is recorded as the Final review as well, and the appraisal
          # moves straight on to the discussion step.
          if to == :final_review && Current.user.permission?("appraisals.view_all")
            ::Appraisals::Workflow.new(
              appraisal: appraisal, to: :final_review, actor: Current.user, announce: false,
              notes: "Final review by the same person as the last manager review"
            ).call
            ::Appraisals::SubmitRevision.call(
              appraisal: appraisal, stage: appraisal.status, author_user: Current.user,
              answers: answer_params, narrative: narrative_params, responses: response_params
            )
            appraisal.update!(review_drafts: appraisal.review_drafts.except(appraisal.review_draft_key))
            to, level = :appraisal_discussion, nil
          end

          ::Appraisals::Workflow.new(
            appraisal: appraisal, to: to, level: level, actor: Current.user, notes: params[:notes]
          ).call
        end

        ::Audit::Record.call(action: "appraisal.review_submitted", auditable: appraisal, request: request)
        render_detail(appraisal)
      end

      # Any explicit workflow move the UI offers (discussion,
      # close). Kept manual on purpose — the workflow routes and notifies, it
      # never decides a review.
      def advance
        appraisal = find_appraisal
        authorize appraisal, :advance?
        ::Appraisals::Workflow.new(
          appraisal: appraisal, to: params[:to], actor: Current.user, notes: params[:notes]
        ).call
        ::Audit::Record.call(action: "appraisal.advanced", auditable: appraisal, request: request)
        render_detail(appraisal)
      end

      # Reopens the self-appraisal. Destroys nothing: the next submission simply
      # becomes the next version number.
      # PATCH /appraisals/:id/skip_final_review — Admin/HR choosing not to write
      # a Final review: the appraisal moves on to Discussion as it would after
      # one, and the last manager's review (and its score) stands as the final.
      def skip_final_review
        appraisal = find_appraisal
        authorize appraisal, :skip_final_review?
        ActiveRecord::Base.transaction do
          appraisal.update!(review_drafts: appraisal.review_drafts.except(appraisal.review_draft_key))
          ::Appraisals::Workflow.new(
            appraisal: appraisal, to: :appraisal_discussion, actor: Current.user,
            notes: params[:notes].presence || "Final review skipped — the last manager review stands"
          ).call
        end
        ::Audit::Record.call(action: "appraisal.final_review_skipped", auditable: appraisal, request: request)
        render_detail(appraisal)
      end

      def return_for_correction
        appraisal = find_appraisal
        authorize appraisal, :return_for_correction?
        ::Appraisals::Workflow.new(
          appraisal: appraisal, to: :self_appraisal_open, actor: Current.user,
          notes: params[:notes].presence || "Returned for correction"
        ).call
        ::Audit::Record.call(action: "appraisal.returned", auditable: appraisal, request: request)
        render_detail(appraisal)
      end

      def override_score
        appraisal = find_appraisal
        authorize appraisal, :override_score?
        ::Appraisals::OverrideScore.call(
          appraisal: appraisal, score: params[:score], reason: params[:reason], actor: Current.user
        )
        ::Audit::Record.call(action: "appraisal.score_overridden", auditable: appraisal, request: request)
        render_detail(appraisal)
      end

      def release
        appraisal = find_appraisal
        authorize appraisal, :release?
        ::Appraisals::Release.call(appraisal: appraisal, actor: Current.user, notes: params[:notes])
        ::Audit::Record.call(action: "appraisal.released", auditable: appraisal, request: request)
        render_detail(appraisal)
      end

      # The employee signs their appraisal letter: multipart, with the
      # signature image (drawn on the pad or uploaded — a PNG or JPG either
      # way), `accept` and `signatureMethod`. Signing is the acknowledgement;
      # see Appraisals::SignLetter for everything it records.
      def sign
        appraisal = find_appraisal
        authorize appraisal, :sign?
        ::Appraisals::SignLetter.call(
          appraisal: appraisal, actor: Current.user,
          signature: params[:signature], accept: params[:accept],
          # Multipart bodies don't pass through the JSON key transform
          # (config/initializers/json_key_transform.rb), so the field may
          # arrive either way round.
          signature_method: params[:signature_method].presence || params[:signatureMethod],
          ip: request.remote_ip, user_agent: request.user_agent
        )
        ::Audit::Record.call(action: "appraisal.letter_signed", auditable: appraisal, request: request)
        render_detail(appraisal)
      end

      # The old acknowledge route, kept so nothing calling it breaks. An
      # appraisal with a letter must be SIGNED — a click is no longer an
      # acknowledgement of it — so that is handed to #sign, signature and all.
      # Only one released before letters existed, with nothing to sign, is
      # still acknowledged the old way.
      def acknowledge
        appraisal = find_appraisal
        return sign if appraisal.letter_pdf.attached?

        authorize appraisal, :acknowledge?
        ActiveRecord::Base.transaction do
          appraisal.update!(acknowledged_at: Time.current, acknowledgement_note: params[:note])
          ::Appraisals::Workflow.new(
            appraisal: appraisal, to: :employee_acknowledged, actor: Current.user, notes: params[:note]
          ).call
        end
        ::Audit::Record.call(action: "appraisal.acknowledged", auditable: appraisal, request: request)
        render_detail(appraisal)
      end

      # GET /appraisals/:id/letter — the letter PDF: the signed copy once there
      # is one, otherwise the letter as issued. Inline by default so it can be
      # shown in the sign panel's <iframe>; `?download=1` saves it instead.
      #
      # `?draft=1` is Admin/HR's preview at the Discussion step, rendered from
      # the SAVED decision and stored nowhere — what the employee would be sent
      # if it were released now.
      #
      # Streamed through here rather than redirected to a storage URL, for the
      # reason DocumentsController#download gives.
      def letter
        appraisal = find_appraisal
        draft = ActiveModel::Type::Boolean.new.cast(params[:draft])
        authorize appraisal, draft ? :preview_letter? : :view_letter?

        if draft
          bytes = ::Appraisals::LetterPdf.call(appraisal)
          filename = ::Appraisals::Release.letter_filename(appraisal, suffix: "draft")
        else
          file = appraisal.signed_letter_pdf.attached? ? appraisal.signed_letter_pdf : appraisal.letter_pdf
          unless file.attached?
            return render json: { errors: [ { code: "not_found", message: "This appraisal has no letter yet." } ] },
                          status: :not_found
          end

          bytes = file.download
          filename = file.filename.to_s
          ::Audit::Record.call(action: "appraisal.letter_downloaded", auditable: appraisal, request: request)
        end

        download = ActiveModel::Type::Boolean.new.cast(params[:download])
        allow_app_framing! unless download
        send_data bytes, filename: filename, type: "application/pdf", disposition: download ? "attachment" : "inline"
      end

      # §17/§18. Increment and promotion are independent, and what was
      # RECOMMENDED is stored apart from what was APPROVED.
      #
      # The before/after diff on the audit entry is the approval history the
      # scope asks for (§17, §27) — recorded through the existing audit log
      # rather than a second history table alongside it.
      def export
        appraisal = find_appraisal
        authorize appraisal, :show?
        # The reviewer whose turn it is gets their review form; anyone else the
        # employee's self-appraisal workbook.
        exporter = ::Appraisals::WorkbookExporter.new(appraisal: appraisal, reviewer: policy(appraisal).submit_review?)
        ::Audit::Record.call(action: "appraisal.workbook_exported", auditable: appraisal, request: request)
        send_data exporter.call,
                  filename: exporter.filename,
                  type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                  disposition: "attachment"
      end

      # Upload → Validate → Parse → PREVIEW. Persists nothing: the parsed rows
      # go back to the employee (or the reviewer whose turn it is), who checks
      # them in the form and submits through #submit_self / #submit_review. The spreadsheet is
      # an input convenience; the database remains the system of record.
      def import_preview
        appraisal = find_appraisal
        reviewer = policy(appraisal).submit_review?
        authorize appraisal, reviewer ? :submit_review? : :submit_self?
        preview = ::Appraisals::SelfAppraisalImport.call(appraisal: appraisal, file: params[:file], reviewer: reviewer)
        ::Audit::Record.call(action: "appraisal.workbook_imported", auditable: appraisal, request: request)
        # Camelised here rather than by Alba: this is a plain Hash from a
        # service, not a serialized record, so it never passes through
        # ApplicationSerializer's `transform_keys :lower_camel`.
        render_data(preview.deep_transform_keys { |key| key.to_s.camelize(:lower) })
      end

      def add_comment
        appraisal = find_appraisal
        authorize appraisal, :show?

        comment_policy = AppraisalCommentPolicy.new(Current.user, appraisal)
        unless comment_policy.create?
          return render json: { errors: [ { code: "forbidden", message: "You can't comment on this appraisal." } ] },
                        status: :forbidden
        end

        # An employee can't mark their own comment management-only; by
        # definition it is one they can see.
        visibility = params[:visibility].presence || "management_only"
        visibility = "employee_visible" unless comment_policy.may_set_management_only?

        appraisal.comments.create!(
          author_user: Current.user, body: params[:body],
          visibility: visibility, appraisal_revision_id: params[:revision_id]
        )
        render_detail(appraisal, status: :created)
      end

      private
        # Searches the PERSON, because that is who a list of appraisals is
        # scanned for. Runs in SQL so it composes with pagination — filtering
        # the ten rows already fetched would silently search one page.
        #
        # ILIKE rather than a tsvector index: this is a per-company table of a
        # few thousand rows at most, and full-text search would be machinery
        # without a problem.
        def search(scope, query)
          term = query.to_s.strip
          return scope if term.blank?

          pattern = "%#{term.downcase.gsub(/[%_\\]/) { |c| "\\#{c}" }}%"
          # LEFT JOIN on users, not an inner one: most employees have a login
          # and some do not, and an inner join would quietly drop the ones who
          # don't from every search result.
          scope
            .joins(:employee)
            .joins("LEFT JOIN users ON users.id = employees.user_id")
            .where(
              "LOWER(employees.first_name) LIKE :q OR LOWER(employees.last_name) LIKE :q " \
              "OR LOWER(employees.first_name || ' ' || employees.last_name) LIKE :q " \
              "OR LOWER(employees.employee_code) LIKE :q " \
              "OR LOWER(COALESCE(employees.personal_email, '')) LIKE :q " \
              "OR LOWER(COALESCE(users.email_address, '')) LIKE :q",
              q: pattern
            )
        end
        def find_appraisal
          policy_scope(Appraisal).includes(
            :appraisal_cycle, :employee,
            :transitions, :score_overrides, revisions: :answers
          ).find(params[:id])
        end

        def render_detail(appraisal, status: :ok)
          render_data(::Appraisals::DetailPresenter.call(appraisal: appraisal.reload, user: Current.user), status: status)
        end

        def own_employee_id = Current.user.employee_record&.id

        # Admin/HR see every row's scores, their own included; anyone else's
        # own row is blanked (AppraisalPolicy#hide_scores?).
        def list_serializer_params
          return {} if Current.user.permission?("appraisals.view_all")

          { hide_scores_for_employee_id: own_employee_id }
        end

        # Free-form keys under one known parent; SalaryStructure keeps only the
        # letter's rows. Nested keys arrive underscored, like the top level.
        def breakdown_params
          value = params[:breakdown]
          value.respond_to?(:to_unsafe_h) ? value.to_unsafe_h : nil
        end

        # The letter preview sits in an <iframe> on the app's own pages, which
        # the global X-Frame-Options: DENY would refuse. Same opt-out, for the
        # same origins, as DocumentsController#allow_app_framing!.
        def allow_app_framing!
          response.headers.delete("X-Frame-Options")
          response.headers["Content-Security-Policy"] = "frame-ancestors 'self' #{FrontendOrigins.all.join(' ')}".strip
        end

        # "Waiting on me" means the appraisal is at the step I own right now:
        # my manager level's turn, or — for Admin/HR — the Final review and
        # discussion. Postgres arrays are 1-based, so reviewer_ids[review_level]
        # is exactly the current reviewer.
        def pending_for_reviewer(scope)
          me = own_employee_id
          mine = me ? scope.where(status: Appraisal.statuses[:manager_review])
                           .where("appraisals.reviewer_ids[appraisals.review_level] = ?", me) : scope.none
          return mine unless Current.user.permission?("appraisals.view_all")

          # Not their own appraisal's Final review — another Admin/HR user does that.
          final = scope.where(status: Appraisal.statuses[:final_review])
          final = final.where.not(employee_id: me) if me
          mine.or(final).or(scope.where(status: Appraisal.statuses[:appraisal_discussion]))
        end

        def next_step_after_review(appraisal)
          case appraisal.status
          when "manager_review" then appraisal.step_after_manager_review
          when "final_review" then [ :appraisal_discussion, nil ]
          else raise ::Appraisals::Workflow::Error, "There is no review to submit at this stage"
          end
        end

        def answer_params
          Array(params[:answers]).map do |answer|
            answer.permit(:question_id, :rating, :comment).to_h.symbolize_keys
          end
        end

        # Free-form by necessity: the keys are whatever the imported workbook
        # defined, so they can't be listed here. SubmitRevision narrows them to
        # the keys the cycle's frozen template actually carries, which is the
        # check that matters.
        def response_params
          params[:responses].respond_to?(:to_unsafe_h) ? params[:responses].to_unsafe_h : {}
        end

        def narrative_params
          params.permit(:summary, :achievements, :strengths, :improvement_areas,
                        :training_needs, :next_period_goals).to_h.symbolize_keys
        end
    end
  end
end
