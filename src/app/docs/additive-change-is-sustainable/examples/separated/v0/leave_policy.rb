module LeavePolicy
  Decision = Data.define(:status, :hours, :balance_after) do
    def approved?
      status == :approved
    end
  end

  module_function

  def decide(dates:, holidays:, hours_per_day:, balance:)
    hours = hours_requested(dates, holidays, hours_per_day)
    balance_after = balance - hours

    if balance_after.negative?
      Decision.new(status: :declined, hours:, balance_after: balance)
    else
      Decision.new(status: :approved, hours:, balance_after:)
    end
  end

  def hours_requested(dates, holidays, hours_per_day)
    dates.count { |date| working_day?(date, holidays) } * hours_per_day
  end

  def working_day?(date, holidays)
    !date.on_weekend? && !holidays.include?(date)
  end
end
