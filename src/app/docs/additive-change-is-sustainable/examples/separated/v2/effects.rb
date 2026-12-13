class LeaveNotifier
  def decided(request, decision)
    if decision.approved?
      LeaveMailer.approved(request, decision.warnings).deliver_later
    else
      LeaveMailer.declined(request).deliver_later
    end
  end
end

class PayrollSync
  def push(request)
    PayrollClient.new.push_leave(request)
  end
end

class DigestNotifier
  def digest(approver, results)
    LeaveMailer.bulk_digest(approver, results).deliver_later
  end
end

class BatchPayrollSync
  def push(requests)
    PayrollClient.new.push_leave_batch(requests)
  end
end
