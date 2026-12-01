# A reporting line fills from the 2nd level up with no gaps (Employee#close_gaps_in_chain):
# an empty level is taken by the one above it. Lines saved before that rule —
# typically a 1st and a 3rd level manager with no 2nd — are closed up here the
# same way, and a repeat of a higher level's manager is dropped. Appraisals are
# untouched: their reviewer chain already skipped the gaps and the repeats.
class CloseGapsInReportingLines < ActiveRecord::Migration[8.1]
  PRIMARY = 0
  SECONDARY = 1
  FINAL = 2
  ADDITIONAL = 5
  FIRST_ADDITIONAL_TIER = 4

  class Assignment < ActiveRecord::Base
    self.table_name = "employee_managers"
  end

  def up
    Assignment.where(manager_level: [ PRIMARY, SECONDARY, FINAL, ADDITIONAL ]).group_by(&:employee_id).each_value do |rows|
      primary = rows.find { |row| row.manager_level == PRIMARY }
      line = rows.select { |row| row.manager_level == SECONDARY } +
             rows.select { |row| row.manager_level == FINAL } +
             rows.select { |row| row.manager_level == ADDITIONAL }.sort_by { |row| [ row.tier.to_i, row.id ] }

      seen = [ primary&.manager_id ].compact
      line = line.reject do |row|
        repeat = seen.include?(row.manager_id)
        seen << row.manager_id
        row.delete if repeat
        repeat
      end

      line.each_with_index do |row, index|
        level = [ SECONDARY, FINAL ][index] || ADDITIONAL
        tier = level == ADDITIONAL ? FIRST_ADDITIONAL_TIER + index - 2 : nil
        next if row.manager_level == level && row.tier == tier

        row.update_columns(manager_level: level, tier: tier, updated_at: Time.current)
      end
    end
  end

  # A data fix: the gaps it closed carried no meaning to restore.
  def down; end
end
