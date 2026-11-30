# When to Mock

Mock at **system boundaries** only:

- External APIs (payment, email, etc.)
- Databases and the file system, when no local test instance is available
- Time/randomness

Everything else runs for real, as "Tests tell the truth" in `CODING_STANDARDS.md` requires.

## Designing for Mockability

At system boundaries, design interfaces that are easy to mock. Pass external dependencies in rather than creating them internally (see "Designing for testability" in `docs/agents/codebase-design.md`).

**Prefer SDK-style interfaces over generic fetchers**

Create specific functions for each external operation instead of one generic function with conditional logic:

```typescript
// GOOD: Each function is independently mockable
const api = {
  getUser: (id) => fetch(`/users/${id}`),
  getOrders: (userId) => fetch(`/users/${userId}/orders`),
  createOrder: (data) => fetch('/orders', { method: 'POST', body: data }),
};

// BAD: Mocking requires conditional logic inside the mock
const api = {
  fetch: (endpoint, options) => fetch(endpoint, options),
};
```

The SDK approach means:
- Each mock returns one specific shape
- No conditional logic in test setup
- Easier to see which endpoints a test exercises
- Type safety per endpoint
