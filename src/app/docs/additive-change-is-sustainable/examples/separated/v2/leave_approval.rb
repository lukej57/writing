class LeaveApproval
  def initialize(notifier: LeaveNotifier.new, payroll: PayrollSync.new, clock: Time)
    @notifier = notifier
    @payroll = payroll
    @clock = clock
  end

  def approve(request, approver)
    decision = LeavePolicy.decide(**request.leave_facts)

    request.record_decision!(decision, approver:, at: @clock.current)
    @notifier.decided(request, decision)
    @payroll.push(request) if decision.approved?
    decision
  end
end
