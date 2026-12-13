class LeaveRequest < ApplicationRecord
  Outcome = Struct.new(:status, :hours, :balance_after, :warnings)

  belongs_to :employee
  belongs_to :approved_by, class_name: "Employee", optional: true

  enum :status, { pending: "pending", approved: "approved", declined: "declined" }

  attr_writer :bulk, :holidays, :blackouts

  after_commit :sync_to_payroll, if: -> { saved_change_to_status?(to: "approved") && !@bulk }

  def self.bulk_approve!(requests, approver)
    requests = prepare_bulk(requests)
    outcomes = requests.map { |request| request.approve!(approver) }

    PayrollClient.new.push_leave_batch(requests.select(&:approved?))
    LeaveMailer.bulk_digest(approver, requests.zip(outcomes)).deliver_later
    outcomes
  end

  def self.bulk_preview(requests)
    prepare_bulk(requests).map(&:preview)
  end

  def self.prepare_bulk(requests)
    requests = requests.includes(:employee).to_a
    span = requests.map(&:starts_on).min..requests.map(&:ends_on).max
    holidays = PublicHoliday.where(date: span).pluck(:region, :date).to_set
    blackouts = BlackoutPeriod.where(starts_on: ..span.end, ends_on: span.begin..).to_a

    requests.each do |request|
      request.bulk = true
      request.holidays = holidays
      request.blackouts = blackouts
    end
  end
  private_class_method :prepare_bulk

  def approve!(approver)
    @approver = approver
    calculate_hours
    check_balance
    check_blackouts
    return decline unless @sufficient

    deduct_balance
    mark_approved
    notify_employee
    outcome
  end

  def preview
    calculate_hours
    check_balance
    check_blackouts
    outcome
  end

  private

  def calculate_hours
    @hours = (starts_on..ends_on).sum do |date|
      next 0 if date.on_weekend?
      next 0 if holiday?(date)

      employee.hours_per_day
    end
  end

  def holiday?(date)
    if @holidays
      @holidays.include?([employee.region, date])
    else
      PublicHoliday.exists?(date: date, region: employee.region)
    end
  end

  def check_balance
    @balance_after = employee.leave_balance - @hours
    @sufficient = !@balance_after.negative?
  end

  def check_blackouts
    periods = @blackouts || BlackoutPeriod.where(starts_on: ..ends_on, ends_on: starts_on..)
    periods = periods.select { |period| period.starts_on <= ends_on && period.ends_on >= starts_on }
    @warnings = periods.map { |period| "Leave is discouraged during #{period.name}" }
  end

  def decline
    update!(status: :declined)
    LeaveMailer.declined(self).deliver_later unless @bulk
    outcome
  end

  def deduct_balance
    employee.update!(leave_balance: @balance_after)
  end

  def mark_approved
    update!(status: :approved, approved_by: @approver, approved_at: Time.current)
  end

  def notify_employee
    return if @bulk

    LeaveMailer.approved(self, @warnings).deliver_later
  end

  def outcome
    balance = @sufficient ? @balance_after : employee.leave_balance
    Outcome.new(@sufficient ? :approved : :declined, @hours, balance, @warnings)
  end

  def sync_to_payroll
    PayrollClient.new.push_leave(self)
  end
end
