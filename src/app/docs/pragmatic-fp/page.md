---
title: Pragmatic Functional Programming
nextjs:
  metadata:
    title: Pragmatic Functional Programming
    description: Start with pure functions and let the advanced concepts arrive as needed. It separates logic, state and IO, with no arcana required.
---

There are two approaches to functional programming:

1. Use abstruse concepts _ad ridiculum_, or
2. Implement logic in pure functions.

The difference is a matter of experience.
The inexperienced imagine that exotic complexity will serve them.
The experienced know that familiar simplicity will serve everyone.

If you begin with pure functions, you can greatly improve your object-oriented, production code. Classes will simply:

1. Initialise state,
2. Create the next state by composing pure functions, and
3. Decide whether to accept the new state.

Then side effects can trigger in response to state changes.
The effectful code is vastly simplified, since the complex logic lives elsewhere in pure functions.

The result is that most of your code is pure functions.
Therefore, most of your code is testable, composable, runnable in parallel and [more](https://alvinalexander.com/scala/fp-book/benefits-of-pure-functions/).
This is a smart way to code that you can apply almost anywhere.
You can view it as merely separating the concerns of logic, state and IO—no arcana required.
