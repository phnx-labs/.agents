---
description: Turn a concept, dataset, or finding into one visual page a busy human gets in a single scroll — the answer first, real things shown as themselves, charts for numbers, rendered with artifacts-cli.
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

| The content is… | Use | Never |
| --- | --- | --- |
| Numbers compared across things | `bar-chart`, sorted; when one value is the problem and the fence cannot color it, use the status panel below | a table of numbers, a monospace block |
| Numbers over time | `line-chart` | a list of dates |
| Companies, products, people | a row or table with each one's **logo or photo and a link**, one line of what it is | names as plain text, boxes with names in them |
| A UI, a page, a product | a real capture or clip (`gallery`, `video`) | a description of the screen |
| A flow or system | a `diagram` fence, at most 6 boxes, a title of 1–4 words per box | boxes holding sentences |
| Status of several things on several measures | a compact panel (inline SVG is fine) with gray for normal and one warning and one danger color, named in the caption | a one-color bar chart that hides which value is the problem |
| Steps the reader does | a task list | paragraphs |
| One claim | one sentence | a figure |

## Budgets cut prose, never substance

Shorten by removing repetition and narration, never by dropping what the decision depends on. Every
blocker, risk, condition or exception you found stays on the page, as one line each under a heading such as
"What could change this". Proof the reader would want (the one command output that shows it works) stays too.

- Whole page: **under 600 words of prose**, not counting the risk lines and the proof. Background goes in a linked appendix.
- A box, node or tile: **at most 8 words**. If it needs a sentence, it is not a box.
- A table: **at most 7 rows and 4 columns** on the page; more goes behind an `explorer` or in the appendix.
- Colors: the product's tokens only. Gray for context, **one** accent for the point; a status panel may add one warning and one danger color. Every color you add must mean something you can name.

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
