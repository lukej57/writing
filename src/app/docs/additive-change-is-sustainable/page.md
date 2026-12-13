---
title: Additive Change Is Sustainable
nextjs:
  metadata:
    title: Additive Change Is Sustainable
    description: Structures that support additive change are maintainable structures. One Rails feature, written two ways and changed twice, shows which structure does.
---

Maintainability is the cost of change.
Code is maintainable when the next change is cheap.

The cheapest change is an addition.
New code beside the old leaves the old code, and its tests, alone.
The most expensive change is an edit inside code that other behaviour already depends on.

Additive change is sustainable.
The next change costs what the last one did.
Therefore, structures that support additive change are maintainable structures.

This is a worked example of [Pragmatic Functional Programming](/docs/pragmatic-fp).
One Rails feature is built the usual way, on the model, and then the requirements change.
Each change is an edit, and the edits start to collide.
Then the same feature is built again with pure functions and injected effects, and the same changes arrive as additions.

## Part one: rework

### The scenario

An employee asks for leave and their manager approves it.
Approving means counting the working hours in the request, checking them against the employee's leave balance, and recording the result.
The employee is told by email, and an approved request is sent on to payroll.

That is the whole problem, for now.

### The design

- One public operation: approve a request, on behalf of an approver.
- Count the hours: working days only, less the public holidays in the employee's region.
- Check the balance. Short of hours, the request is declined.
- Record the outcome, and deduct the hours if approved.
- Email the employee either way. Push approved leave to payroll.

### The naive implementation

The model already has the data, so the behaviour goes on the model.
Each stage of the process gets a private method with a name that says what it does.

```ruby
class LeaveRequest < ApplicationRecord
  belongs_to :employee
  belongs_to :approved_by, class_name: "Employee", optional: true

  enum :status, { pending: "pending", approved: "approved", declined: "declined" }

  after_commit :sync_to_payroll, if: -> { saved_change_to_status?(to: "approved") }

  def approve!(approver)
    @approver = approver
    calculate_hours
    check_balance
    return decline unless @sufficient

    deduct_balance
    mark_approved
    notify_employee
  end

  private

  def calculate_hours
    @hours = (starts_on..ends_on).sum do |date|
      next 0 if date.on_weekend?
      next 0 if PublicHoliday.exists?(date: date, region: employee.region)

      employee.hours_per_day
    end
  end

  def check_balance
    @balance_after = employee.leave_balance - @hours
    @sufficient = !@balance_after.negative?
  end

  def decline
    update!(status: :declined)
    LeaveMailer.declined(self).deliver_later
  end

  def deduct_balance
    employee.update!(leave_balance: @balance_after)
  end

  def mark_approved
    update!(status: :approved, approved_by: @approver, approved_at: Time.current)
  end

  def notify_employee
    LeaveMailer.approved(self).deliver_later
  end

  def sync_to_payroll
    PayrollClient.new.push_leave(self)
  end
end
```

This looks like clean code.
`approve!` reads as a list of steps, in order, each one named.
People call this self-documenting, and here it is: you can see what approval does without reading a single helper.

It is an illusion, and it only holds while the problem is simple.
The steps take no arguments and return nothing useful.
They talk to each other through instance variables: `calculate_hours` leaves `@hours` for `check_balance`, which leaves `@balance_after` for `deduct_balance`.
The names document the stages.
They do not document what each stage needs, or what it leaves behind.

### First change: blackout periods, with a preview

- One ticket: leave over a blackout period is not declined, but the employee sees a warning before submitting, with the hours used and the balance after.
- The change looks easy, and by the diff it is: 23 lines added, 1 existing line changed.
- `preview` is the first three steps and a new `outcome` step that reads whatever the others left behind.
- The order now matters in two places. `outcome` before `check_balance` does not fail. It reports a decline.

```ruby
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

  def check_blackouts
    periods = BlackoutPeriod.where(starts_on: ..ends_on, ends_on: starts_on..)
    @warnings = periods.map { |period| "Leave is discouraged during #{period.name}" }
  end

  def decline
    update!(status: :declined)
    LeaveMailer.declined(self).deliver_later
    outcome
  end

  def notify_employee
    LeaveMailer.approved(self, @warnings).deliver_later
  end

  def outcome
    balance = @sufficient ? @balance_after : employee.leave_balance
    Outcome.new(@sufficient ? :approved : :declined, @hours, balance, @warnings)
  end
```

### Second change: bulk approval

- The Christmas shutdown: a manager approves a whole team at once. One digest, one payroll push, holidays and blackouts loaded once. Preview the batch first.
- The steps take no arguments, so everything the batch needs to tell them arrives as more instance variables, set from outside before the steps run.
- `@bulk` switches off the email in two steps and the payroll push in the callback. `@holidays` and `@blackouts` switch off the queries.
- 44 lines added, 4 existing lines changed. `approve!` itself is untouched, and no longer says what it does.

```ruby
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

  def notify_employee
    return if @bulk

    LeaveMailer.approved(self, @warnings).deliver_later
  end
```

### The slope

Nothing here is broken.
Every version passes its tests, and each change was a reasonable one.
By the usual measures the class is healthy: the methods are short, the diffs were small, and a linter has no complaint.

But the code has started to mislead.
`approve!` still says `notify_employee`, and in a bulk run it notifies nobody.
`calculate_hours` queries the database, unless `prepare_bulk` ran first.
`approve!` never mentions payroll, yet it pushes to payroll, unless `@bulk` is set.
Read the method and you would predict one behaviour.
Run it and you may get another.

That is the cost of the clean-looking steps.
What each one does depends on what ran before it, and none of that is written down where you call it.

From experience, this compounds.
Over years the gap widens between what the code says and what it does.
The side effects of a change get harder to predict, and mistakes become inevitable.
That was true when every line was typed by hand.
It is no less true of a language model, which reads the same misleading method and is misled the same way.

An additive change avoids the question.
It leaves the existing code alone, so there is nothing in it to mispredict.
That is why its slope is lower.

### What went wrong

- Measured on the code above, which passes its tests at every stage.

| | First version | After change one | After change two |
|---|---|---|---|
| Lines of code | 43 | 61 | 93 |
| Existing lines changed | | 1 | 4 |
| Highest cyclomatic complexity of any method | 4 | 4 | 5 |
| Instance variables set after construction | 4 | 5 | 8 |
| Methods that read one | 4 of 8 | 6 of 11 | 9 of 15 |

- The first three rows are what a reviewer and a linter see. They say the class is fine.
- The last two are the side channels. They are what grows.
- Three concerns share those variables: the rule, the notification, the payroll push.
- Introduce the three colours here, as the diagnosis.
  - Green is logic: arguments in, value out.
  - Yellow is state: reads or writes something that changes.
  - Red is effects: the database, the mailer, the network, the clock.
  - A function takes the worst colour of any line in it. Calling a red function is red.
  - Each line is tinted with its own colour. The gutter shows the colour of its function.
- The first version, coloured. It was already like this when it looked clean.

```ruby+purity
. class LeaveRequest < ApplicationRecord
.   belongs_to :employee
.   belongs_to :approved_by, class_name: "Employee", optional: true
.
.   enum :status, { pending: "pending", approved: "approved", declined: "declined" }
.
R   after_commit :sync_to_payroll, if: -> { saved_change_to_status?(to: "approved") }
.
.   def approve!(approver)
Y     @approver = approver
R     calculate_hours
R     check_balance
R     return decline unless @sufficient
.
R     deduct_balance
R     mark_approved
R     notify_employee
.   end
.
.   private
.
.   def calculate_hours
Y     @hours = (starts_on..ends_on).sum do |date|
G       next 0 if date.on_weekend?
R       next 0 if PublicHoliday.exists?(date: date, region: employee.region)
.
R       employee.hours_per_day
.     end
.   end
.
.   def check_balance
R     @balance_after = employee.leave_balance - @hours
Y     @sufficient = !@balance_after.negative?
.   end
.
.   def decline
R     update!(status: :declined)
R     LeaveMailer.declined(self).deliver_later
.   end
.
.   def deduct_balance
R     employee.update!(leave_balance: @balance_after)
.   end
.
.   def mark_approved
R     update!(status: :approved, approved_by: @approver, approved_at: Time.current)
.   end
.
.   def notify_employee
R     LeaveMailer.approved(self).deliver_later
.   end
.
.   def sync_to_payroll
R     PayrollClient.new.push_leave(self)
.   end
. end
```

- The final version. No green function anywhere: every helper is yellow or red.

```ruby+purity
. class LeaveRequest < ApplicationRecord
.   Outcome = Struct.new(:status, :hours, :balance_after, :warnings)
.
.   belongs_to :employee
.   belongs_to :approved_by, class_name: "Employee", optional: true
.
.   enum :status, { pending: "pending", approved: "approved", declined: "declined" }
.
Y   attr_writer :bulk, :holidays, :blackouts
.
R   after_commit :sync_to_payroll, if: -> { saved_change_to_status?(to: "approved") && !@bulk }
.
.   def self.bulk_approve!(requests, approver)
R     requests = prepare_bulk(requests)
R     outcomes = requests.map { |request| request.approve!(approver) }
.
R     PayrollClient.new.push_leave_batch(requests.select(&:approved?))
R     LeaveMailer.bulk_digest(approver, requests.zip(outcomes)).deliver_later
G     outcomes
.   end
.
.   def self.bulk_preview(requests)
R     prepare_bulk(requests).map(&:preview)
.   end
.
.   def self.prepare_bulk(requests)
R     requests = requests.includes(:employee).to_a
Y     span = requests.map(&:starts_on).min..requests.map(&:ends_on).max
R     holidays = PublicHoliday.where(date: span).pluck(:region, :date).to_set
R     blackouts = BlackoutPeriod.where(starts_on: ..span.end, ends_on: span.begin..).to_a
.
G     requests.each do |request|
Y       request.bulk = true
Y       request.holidays = holidays
Y       request.blackouts = blackouts
.     end
.   end
.   private_class_method :prepare_bulk
.
.   def approve!(approver)
Y     @approver = approver
R     calculate_hours
R     check_balance
R     check_blackouts
R     return decline unless @sufficient
.
R     deduct_balance
R     mark_approved
R     notify_employee
R     outcome
.   end
.
.   def preview
R     calculate_hours
R     check_balance
R     check_blackouts
R     outcome
.   end
.
.   private
.
.   def calculate_hours
Y     @hours = (starts_on..ends_on).sum do |date|
G       next 0 if date.on_weekend?
R       next 0 if holiday?(date)
.
R       employee.hours_per_day
.     end
.   end
.
.   def holiday?(date)
Y     if @holidays
R       @holidays.include?([employee.region, date])
.     else
R       PublicHoliday.exists?(date: date, region: employee.region)
.     end
.   end
.
.   def check_balance
R     @balance_after = employee.leave_balance - @hours
Y     @sufficient = !@balance_after.negative?
.   end
.
.   def check_blackouts
R     periods = @blackouts || BlackoutPeriod.where(starts_on: ..ends_on, ends_on: starts_on..)
Y     periods = periods.select { |period| period.starts_on <= ends_on && period.ends_on >= starts_on }
Y     @warnings = periods.map { |period| "Leave is discouraged during #{period.name}" }
.   end
.
.   def decline
R     update!(status: :declined)
R     LeaveMailer.declined(self).deliver_later unless @bulk
R     outcome
.   end
.
.   def deduct_balance
R     employee.update!(leave_balance: @balance_after)
.   end
.
.   def mark_approved
R     update!(status: :approved, approved_by: @approver, approved_at: Time.current)
.   end
.
.   def notify_employee
Y     return if @bulk
.
R     LeaveMailer.approved(self, @warnings).deliver_later
.   end
.
.   def outcome
R     balance = @sufficient ? @balance_after : employee.leave_balance
Y     Outcome.new(@sufficient ? :approved : :declined, @hours, balance, @warnings)
.   end
.
.   def sync_to_payroll
R     PayrollClient.new.push_leave(self)
.   end
. end
```

## Part two: addition

### Two techniques

- Pure functions for the inside of the class.
- Injected effects for the outside: every effect arrives through the constructor.
- With null effects injected the class does nothing but compute. It is a pure function of its inputs and collaborators.
- Three collaborators in the constructor: notifier, payroll, clock. More than that is a warning.
- The record is the fourth capability: persistence. It is passed in as the subject, not constructed in.
- The class does not talk to Active Record. The model offers one named method per effect, such as `record_decision!`, and keeps the queries and the transaction to itself.
- A narrow surface is what makes the record replaceable: a fake needs three methods, not the Active Record API.

### The same class, separated

- `LeavePolicy` is green: the rule, as functions of plain values.
- `LeaveApproval` is the orchestrator. It asks the record for its facts, decides, then names each effect.
- `LeaveNotifier` and `PayrollSync` are red, and nothing else.
- The model keeps persistence: one method to read the facts, one to record a decision.
- Concede the point: 72 lines in four files, against 43 in one.
- It does not anticipate the changes. One rule, no pipeline.

```ruby+purity
. # leave_policy.rb
. module LeavePolicy
.   Decision = Data.define(:status, :hours, :balance_after) do
.     def approved?
G       status == :approved
.     end
.   end
.
.   module_function
.
.   def decide(dates:, holidays:, hours_per_day:, balance:)
G     hours = hours_requested(dates, holidays, hours_per_day)
G     balance_after = balance - hours
.
G     if balance_after.negative?
G       Decision.new(status: :declined, hours:, balance_after: balance)
.     else
G       Decision.new(status: :approved, hours:, balance_after:)
.     end
.   end
.
.   def hours_requested(dates, holidays, hours_per_day)
G     dates.count { |date| working_day?(date, holidays) } * hours_per_day
.   end
.
.   def working_day?(date, holidays)
G     !date.on_weekend? && !holidays.include?(date)
.   end
. end
.
. # leave_approval.rb
. class LeaveApproval
.   def initialize(notifier: LeaveNotifier.new, payroll: PayrollSync.new, clock: Time)
Y     @notifier = notifier
Y     @payroll = payroll
Y     @clock = clock
.   end
.
.   def approve(request, approver)
R     decision = LeavePolicy.decide(**request.leave_facts)
.
R     request.record_decision!(decision, approver:, at: @clock.current)
R     @notifier.decided(request, decision)
R     @payroll.push(request) if decision.approved?
G     decision
.   end
. end
.
. # effects.rb
. class LeaveNotifier
.   def decided(request, decision)
G     if decision.approved?
R       LeaveMailer.approved(request).deliver_later
.     else
R       LeaveMailer.declined(request).deliver_later
.     end
.   end
. end
.
. class PayrollSync
.   def push(request)
R     PayrollClient.new.push_leave(request)
.   end
. end
.
. # leave_request.rb
. class LeaveRequest < ApplicationRecord
.   belongs_to :employee
.   belongs_to :approved_by, class_name: "Employee", optional: true
.
.   enum :status, { pending: "pending", approved: "approved", declined: "declined" }
.
.   def leave_facts
.     {
Y       dates: starts_on..ends_on,
R       holidays: PublicHoliday.where(region: employee.region, date: starts_on..ends_on).pluck(:date),
R       hours_per_day: employee.hours_per_day,
R       balance: employee.leave_balance
.     }
.   end
.
.   def record_decision!(decision, approver:, at:)
G     if decision.approved?
R       employee.update!(leave_balance: decision.balance_after)
R       update!(status: :approved, approved_by: approver, approved_at: at)
.     else
R       update!(status: :declined)
.     end
.   end
. end
```

### The first change, again

- One new green function, `blackout_warnings`, composed into `decide`.
- `Decision` gains a field, so `decide` and its two constructors change: 4 lines.
- The model loads the blackouts and the notifier passes the warnings on: one line each.
- The preview needs no new code. It is `LeavePolicy.decide(**request.leave_facts)`.
- `LeaveApproval` is untouched.

```ruby+purity
. # leave_policy.rb
. module LeavePolicy
.   Decision = Data.define(:status, :hours, :balance_after, :warnings) do
.     def approved?
G       status == :approved
.     end
.   end
.
.   module_function
.
.   def decide(dates:, holidays:, hours_per_day:, balance:, blackouts:)
G     hours = hours_requested(dates, holidays, hours_per_day)
G     balance_after = balance - hours
G     warnings = blackout_warnings(dates, blackouts)
.
G     if balance_after.negative?
G       Decision.new(status: :declined, hours:, balance_after: balance, warnings:)
.     else
G       Decision.new(status: :approved, hours:, balance_after:, warnings:)
.     end
.   end
.
.   def hours_requested(dates, holidays, hours_per_day)
G     dates.count { |date| working_day?(date, holidays) } * hours_per_day
.   end
.
.   def working_day?(date, holidays)
G     !date.on_weekend? && !holidays.include?(date)
.   end
.
.   def blackout_warnings(dates, blackouts)
G     blackouts
G       .select { |period| period.starts_on <= dates.end && period.ends_on >= dates.begin }
G       .map { |period| "Leave is discouraged during #{period.name}" }
.   end
. end
```

### The second change, again

- A new orchestrator, two new effects, and one new query on the model.
- 61 lines added. No existing line changed.
- The batch preview is the same decisions with nothing done about them.

```ruby+purity
. # bulk_leave_approval.rb
. class BulkLeaveApproval
.   def initialize(notifier: DigestNotifier.new, payroll: BatchPayrollSync.new, clock: Time)
Y     @notifier = notifier
Y     @payroll = payroll
Y     @clock = clock
.   end
.
.   def approve(requests, approver)
R     results = decide(requests)
.
G     results.each do |request, decision|
R       request.record_decision!(decision, approver:, at: @clock.current)
.     end
R     @notifier.digest(approver, results)
R     @payroll.push(results.select { |_, decision| decision.approved? }.map(&:first))
G     results.map(&:last)
.   end
.
.   def preview(requests)
R     decide(requests).map(&:last)
.   end
.
.   private
.
.   def decide(requests)
R     LeaveRequest.with_leave_facts(requests).map do |request, facts|
G       [request, LeavePolicy.decide(**facts)]
.     end
.   end
. end
.
. # effects.rb, added
. class DigestNotifier
.   def digest(approver, results)
R     LeaveMailer.bulk_digest(approver, results).deliver_later
.   end
. end
.
. class BatchPayrollSync
.   def push(requests)
R     PayrollClient.new.push_leave_batch(requests)
.   end
. end
.
. # leave_request.rb, added
.   def self.with_leave_facts(requests)
R     requests = requests.includes(:employee).to_a
Y     span = requests.map(&:starts_on).min..requests.map(&:ends_on).max
R     holidays = PublicHoliday.where(date: span).pluck(:region, :date).to_set
R     blackouts = BlackoutPeriod.where(starts_on: ..span.end, ends_on: span.begin..).to_a
.
G     requests.map do |request|
R       employee = request.employee
Y       dates = request.starts_on..request.ends_on
G       [request, {
G         dates:,
R         holidays: dates.select { |date| holidays.include?([employee.region, date]) },
R         hours_per_day: employee.hours_per_day,
R         balance: employee.leave_balance,
G         blackouts:
.       }]
.     end
.   end
```

### What the tests look like

- Only as far as it serves the argument about change. The full case belongs in [Stubbing is a Last Resort](/docs/stubbing-is-a-last-resort).
- Naive: every permutation of the rule runs through the database, with the mailer and payroll client stubbed and the clock frozen.
- The payroll stub has to be `any_instance`. The model builds its own `PayrollClient.new`, so the test never holds the object it needs to replace.
- That stub knows how the model gets its client. Share one client, or pass `new` an argument, and the test breaks though the behaviour has not changed.
- Separated: the permutations are value assertions on `LeavePolicy`. A few orchestrator tests use fakes. One controller test runs the whole thing.
- The preview bug from part one cannot hide: there is no effect for the policy test to miss.

### The way back

- The same refactor is available from the degraded class, at any stage.
- First make the decision a value. Then move each effect behind an injected object.

### The gradient

- Nothing makes complexity go away. What differs is the slope.
- Measured on the code above. Both versions pass the same behaviour at every stage.

| | First version | After change one | After change two |
|---|---|---|---|
| **Everything on the model** | | | |
| Lines of code | 43 | 61 | 93 |
| Existing lines changed | | 1 | 4 |
| Instance variables set after construction | 4 | 5 | 8 |
| Methods that read one | 4 of 8 | 6 of 11 | 9 of 15 |
| **Separated** | | | |
| Lines of code | 72 | 79 | 131 |
| Existing lines changed | | 6 | 0 |
| Instance variables set after construction | 0 | 0 | 0 |
| Methods that read one | 0 | 0 | 0 |

- The separated version is the longer one at every stage, and it never catches up.
- By lines changed, the two are close. The first change costs the separated version more.
- The difference is in the last two rows. Its only instance variables are the three collaborators, set once in the constructor and never reassigned.
- So every function says what it needs in its arguments, and can be called in any order.
- A chart of the shared-variable lines, and a strip of colour bars per stage.
- In one version the features add. In the other they multiply.
