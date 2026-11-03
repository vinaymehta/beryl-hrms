# Job openings become per company, like everything else: each company's
# careers website reads its own through its own API key. Code and slug are
# unique within a company rather than across all of them.
#
# Existing openings are given the company that made them, worked out from
#   1. the audit log — whoever created or duplicated the opening;
#   2. the applications sent for it — the company they were filed under;
#   3. failing both, the one company named "Beryl Systems", whose website
#      this feature was built for.
# Anything still unassigned stops the migration rather than being guessed.
class AddCompanyToJobOpenings < ActiveRecord::Migration[8.1]
  FALLBACK_COMPANY_NAME = "Beryl Systems".freeze

  def up
    add_reference :job_openings, :company, foreign_key: true, index: false
    backfill_company_ids
    change_column_null :job_openings, :company_id, false

    remove_index :job_openings, :code
    remove_index :job_openings, :slug
    add_index :job_openings, %i[company_id code], unique: true
    add_index :job_openings, %i[company_id slug], unique: true
  end

  def down
    remove_index :job_openings, %i[company_id slug]
    remove_index :job_openings, %i[company_id code]
    add_index :job_openings, :code, unique: true
    add_index :job_openings, :slug, unique: true
    remove_reference :job_openings, :company, foreign_key: true, index: false
  end

  private
    def backfill_company_ids
      execute <<~SQL
        UPDATE job_openings SET company_id = source.company_id
        FROM (
          SELECT DISTINCT ON (audit_logs.auditable_id) audit_logs.auditable_id AS job_opening_id, users.company_id
          FROM audit_logs
          JOIN users ON users.id = audit_logs.actor_id
          WHERE audit_logs.auditable_type = 'JobOpening'
            AND audit_logs.action IN ('job_opening.created', 'job_opening.duplicated')
          ORDER BY audit_logs.auditable_id, audit_logs.created_at
        ) source
        WHERE job_openings.id = source.job_opening_id AND job_openings.company_id IS NULL
      SQL

      execute <<~SQL
        UPDATE job_openings SET company_id = source.company_id
        FROM (
          SELECT job_opening_id, MIN(company_id) AS company_id
          FROM job_applications
          WHERE job_opening_id IS NOT NULL
          GROUP BY job_opening_id
          HAVING COUNT(DISTINCT company_id) = 1
        ) source
        WHERE job_openings.id = source.job_opening_id AND job_openings.company_id IS NULL
      SQL

      if unassigned_count.positive?
        fallback = select_values("SELECT id FROM companies WHERE name = #{quote(FALLBACK_COMPANY_NAME)}")
        if fallback.size == 1
          execute "UPDATE job_openings SET company_id = #{Integer(fallback.first)} WHERE company_id IS NULL"
        end
      end

      if (count = unassigned_count).positive?
        raise ActiveRecord::MigrationError,
              "#{count} job opening(s) have no audit trail or applications to say which company they belong to, " \
              "and there isn't exactly one company named #{FALLBACK_COMPANY_NAME.inspect} to give them to. " \
              "Set job_openings.company_id for them by hand, then run the migration again."
      end

      mismatched = select_value(<<~SQL).to_i
        SELECT COUNT(*) FROM job_applications
        JOIN job_openings ON job_openings.id = job_applications.job_opening_id
        WHERE job_applications.company_id <> job_openings.company_id
      SQL
      return if mismatched.zero?

      raise ActiveRecord::MigrationError,
            "#{mismatched} job application(s) belong to a different company than the opening they were sent for. " \
            "Fix job_applications.company_id or job_openings.company_id for them by hand, then run the migration again."
    end

    def unassigned_count
      select_value("SELECT COUNT(*) FROM job_openings WHERE company_id IS NULL").to_i
    end
end
