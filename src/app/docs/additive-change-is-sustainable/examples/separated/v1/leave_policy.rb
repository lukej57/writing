module LeavePolicy
  Decision = Data.define(:status, :hours, :balance_after, :warnings) do
    def approved?
      status == :approved
    end
  end

  module_function

  def decide(dates:, holidays:, hours_per_day:, balance:, blackouts:)
    hours = hours_requested(dates, holidays, hours_per_day)
    balance_after = balance - hours
    warnings = blackout_warnings(dates, blackouts)

    if balance_after.negative?
      Decision.new(status: :declined, hours:, balance_after: balance, warnings:)
    else
      Decision.new(status: :approved, hours:, balance_after:, warnings:)
    end
  end

  def hours_requested(dates, holidays, hours_per_day)
    dates.count { |date| working_day?(date, holidays) } * hours_per_day
  end

  def working_day?(date, holidays)
    !date.on_weekend? && !holidays.include?(date)
  end

  def blackout_warnings(dates, blackouts)
    blackouts
      .select { |period| period.starts_on <= dates.end && period.ends_on >= dates.begin }
      .map { |period| "Leave is discouraged during #{period.name}" }
  end
end
