# Usage: VERSION=0|1|2 bundle exec ruby separated_test.rb
# Each version must pass its own tests and every earlier version's.

require_relative "support"

VERSION = Integer(ENV.fetch("VERSION"))
Dir[File.join(__dir__, "separated/v#{VERSION}/*.rb")].sort.each { |file| require file }

MON = Date.new(2026, 12, 21)
FRI = Date.new(2026, 12, 25)
Period = Struct.new(:name, :starts_on, :ends_on)

# The rule, tested as values. No database, no stubs, no clock.
class LeavePolicyTest < Minitest::Test
  def decide(**overrides)
    facts = { dates: MON..FRI, holidays: [], hours_per_day: 7.6r, balance: 40 }
    facts[:blackouts] = [] if VERSION >= 1
    LeavePolicy.decide(**facts, **overrides)
  end

  def test_approves_and_counts_the_working_days
    decision = decide

    assert decision.approved?
    assert_equal 38, decision.hours
    assert_equal 2, decision.balance_after
  end

  def test_skips_weekends_and_holidays
    assert_equal 30.4r, decide(dates: MON..(FRI + 2), holidays: [FRI]).hours
  end

  def test_declines_when_the_balance_is_short
    decision = decide(balance: 30)

    assert_equal :declined, decision.status
    assert_equal 30, decision.balance_after
  end

  if VERSION >= 1
    def test_warns_about_an_overlapping_blackout
      stocktake = Period.new("stocktake", FRI - 1, FRI + 6)
      decision = decide(blackouts: [stocktake])

      assert decision.approved?
      assert_equal ["Leave is discouraged during stocktake"], decision.warnings
    end

    def test_ignores_a_blackout_that_does_not_overlap
      assert_empty decide(blackouts: [Period.new("stocktake", FRI + 10, FRI + 14)]).warnings
    end
  end
end

# The orchestrator, run with fakes handed in through the constructor.
class LeaveApprovalTest < Minitest::Test
  class Recorder
    attr_reader :calls

    def initialize
      @calls = []
    end

    def method_missing(name, *args, **kwargs)
      @calls << [name, *args, *kwargs.values]
    end

    def respond_to_missing?(*)
      true
    end
  end

  class FakeRequest < Recorder
    def initialize(facts)
      super()
      @facts = facts
    end

    def leave_facts
      @facts
    end
  end

  Clock = Struct.new(:current)

  def setup
    @notifier = Recorder.new
    @payroll = Recorder.new
    @approval = LeaveApproval.new(notifier: @notifier, payroll: @payroll, clock: Clock.new(:now))
  end

  def request(balance)
    facts = { dates: MON..FRI, holidays: [], hours_per_day: 7.6r, balance: balance }
    facts[:blackouts] = [] if VERSION >= 1
    FakeRequest.new(facts)
  end

  def test_records_notifies_and_pushes_an_approval
    request = request(40)
    decision = @approval.approve(request, :mia)

    assert_equal [[:record_decision!, decision, :mia, :now]], request.calls
    assert_equal [[:decided, request, decision]], @notifier.calls
    assert_equal [[:push, request]], @payroll.calls
  end

  def test_does_not_push_a_decline
    @approval.approve(request(30), :mia)

    assert_equal 1, @notifier.calls.size
    assert_empty @payroll.calls
  end
end

# The whole thing, on the real model and the real effects.
class SeparatedIntegrationTest < Minitest::Test
  def setup
    [LeaveRequest, Employee, PublicHoliday, BlackoutPeriod].each(&:delete_all)
    LeaveMailer.deliveries.clear
    PayrollClient.pushes.clear

    @manager = Employee.create!(name: "Mia", region: "QLD", hours_per_day: 7.6, leave_balance: 100)
    @employee = Employee.create!(name: "Sam", region: "QLD", hours_per_day: 7.6, leave_balance: 40)
  end

  def request_for(employee = @employee, starts_on: MON, ends_on: FRI)
    LeaveRequest.create!(employee: employee, starts_on: starts_on, ends_on: ends_on)
  end

  def mail_names
    LeaveMailer.deliveries.map(&:name)
  end

  def test_approves_and_deducts_the_working_days
    request = request_for
    LeaveApproval.new.approve(request, @manager)

    assert request.reload.approved?
    assert_equal @manager, request.approved_by
    assert_equal 2, @employee.reload.leave_balance
    assert_equal [:approved], mail_names
    assert_equal [[request]], PayrollClient.pushes
  end

  def test_skips_weekends_and_public_holidays
    PublicHoliday.create!(date: FRI, region: "QLD")
    PublicHoliday.create!(date: FRI - 1, region: "NSW")
    LeaveApproval.new.approve(request_for(ends_on: FRI + 2), @manager)

    assert_equal 9.6, @employee.reload.leave_balance
  end

  def test_declines_when_the_balance_is_short
    @employee.update!(leave_balance: 30)
    request = request_for
    LeaveApproval.new.approve(request, @manager)

    assert request.reload.declined?
    assert_equal 30, @employee.reload.leave_balance
    assert_equal [:declined], mail_names
    assert_empty PayrollClient.pushes
  end

  def test_a_later_edit_does_not_push_to_payroll_again
    request = request_for
    LeaveApproval.new.approve(request, @manager)
    request.update!(ends_on: FRI - 1)

    assert_equal 1, PayrollClient.pushes.size
  end

  if VERSION >= 1
    def test_warns_about_a_blackout_but_still_approves
      BlackoutPeriod.create!(name: "stocktake", starts_on: FRI - 1, ends_on: FRI + 6)
      request = request_for
      decision = LeaveApproval.new.approve(request, @manager)

      assert request.reload.approved?
      assert_equal ["Leave is discouraged during stocktake"], decision.warnings
      assert_equal ["Leave is discouraged during stocktake"], LeaveMailer.deliveries.last.args.last
    end

    def test_preview_reports_an_approval_without_performing_it
      request = request_for
      decision = LeavePolicy.decide(**request.leave_facts)

      assert_equal :approved, decision.status
      assert_equal 38, decision.hours
      assert_equal 2, decision.balance_after
      assert request.reload.pending?
      assert_equal 40, @employee.reload.leave_balance
      assert_empty LeaveMailer.deliveries
      assert_empty PayrollClient.pushes
    end
  end

  if VERSION >= 2
    def team
      short = Employee.create!(name: "Kit", region: "NSW", hours_per_day: 7.6, leave_balance: 10)
      other = Employee.create!(name: "Ash", region: "NSW", hours_per_day: 7.6, leave_balance: 40)
      [request_for, request_for(short), request_for(other)]
      LeaveRequest.order(:id)
    end

    def test_bulk_approves_with_one_digest_and_one_payroll_push
      requests = team
      decisions = BulkLeaveApproval.new.approve(requests, @manager)

      assert_equal %i[approved declined approved], decisions.map(&:status)
      assert_equal %w[approved declined approved], requests.reload.map(&:status)
      assert_equal [:bulk_digest], mail_names
      assert_equal 1, PayrollClient.pushes.size
      assert_equal 2, PayrollClient.pushes.first.size
    end

    def test_bulk_uses_each_employees_own_region
      PublicHoliday.create!(date: FRI, region: "NSW")
      decisions = BulkLeaveApproval.new.approve(team, @manager)

      assert_equal [38, 30.4, 30.4], decisions.map(&:hours)
    end

    def test_bulk_loads_holidays_and_blackouts_once
      requests = team
      holiday_queries = QueryCounter.count(/FROM "public_holidays"/) do
        @blackout_queries = QueryCounter.count(/FROM "blackout_periods"/) do
          BulkLeaveApproval.new.approve(requests, @manager)
        end
      end

      assert_equal 1, holiday_queries
      assert_equal 1, @blackout_queries
    end

    def test_bulk_preview_performs_nothing
      requests = team
      decisions = BulkLeaveApproval.new.preview(requests)

      assert_equal %i[approved declined approved], decisions.map(&:status)
      assert_equal %w[pending pending pending], requests.reload.map(&:status)
      assert_empty LeaveMailer.deliveries
      assert_empty PayrollClient.pushes
    end

    def test_bulk_warns_about_blackouts
      BlackoutPeriod.create!(name: "stocktake", starts_on: FRI - 1, ends_on: FRI + 6)
      decisions = BulkLeaveApproval.new.preview(team)

      assert_equal 3, decisions.count { |decision| decision.warnings.any? }
    end

    def test_a_single_approval_still_emails_and_pushes_after_a_bulk_run
      BulkLeaveApproval.new.preview(team)
      LeaveApproval.new.approve(LeaveRequest.first, @manager)

      assert_equal [:approved], mail_names
      assert_equal 1, PayrollClient.pushes.size
    end
  end
end
