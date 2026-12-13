class LeaveRequest < ApplicationRecord
  belongs_to :employee
  belongs_to :approved_by, class_name: "Employee", optional: true

  enum :status, { pending: "pending", approved: "approved", declined: "declined" }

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
