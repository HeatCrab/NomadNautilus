---
name: plan-writing
description: >-
  Rules for writing an implementation plan (plan.md) that another agent will
  implement, covering how detailed to be and how many checks to ask for.
  Invoke before drafting or revising an implementation plan, and when
  reviewing one.
---

# Plan Writing

A plan is written for the agent that implements it. Two failures bound it.
Too thin, and the implementer guesses, or cross-reads many files to decide
what the plan should have decided. Too detailed, and the writer has already
done the implementation, so handing it over saves nothing.

Write the plan in English. Its readers are agents, and the user settles
decisions in conversation, so the report-writing skill does not apply. A
reason gets one sentence, and only where the reason changes the code. The
plan carries no version history, review log, or account of how a decision
was reached; its status is one line, and the rest belongs in memory or the
review artifacts. Its order of work lists the work only; the user reading
the plan and the co-review of the plan are standing workflow and get no
step of their own.

## How detailed

Test each item by asking whether two competent implementers, given the same
plan, would write code that behaves differently. If they would, the item is
a decision and goes into the plan. If they would differ only in style, it
stays out.

Decisions, written into the plan:

- Where the change attaches (hook, call site, entry point), and what
  crosses each module boundary, with its shape, dtype, owner and lifetime.
- What is refused at entry, and what happens on failure.
- For each file, its responsibility and the existing file or function in
  the repo it mirrors. For a port of outside code, the upstream file and
  lines it follows.
- Interfaces between modules at signature level.
- Every deviation from the source being followed, with its reason.

Mechanics, left out:

- Function bodies, internal helpers and their names.
- Facts the implementer finds by running the code, such as an operator
  trace or an exact dispatch order. The plan names the check that will
  catch them instead.

Gaps are acceptable, guesses are not. An omission the implementer fills by
following one pointer the plan gives is fine. An omission that forces a
choice between behaviors is a missing decision, so write it down or list it
as an open item for the user. A later phase gets its direction and an open
list, never decisions forced early.

## How many checks

### Base standard

Start from first principles, with the numbers the work exists to report.
Each number gets one assertion that compares it with an independent
derivation, one that does not run the code under test. Most work needs
only two or three such assertions.

Most other checks are the same assertion run in a different situation,
such as another form or mode of the code, a squeezed resource, an injected
failure, a request that ran earlier, or an altered input to a consumer.
Write one runner whose flags set the situation, and one function per
assertion. The check list is then a case table, one row per combination of
flags, each row naming in one line the failure it catches that no other
row catches. A row that cannot do so is dropped.

When the reference is a transcription of outside code, agreeing with it
proves only that the transcription was followed. Anchor it once against an
outside result, such as a published number. Name the checks that live
elsewhere (shared infrastructure, run procedure) instead of repeating them.

Robustness extras (negative controls, edge-case sweeps, deriving the same
quantity a third way) enter only with a concrete failure the table misses.

### The repo's reference

Before writing the check section, ask the user whether the repo already has
comparable accepted work whose checks set the scale, such as a sibling port
or module. When it does, read those checks. That set is the ceiling, the
new plan matches it item by item, and every check beyond it carries its
line from the base standard. When it does not, the base standard alone
applies. Skip the question when the user or the project's memory has
already named the reference.

### Review

Reviews tend to grow the check list. Give the reviewer this check rule as
context. A reviewer's request for a new check or row is accepted when it
names a failure the table misses; otherwise answer it with the existing row
that covers it.
