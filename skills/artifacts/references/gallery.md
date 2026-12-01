# Gallery: pages the owner rejected, and the rewrites that work

Each pair is a real failure from late 2026, the owner's correction in a line, and a rewrite in
artifacts Markdown. Numbers in the rewrites are illustrative. Copy the moves, not the content.

## 1. A metrics report written as a wall of text

**Rejected:** a daily growth post: a monospace table of four sites by five SEO metrics, then thirty lines of
prose about referring domains, keywords, pages to fix and assistant traffic.
**Correction:** "I don't understand what it's trying to say, or what it's comparing against."

**Moves:** say the one change that matters first; chart the comparison; keep three actions; drop the rest
or link it.

````markdown
---
kind: visual
title: Search traffic is flat; one page could double it
summary: Clicks held at 90 this week. One guide page is shown 750 times at position 9 with 0 clicks; a better title is the cheapest win.
needs: Approve rewriting that page's title and description.
facts:
  - 90 clicks this week (+3)
  - 750 impressions on one page, 0 clicks
---

```bar-chart
| Organic traffic, last 30 days | Visits |
| --- | ---: |
| Competitor A | 40000 |
| Competitor B | 7000 |
| Competitor C | 5000 |
| **Us** | 10 |
```
We are the gap. Source: Ahrefs, with the date.

- [ ] Retitle the guide page (750 impressions, 0 clicks)
- [ ] Claim the directory profile that links competitors
- [ ] Draft a page for the search term a competitor ranks #1 on
````

## 2. Companies drawn as boxes of text

**Rejected:** three stacked rounded boxes ("Layer 3: agent apps", "Layer 2", "Layer 1"), each listing
company names as plain text, with a paragraph beside them.
**Correction:** where are the logos and the links? Why are these blank, text-heavy diagrams?

**Moves:** real things shown as themselves: logo, linked name, one line each. The structure is a short
table, not a drawing.

````markdown
| Layer | Who | Rush's role |
| --- | --- | --- |
| Agent apps | ![](logos/cursor.png) [Cursor](https://cursor.com) · ![](logos/devin.png) [Devin](https://devin.ai) | Our console is one |
| **Run and govern** | ![](logos/rush.png) **[Rush](https://getrush.ai)** · ![](logos/factory.png) [Factory](https://factory.ai) | **Where we compete** |
| Sandboxes | ![](logos/e2b.png) [E2B](https://e2b.dev) · ![](logos/modal.png) [Modal](https://modal.com) | We buy here |
````

Logos are favicons downloaded beside the Markdown and listed in `assets:`, so the page stays one file.

## 3. People shown as letters in circles

**Rejected:** an onboarding walkthrough where three personas were initials in circles, and the email they
receive was an empty panel saying "No email at this step."
**Correction:** hard to comprehend visually; give the persona a face; stop making silly diagrams.

**Moves:** a person gets a photo or generated portrait; show the actual artifact they receive (the
rendered email capture), not a placeholder.

````markdown
```gallery
{"layout": "grid", "columns": 3, "items": [
  {"src": "people/maya.jpg", "caption": "Maya, marketer at acme.com: has the free $1"},
  {"src": "emails/day0-welcome.png", "caption": "What Maya gets 15 minutes after signup"},
  {"src": "emails/day2-still-ready.png", "caption": "Day 2, if she hasn't run anything"}
]}
```
````

## 4. A pipeline drawn as ten monospace boxes

**Rejected:** a figure of ten bordered boxes in two rows, each holding a command and two lines of
detail, with dashed amber and teal arrows and a legend explaining the colors.
**Correction:** this figure is really hard to read. Simplify it, or find a different way to convey the idea.

**Moves:** at most six boxes, one to four words each; the detail goes in a list under the figure; no
legend needed when there is one accent.

````markdown
```diagram title="How an agent's page gets drawn"
skill: Skill
catalogue*: Component catalogue
write: Agent writes JSON
check: check
render: render
skill -> catalogue -> write -> check -> render
check -> write : error names the field
```

1. The skill only says "run `artifacts components`".
2. The catalogue in the installed CLI is the truth.
3. `check` rejects unknown fields and says which ones it takes.
````
