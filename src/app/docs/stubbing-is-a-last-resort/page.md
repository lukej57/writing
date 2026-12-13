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
