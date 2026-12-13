class BulkLeaveApproval
  def initialize(notifier: DigestNotifier.new, payroll: BatchPayrollSync.new, clock: Time)
    @notifier = notifier
    @payroll = payroll
    @clock = clock
  end

  def approve(requests, approver)
    results = decide(requests)

    results.each do |request, decision|
      request.record_decision!(decision, approver:, at: @clock.current)
    end
    @notifier.digest(approver, results)
    @payroll.push(results.select { |_, decision| decision.approved? }.map(&:first))
    results.map(&:last)
  end

  def preview(requests)
    decide(requests).map(&:last)
  end

  private

  def decide(requests)
    LeaveRequest.with_leave_facts(requests).map do |request, facts|
      [request, LeavePolicy.decide(**facts)]
    end
  end
end
