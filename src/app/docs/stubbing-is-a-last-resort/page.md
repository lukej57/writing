---
title: Stubbing is a Last Resort 
nextjs:
  metadata:
    title: Stubbing is a Last Resort
    description: Stubbing is cheap in the simple case, but its cost climbs with every change. Injection costs more at the start and keeps the curve flat.
---

Stubbing is fine in the simple case.
One collaborator, one stub, and the test is written.
The overhead is low and constant.

The trouble is the gradient.
A stub names a call inside the code under test: which constant, which method, which arguments.
So each stub ties the test to an implementation detail.
As the code grows the stubs multiply, and a change to how the code works breaks the tests for what it does.

Dependency injection costs more at the start and less with each change.
The test hands in a fake through the constructor and knows nothing about the calls inside.

This is the argument of [Additive Change Is Sustainable](/docs/additive-change-is-sustainable), applied to tests.
What matters is the slope of the cost of change, not where it starts.

 - Stubbing is not an alternative to DI
 - DI adds ceremony, but its applicability goes way beyond testing.
 - There is a tradeoff. Adding DI just for testing is not worth it, but stubbing is irrelevant to maintaining variations of behaviour.

## Handoff: the case to reproduce

Working notes, not article text.

- The failure to demonstrate: having to stub any instance of a class paints the test into a corner.
- It happens when the code under test builds its own collaborator with `new`, so the test never holds the object.
- Corner one: a sequence of return values. Call it once and get this back, call it again and get that back.
- Corner two: two instances of the class in one test that must return different things.
- An `any_instance` stub cannot tell the instances apart, so neither test can be written cleanly.
- Reproduce it on the leave approval example from [Additive Change Is Sustainable](/docs/additive-change-is-sustainable). Its code is in that article's `examples/` folder.
- The requirement to add: payroll can reject a push, and the bulk digest must list the failures.
  - Sequence: a batch pushes three requests and the second is rejected.
  - Two instances: payroll is per region, so a batch builds one client per region, and only one of them fails.
- On the naive model both clients come from `PayrollClient.new` inside a method. On the separated version the test hands in a fake payroll object it wrote itself.
- Run the stubs for real before describing them. Mocha and RSpec handle a sequence on `any_instance` differently, and which one the article uses is still to be decided.
