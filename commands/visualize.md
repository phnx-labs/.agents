---
description: Turn a concept, dataset, or finding into one visual page a busy human gets in a single scroll — the answer first, real things shown as themselves, charts for numbers, a proper diagram for a system, rendered with artifacts-cli.
argument-hint: "<what to visualize>"
---

Make a visual for **$ARGUMENTS**. The reader runs dozens of agents and gives this page one
scroll. Optimize for how fast they understand and decide, not for completeness.

## Before you draft

Write these two lines first; they become `summary:` and `needs:`.

- **Answer:** the one sentence the reader should remember ("CI is red because the Hetzner bill lapsed").
- **Decision:** what they do next, or "none".

If you cannot write the answer yet, you are not ready to draw.

## Pick the form by the job

- **Numbers compared across things:** a sorted `bar-chart`. When one value is the problem and the
  fence cannot color it, use a small status panel (inline SVG) with gray for normal and one warning
  and one danger color, named in the caption.
- **Numbers over time:** a `line-chart`.
- **A flow, a system, or what a change does:** one proper technical diagram in the notation an
  engineer recognizes ([diagram-conventions.md](../skills/artifacts/references/diagram-conventions.md)):
  short labels, labeled arrows, a one-line caption. For a change, current and proposed side by side.
- **Companies, products, people:** each one as itself, with its logo or photo, a linked name and one
  line of what it is, as cards or a short list.
- **A UI, a page, a product:** a real capture or clip (`gallery`, `video`), not a description.
- **Steps the reader does:** a task list.
- **One claim:** one sentence. Not a figure.

### Tables are a last resort

The reader cannot glance at a table. They have to read every row and column to find the point, and
they have said so again and again. Before writing one, ask what the reader should see, then draw that:
a ranking is a bar chart, a choice is a few cards with the winner marked, a structure is a diagram.

Keep a table only for exact values the reader will look up, and then keep it small enough to take in
at once: a handful of rows, short cells that never wrap, no paragraph in a cell. Anything longer goes
in an appendix or an `explorer`. Never answer a cluttered diagram by turning it into a table.

### Diagrams: one good one beats several

A clear diagram is often the best figure on the page. Draw one when the content has structure (a
flow, a boundary, a before and after); skip it when a sentence says the same thing. One or two per
page is plenty. Every arrow says what moves or happens next ("calls", "writes", "if pause loses memory");
an arrow labeled with a property of the box it points to is not a flow. A ranking is not a flow either:
draw it as a sorted chart or a short list with the winner marked. What fails is a diagram with sentences
in its boxes, rounded boxes standing in for real things, or arrows that mean nothing.

## Cut prose, never substance

Shorten by removing repetition and narration, never by dropping what the decision depends on. Every
blocker, risk, gate the choice must pass ("pause keeps memory"), condition or exception you found stays on the page, as one line each under a heading such as
"What could change this". Proof the reader would want (the one command output that shows it works) stays too.

As a guide: the page body reads in a couple of minutes (roughly 600 words of prose, not counting the risk
lines and the proof); a box or node holds a few words, not a sentence; background goes in a linked appendix.

Colors come from the product's tokens. Gray carries context and **one** accent marks the point; a
status panel may add one warning and one danger color. Every color you add must mean something you can name.

## Show real things

When the page names a company, tool, person or page, show it as itself. Download the logo or favicon
(`https://icons.duckduckgo.com/ip3/<domain>.ico`, or the site's own logo) beside the Markdown, list it in
`assets:`, and link the name to its site. A person gets a photo or avatar. Cite numbers next to the
number, with a link.

## Learn from what failed

Read [references/gallery.md](../skills/artifacts/references/gallery.md) before drafting: real pages the
owner rejected, each beside the rewrite that works. Copy the rewrites' moves, not their content.

## Build, check, show

Follow the `artifacts` skill for paths, frontmatter, rendering, inspection and delivery. A visual gets the
same non-author `artifact-critic` review as a plan or report, judged by the owner rubric in its definition.
Fix every BLOCKING finding before the owner sees the page.
