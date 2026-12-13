class LeaveRequest < ApplicationRecord
  belongs_to :employee
  belongs_to :approved_by, class_name: "Employee", optional: true

  enum :status, { pending: "pending", approved: "approved", declined: "declined" }

  def self.with_leave_facts(requests)
    requests = requests.includes(:employee).to_a
    span = requests.map(&:starts_on).min..requests.map(&:ends_on).max
    holidays = PublicHoliday.where(date: span).pluck(:region, :date).to_set
    blackouts = BlackoutPeriod.where(starts_on: ..span.end, ends_on: span.begin..).to_a

    requests.map do |request|
      employee = request.employee
      dates = request.starts_on..request.ends_on
      [request, {
        dates:,
        holidays: dates.select { |date| holidays.include?([employee.region, date]) },
        hours_per_day: employee.hours_per_day,
        balance: employee.leave_balance,
        blackouts:
      }]
    end
  end

  def leave_facts
    {
      dates: starts_on..ends_on,
      holidays: PublicHoliday.where(region: employee.region, date: starts_on..ends_on).pluck(:date),
      hours_per_day: employee.hours_per_day,
      balance: employee.leave_balance,
      blackouts: BlackoutPeriod.where(starts_on: ..ends_on, ends_on: starts_on..).to_a
    }
  end

  def record_decision!(decision, approver:, at:)
    if decision.approved?
      employee.update!(leave_balance: decision.balance_after)
      update!(status: :approved, approved_by: approver, approved_at: at)
    else
      update!(status: :declined)
    end
  end
end
