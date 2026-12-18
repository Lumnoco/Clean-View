# Garmin Ride — working agreement

## Linear first, always

**Every change starts as a Linear issue in the `Garmin Ride App` project (team
`KEV`), and the work is done against that issue.** No exceptions for small fixes:
a one-line change with a reason worth remembering is exactly the kind of thing
that gets lost otherwise.

- **Before writing code**, create the issue (or find the existing one). If the
  work turns out to be bigger or different than the issue says, update the issue
  rather than quietly widening the change.
- **Epics are optional.** Use a parent issue only when a piece of work genuinely
  has several independently-shippable parts. Most work is a flat issue.
- **The issue is where the reasoning lives.** The point of this is not tracking
  throughput — it is that in six months the question will be *why* the code does
  something odd, and the answer should be one search away. Record the rejected
  alternative, the measurement, the constraint that forced it.
- **Close with what was actually proven**, not what was built. See below.
- **The repo is public; the tracker is not.** Never cite issue IDs in code,
  comments or docs, since outside readers can't open them. Put the reason itself
  in the comment, and link the issue only in the commit message and the PR.

## Proven vs merely built

This project distinguishes them everywhere, and the distinction is load-bearing:
almost everything in it has been verified in a simulator and almost nothing on a
moving bike. When reporting status — in Linear, in `STATUS.md`, or in
conversation — always say which, and prefer measuring to reasoning. A finding
backed by a number beats a finding backed by an argument.

## Orientation

Read in this order when picking the project up:

- `STATUS.md` — current state, and the hard-won constraints not to relearn
- `ARCHITECTURE.md` — settled by experiment; do not reopen without new evidence
- `CONTRIBUTING.md` — setup, the build/test loop, code conventions
- `docs/design-principles.md` — the visual brief the UI is judged against
- `docs/core-api.md` — the one interface between the two tracks
