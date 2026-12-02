# Gallery: page shapes the reader rejected, and rewrites that work

Each pair is a kind of page a busy reader sent back, what they objected to, and a rewrite in artifacts
Markdown. Names and numbers in the rewrites are placeholders. Copy the moves, not the content.

## 1. A metrics report written as a wall of text

**Rejected:** a daily growth post: a monospace table of four sites by five SEO metrics, then thirty lines of
prose about referring domains, keywords, pages to fix and assistant traffic.
**Objection:** the reader could not tell what the post was saying or what it compared against.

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
| Site A | 40000 |
| Site B | 7000 |
| Site C | 5000 |
| Our site | 10 |
```
Source: the SEO tool's export, with the date.

- [ ] Retitle the guide page (750 impressions, 0 clicks)
- [ ] Claim the directory profile that links the other sites
- [ ] Draft a page for the search term Site A ranks #1 on
````

## 2. Companies drawn as boxes of text

**Rejected:** three stacked rounded boxes ("Layer 3", "Layer 2", "Layer 1"), each listing company names
as plain text, with a paragraph beside them.
**Objection:** no logos, no links, and blank text-heavy boxes instead of the companies themselves.

**Moves:** real things shown as themselves: logo, linked name, one line each. Keep the layers, since
the stack is the idea, but each layer is a line of logos, not a box of names. Not a table: a table
would make the reader read every cell to see where each company sits.

````markdown
**Apps.** ![](logos/vendor-a.png) [Vendor A](https://example.com/a) · ![](logos/vendor-b.png) [Vendor B](https://example.com/b)

**Platforms.** ![](logos/vendor-c.png) **[Vendor C](https://example.com/c)** · ![](logos/vendor-d.png) [Vendor D](https://example.com/d)

**Infrastructure.** ![](logos/vendor-e.png) [Vendor E](https://example.com/e) · ![](logos/vendor-f.png) [Vendor F](https://example.com/f)
````

Logos are favicons downloaded beside the Markdown and listed in `assets:`, so the page stays one file.

## 3. People shown as letters in circles

**Rejected:** an onboarding walkthrough where three personas were initials in circles, and the email they
receive was an empty panel saying "No email at this step."
**Objection:** hard to take in visually; the persona needed a face and the scenario needed showing.

**Moves:** a person gets a photo or generated portrait; show the actual artifact they receive (the
rendered email capture), not a placeholder.

````markdown
```gallery
{"layout": "grid", "columns": 3, "items": [
  {"src": "people/persona.jpg", "caption": "The persona: a marketer trying the product"},
  {"src": "emails/day0-welcome.png", "caption": "What she gets 15 minutes after signup"},
  {"src": "emails/day2-still-ready.png", "caption": "Day 2, if she hasn't run anything"}
]}
```
````

## 4. A pipeline drawn as ten monospace boxes

**Rejected:** a figure of ten bordered boxes in two rows, each holding a command and two lines of
detail, with dashed amber and teal arrows and a legend explaining the colors.
**Objection:** too hard to read; simplify it or find another way to show the idea.

**Moves:** a few boxes, one to four words each, every arrow labeled with what happens; the detail goes
in a list under the figure; no legend needed when there is one accent.

````markdown
```diagram title="How an agent's page gets drawn"
skill: Skill
catalogue*: Component catalogue
write: Agent writes the page
check: check
render: render
skill -> catalogue : looks up components
catalogue -> write : fields and examples
write -> check : validates
check -> render : passes
check -> write : error names the field
```

1. The skill only says "run `artifacts components`".
2. The catalogue in the installed CLI is the truth.
3. `check` rejects unknown fields and says which ones it takes.
````

## 5. A long table of records

**Rejected:** sixteen records as a seven-column table, with a source chip that wrapped onto four lines in
every row, then a total row.
**Objection:** nothing to click, and two or three lines per row made the table really hard to read; a
chart would have shown it.

**Moves:** decide what the reader should see (who is largest, in which group) and chart that, sorted,
with the value on the bar. Linked names with logos go under the chart as one line each. The full
records go in the appendix.

````markdown
```bar-chart
| Records by size | Amount |
| --- | ---: |
| Company A (group 1) | 25 |
| Company B (group 1) | 20 |
| Company C (group 2) | 16 |
| Company D (group 3) | 14 |
| Company E (group 3) | 7.5 |
```
Source: each company's announcement, linked below. All 16 records are in the appendix.
````

## 6. A good diagram traded for a table

**Rejected:** a comparison of four providers. One draft drew the adoption order as a short vertical
diagram (the current provider, the one to add next, the fallbacks, each with a few facts). The
"tighter" draft replaced it with a four-column table of properties.
**Objection:** the diagram read faster; the table made the reader scan every cell to see which
provider wins.

**Moves:** keep the diagram when the content has an order or a structure, and give each node a name and
a few words. Each arrow names the step or the condition that leads to the next box, not a property of
it. Mark the recommendation. The exact figures behind it sit in a list or the appendix, and the gates the
choice must still pass stay on the page.

````markdown
```diagram title="Which provider to add, in order"
today: Provider A | in use today
next*: Provider B | same isolation | more memory
then: Provider C | weaker isolation
last: Provider D | container only
today -> next : add next
next -> then : if B fails a gate
then -> last : last resort
```
````
