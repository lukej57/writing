# Usage: VERSION=0|1|2 bundle exec ruby naive_test.rb
# Each version must pass its own tests and every earlier version's.

require_relative "support"

VERSION = Integer(ENV.fetch("VERSION"))
require_relative "naive/v#{VERSION}"

class NaiveTest < Minitest::Test
  def setup
    [LeaveRequest, Employee, PublicHoliday, BlackoutPeriod].each(&:delete_all)
    LeaveMailer.deliveries.clear
    PayrollClient.pushes.clear

    @manager = Employee.create!(name: "Mia", region: "QLD", hours_per_day: 7.6, leave_balance: 100)
    @employee = Employee.create!(name: "Sam", region: "QLD", hours_per_day: 7.6, leave_balance: 40)
  end

  # Monday 21 Dec 2026 to Friday 25 Dec 2026.
  def request_for(employee = @employee, starts_on: Date.new(2026, 12, 21), ends_on: Date.new(2026, 12, 25))
    LeaveRequest.create!(employee: employee, starts_on: starts_on, ends_on: ends_on)
  end

  def mail_names
    LeaveMailer.deliveries.map(&:name)
  end

  # The first version.

  def test_approves_and_deducts_the_working_days
    request = request_for
    request.approve!(@manager)

    assert request.reload.approved?
    assert_equal @manager, request.approved_by
    assert_equal 2, @employee.reload.leave_balance # 40 - 5 * 7.6
    assert_equal [:approved], mail_names
    assert_equal [[request]], PayrollClient.pushes
  end

  def test_skips_weekends_and_public_holidays
    PublicHoliday.create!(date: Date.new(2026, 12, 25), region: "QLD")
    PublicHoliday.create!(date: Date.new(2026, 12, 24), region: "NSW")
    request = request_for(ends_on: Date.new(2026, 12, 27))
    request.approve!(@manager)

    assert_equal 9.6, @employee.reload.leave_balance # 40 - 4 * 7.6
  end

  def test_declines_when_the_balance_is_short
    @employee.update!(leave_balance: 30)
    request = request_for
    request.approve!(@manager)

    assert request.reload.declined?
    assert_equal 30, @employee.reload.leave_balance
    assert_equal [:declined], mail_names
    assert_empty PayrollClient.pushes
  end

  def test_a_later_edit_does_not_push_to_payroll_again
    request = request_for
    request.approve!(@manager)
    request.update!(ends_on: Date.new(2026, 12, 24))

    assert_equal 1, PayrollClient.pushes.size
  end

  # After the first change.

  if VERSION >= 1
    def test_warns_about_a_blackout_but_still_approves
      BlackoutPeriod.create!(name: "stocktake", starts_on: Date.new(2026, 12, 24), ends_on: Date.new(2026, 12, 31))
      request = request_for
      outcome = request.approve!(@manager)

      assert request.reload.approved?
      assert_equal ["Leave is discouraged during stocktake"], outcome.warnings
      assert_equal ["Leave is discouraged during stocktake"], LeaveMailer.deliveries.last.args.last
    end

    def test_ignores_a_blackout_that_does_not_overlap
      BlackoutPeriod.create!(name: "stocktake", starts_on: Date.new(2027, 1, 4), ends_on: Date.new(2027, 1, 8))

      assert_empty request_for.preview.warnings
    end

    def test_preview_reports_an_approval_without_performing_it
      request = request_for
      outcome = request.preview

      assert_equal :approved, outcome.status
      assert_equal 38, outcome.hours
      assert_equal 2, outcome.balance_after
      assert request.reload.pending?
      assert_equal 40, @employee.reload.leave_balance
      assert_empty LeaveMailer.deliveries
      assert_empty PayrollClient.pushes
    end

    def test_preview_reports_a_decline_without_performing_it
      @employee.update!(leave_balance: 30)
      request = request_for
      outcome = request.preview

      assert_equal :declined, outcome.status
      assert_equal 30, outcome.balance_after
      assert request.reload.pending?
      assert_empty LeaveMailer.deliveries
    end
  end

  # After the second change.

  if VERSION >= 2
    def team
      short = Employee.create!(name: "Kit", region: "NSW", hours_per_day: 7.6, leave_balance: 10)
      other = Employee.create!(name: "Ash", region: "NSW", hours_per_day: 7.6, leave_balance: 40)
      [request_for, request_for(short), request_for(other)]
      LeaveRequest.order(:id)
    end

    def test_bulk_approves_with_one_digest_and_one_payroll_push
      requests = team
      outcomes = LeaveRequest.bulk_approve!(requests, @manager)

      assert_equal %i[approved declined approved], outcomes.map(&:status)
      assert_equal %w[approved declined approved], requests.reload.map(&:status)
      assert_equal [:bulk_digest], mail_names
      assert_equal 1, PayrollClient.pushes.size
      assert_equal 2, PayrollClient.pushes.first.size
    end

    def test_bulk_uses_each_employees_own_region
      PublicHoliday.create!(date: Date.new(2026, 12, 25), region: "NSW")
      outcomes = LeaveRequest.bulk_approve!(team, @manager)

      assert_equal [38, 30.4, 30.4], outcomes.map(&:hours)
    end

    def test_bulk_loads_holidays_and_blackouts_once
      requests = team
      holiday_queries = QueryCounter.count(/FROM "public_holidays"/) do
        @blackout_queries = QueryCounter.count(/FROM "blackout_periods"/) do
          LeaveRequest.bulk_approve!(requests, @manager)
        end
      end

      assert_equal 1, holiday_queries
      assert_equal 1, @blackout_queries
    end

    def test_bulk_preview_performs_nothing
      requests = team
      outcomes = LeaveRequest.bulk_preview(requests)

      assert_equal %i[approved declined approved], outcomes.map(&:status)
      assert_equal %w[pending pending pending], requests.reload.map(&:status)
      assert_empty LeaveMailer.deliveries
      assert_empty PayrollClient.pushes
    end

    def test_bulk_warns_about_blackouts
      BlackoutPeriod.create!(name: "stocktake", starts_on: Date.new(2026, 12, 24), ends_on: Date.new(2026, 12, 31))
      outcomes = LeaveRequest.bulk_preview(team)

      assert_equal 3, outcomes.count { |outcome| outcome.warnings.any? }
    end

    def test_a_single_approval_still_emails_and_pushes_after_a_bulk_run
      LeaveRequest.bulk_preview(team)
      LeaveRequest.first.approve!(@manager)

      assert_equal [:approved], mail_names
      assert_equal 1, PayrollClient.pushes.size
    end
  end
end
