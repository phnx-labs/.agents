---
name: artifacts
description: "Make plans, reports, reviews and visual explanations the owner reads: Markdown rendered with artifacts-cli, or a hand-written self-contained HTML page for before/after reviews and prototypes. Use for implementation plans, plan mode, architecture diagrams, infographics, dashboards, comparisons, data stories, feedback reviews, or any request to render or present an artifact visually."
---

# Artifacts

An artifact is a page in `~/.agents/artifacts/` that you open for the owner, made
with this skill.

Pick the form by the job:

- **Markdown rendered with artifacts-cli** for plans (the plan-presentation hook
  checks its output), reports and documents. Author the Markdown, add semantic
  HTML or inline SVG where layout requires it, render it, and never edit the
  generated HTML.
- **A hand-written HTML page** for anything the owner reviews visually: a
  before/after, a feedback walkthrough, a prototype with working controls. One
  self-contained file in the product's own tokens, images embedded, no CDN
  libraries; scripts are allowed. Follow "Review pages" below.

## Choose the kind

- `plan`: implementation intent, behavior, architecture, validation, risks, and tracking.
- `visual`: one visual explanation, infographic, dashboard, comparison, or data story.
- `report`: findings, evidence, and recommendations. Follow the shared pipeline;
  choose figures that make the evidence easier to understand.

The kind changes the content contract, not the rendering pipeline.

## Shared pipeline

These steps are for Markdown artifacts. A review page follows "Review pages" below
and its own contract.

1. Check the installed CLI:

   ```bash
   command -v artifacts
   ```

   If it is missing for a Markdown artifact, report that prerequisite. A review
   page is hand-written HTML and does not need it.

2. Resolve a durable artifact directory before writing. Honor the repository
   policy when output ships with a feature: commit it through a linked worktree.
   For standalone output, first check whether the usual home below is itself
   inside a git checkout:

   ```bash
   DATE=$(date +%F)
   ARTIFACTS_DIR="$HOME/.agents/artifacts/$DATE/<slug>"
   ```

   `~/.agents/` is itself a checkout, and its `.gitignore` excludes `artifacts/`,
   so `~/.agents/artifacts/` is the one home for standalone output. Write
   nowhere else: the session index reads `.artifact.json` sidecars only there, so
   a page written elsewhere never reaches the owner's session card. The `<slug>`
   level keeps concurrent authors from colliding on `plan.md`.

   Never write into a primary checkout, locally or when copying to another
   machine. Whether `<repo>/.agents/artifacts/` is tracked depends on that
   repository. Deliberately committed artifacts belong in its linked worktree
   and PR; do not assume a directory name makes a write safe. Once the boundary
   check is complete and the destination is chosen, create it with
   `mkdir -p "$ARTIFACTS_DIR"`.

   Alongside the Markdown and HTML, write `.artifact.json` so the artifact is
   findable days later by slug rather than by a path someone has to remember:

   ```json
   {"v":1,"slug":"<slug>","title":"<title>","kind":"plan","session":"<id>",
    "agent":"<harness>","host":"<machine>","share_url":null,"ticket":null,
    "created_at":"<date>","updated_at":"<date>"}
   ```

   When the artifact is published, record the returned full URL in `share_url`
   and pass its slug back via `--slug` on the next publish — that is what keeps
   a long-running artifact on one stable link.

3. Capture the subject project before authoring in that directory. Run
   `agents projects list --json` and match the project the artifact is about,
   using its repository and bound directories. `name` is the stable project ID;
   `linear.name`, when present, is its readable name. Keep IDs unchanged,
   including dots, dashes and underscores; do not guess a display name by
   title-casing a repository slug. A shared monorepo alone may not identify
   which project the artifact concerns.

   From the subject project's checkout or linked worktree, scaffold into the
   absolute durable output path, then edit that Markdown:

   ```bash
   artifacts new visual --project <registered-project-id> --out "$SOURCE"
   ```

   Choose `plan`, `report`, or `visual` for the task. Require `kind` and `title`;
   require `surface` for plans. Verify `project`, `repository`, `harness`, and
   `agent` in the written frontmatter before rendering. For hand-authored
   Markdown, supply these explicitly from the same subject context. Rendering
   a file in `~/.agents/artifacts/` cannot infer its subject checkout from its
   storage location. If no registered project matches, use the known project
   name and actual repository; leave unknown metadata unknown.

   Preserve the creating harness when another agent merely re-renders the file.
   The renderer owns its creator logo, cover and favicon; do not hand-build
   those in the body. Use a concise artifact title without repeating the project
   prefix. If recording `created` and `updated`, use real ISO timestamps with a
   timezone, preserve `created`, and change `updated` only when the source
   changes. Never reset either timestamp when the page is opened.

   Put every related ticket, PR, issue, or design URL in `links`. Mirror those
   URLs under `## Tracking` in plans. Use `tracking` for a short primary id.

   Fill the top band (artifacts-cli 0.21.0+). The owner scrolls once, so the
   renderer puts three things under the cover, before the Related chips:
   `needs:` (what the owner must decide or do, one sentence or a list, with the
   link to act on it), the progress of every task list in the body, and `facts:`
   as key numbers (`8 of 30 asks clear` renders as a big number over its label).
   An ask is never item five of a closing list; `check` warns when the body asks
   for something and `needs:` is empty. With `repository: owner/repo`, `PR #123`,
   commit SHAs and `dir/file.ts:42` link themselves, and an issue key such as
   `PHNX-123` links once its ticket URL is in `links`, so cite work by id and
   every claim is checkable from the References list.

   Headings state their point ("CI is blocked on billing"), so the contents
   rail reads as the summary. Reports and visuals have no required headings;
   `check` warns when every heading is a slot like Summary or Findings. Keep a
   plan or report under about 2,500 words (a visual follows the shorter guide in
   `commands/visualize.md`): the point and its evidence, with the long tail
   behind an explorer or in a linked appendix.

   Use Markdown for headings, prose, tables, lists, and fenced code. Use direct
   HTML only for grids, panels, figures, and callouts. Draw architecture, flows
   and dependencies with a `diagram` fence: write `id: Title | detail` boxes and
   `a -> b : label` edges, mark the focal box with `id*:`, and the renderer lays
   it out with readable text on desktop and phone. Hand-placed SVG is where the
   unreadable diagrams came from; keep inline SVG for mockups, timelines and
   illustrations a graph cannot express, and keep its text at 11 px or more
   after scaling (`check` warns). Read
   [references/authoring.md](references/authoring.md) before adding HTML or SVG. Before drawing a diagram, read
   [references/diagram-conventions.md](references/diagram-conventions.md) for the
   notation the field expects.

   State the artifact's purpose and what the reader should understand, decide or
   expect from it near the beginning. Plans must make the goal, observable expected
   outcome and success checks visible before implementation details; use the
   planning brief rather than inventing targets or hiding acceptance in disclosures.

   Design a reading path: the conclusion and consequence first, the important
   comparison or relationship next, then inspectable detail and sources. A reader
   should know what matters before opening anything. Preserve correct terms,
   qualifications, units, denominators, timeframes and unresolved decisions; when
   rewriting, account for the original claims rather than quietly dropping them.

   Pick components by the job. Ask: `needs:`. State: a status list (✅ ❌ ⚠️ ➡️
   lines). Steps: a task list. A feature: a capture, or a clip
   `![The interaction](clip.mp4)` that plays muted and loops; a page linking a
   UI PR with neither gets a warning. A system: `diagram`. Numbers: `bar-chart`,
   `waterfall` (totals computed) or `line-chart`. One takeaway: an
   `artifact-callout`. Code: `excerpt` or `diff`. Drill-down: `explorer`.

   Choose the form by the reader's task. Use prose for a simple claim, charts for
   quantitative patterns, diagrams for containment, dependencies or sequence, and
   a small table only for exact values the reader looks up. The owner reads a long
   table cell by cell and finds it the hardest form on the page: a ranking is a
   chart, a choice is a few cards, a structure is a diagram, and a table that keeps
   its place stays short with cells that never wrap. A card is
   useful for an independent unit; do not automatically turn every record into a
   tile or every number into a stat. Long inventories belong behind disclosure or
   in an appendix. A table warning asks for judgment, not automatic conversion.

   Never fold away what the reader must judge: a finding, a decision, a reason or
   a number belongs on the page, not behind a click. The `explorer` component is
   for real drill-down only (service → module → evidence, where most readers stop
   at the overview): rows with children, and a shared `metric` when the rows carry
   numbers. Six things you decide on are a short list or cards, not an
   explorer. Run `artifacts components`, then one `artifacts components <name>
   <name>…` call for every component you will use (artifacts-cli 0.22.0+; an
   older CLI takes one name per call) to get their contracts and examples. Fill
   in data; let the renderer own
   layout, keyboard behavior and printing. If the installed
   version lacks that command or component, use supported native disclosure or
   links and state the limitation. Do not invent a component, callback, or working
   control the renderer does not implement. See the authoring reference.

   The installed catalogue is the full list and grows with each release: check
   `artifacts components` before hand-writing HTML for anything a component
   might cover. For media and social content (artifacts-cli 0.19.0+) it has, for
   example, `post` for a post as X, Threads, Bluesky, LinkedIn, Reddit or
   Instagram shows it, `video` for a recording (a reel with `"aspect": "9:16"`),
   `gallery` for screens or photos to compare, `events` for a schedule and `link`
   for the one source worth opening. Each takes JSON. Look up every component
   you need in that one call, write, then render: a render error names the
   fields the failing level takes, so fix a typo from the error without another
   lookup. Use real names, media and counts, never invented engagement.

   Cite evidence near the claim it supports, with descriptive links or `excerpt`
   fences pinned to the source revision. Put source details inside the relevant
   disclosure when they interrupt the overview. Decorative chips and repeated
   metadata must not dominate the reading path.

4. Preserve the target product's visual language. Keep an existing `DESIGN.md`.
   If none exists and durable project branding is useful, create one with:

   ```bash
   artifacts new design
   ```

   Probe design tokens, CSS variables, Tailwind configuration, logos, and the
   live product. Define both light and dark palettes. Keep the in-page theme
   toggle and default it to `prefers-color-scheme`.

5. Validate and render:

   ```bash
   artifacts render "$SOURCE"
   ```

   `render` runs every `check` rule first and writes nothing while an error
   stands, so one command validates and renders; run `artifacts check` alone
   only to validate without writing. Rendering writes `<source>.html` beside the Markdown. Fix errors in Markdown
   or `DESIGN.md`, never in generated HTML.

6. Inspect the rendered file headlessly. Check both themes, desktop and mobile
   widths, image loading, SVG bounds, overflow, interactive behavior, and browser
   console errors. Exercise each meaningful control: open, inspect, close, follow
   sources, and navigate by keyboard. Check expanded states and effective text
   size after SVG scaling, not just the declared font size. Capture the normal
   entry view as well as the detail being demonstrated.
   Inspect with your own headless browser, never the user's.

   **A render is verified only when you have looked at the actual pixels.** A clean
   `artifacts check`, an exit-0 render, an empty console, or a loader that reports
   "complete" are proxies, not proof — screenshot the output and read the image
   before you call any section done. A capture that lands mid-paint, mid-scroll, or
   on the wrong section looks authoritative while being wrong, and describing a
   section from a shot you never confirmed shows it is how a broken figure ships. On
   a tall page with a sticky nav, scroll the target into view, let it settle, and
   confirm the intended element is in the frame before trusting the shot.

7. Before presenting a `kind: plan`, `kind: report` or `kind: visual`, get a non-author verdict
   on the presentation. Spawn the `artifact-critic` subagent by name
   ([subagents/artifact-critic/AGENT.md](../../subagents/artifact-critic/AGENT.md));
   on a harness without named subagents, hand that definition to an independent
   `agents run` on another harness. Never review your own artifact from the
   authoring session. Resolve every BLOCKING finding, re-render, and let the
   critic record its verdict in the frontmatter as
   `review: {agent, session, verdict, findings}`. A plan is not presentable
   without `verdict: pass`; the plan-presentation hook checks for it. Only this
   block can answer a table warning.

8. Share it owner-only, then open the share link for the owner, unasked. The
   local file is the source; the link is the deliverable. It opens on any of the
   owner's devices, carries a comment rail, and lists in the Rush console under
   Artifacts. A local path opened from another host is only a copied snapshot.

   ```bash
   artifacts share "$PAGE" --visibility me --json   # republish: --slug <slug>
   browser show "<url from the result>" --json
   ```

   Share the rendered HTML (or Markdown, which renders first), hand-written review
   pages included. Record the URL in the sidecar's `share_url`, then post it on the
   ticket and the PR the page covers, so each points back to the artifact the way
   the artifact links to them. Never share by committing the page to a repository.
   `me` opens only for the owner; widen to `--visibility org` or `public` only when
   the user asks. Never put credentials or confidential material in the source,
   `DESIGN.md`, or a widened share. When the share fails (signed out, no endpoint),
   open the local HTML instead and say why the link is missing.

   The turn that presents a plan, report, review or visual is the turn that shares
   and opens it. Never hand back a path and wait to be asked; the owner runs
   hundreds of sessions and cannot chase links. Check the `browser show` result for
   the actual viewer or fallback, and give the share URL in the reply.

   For a visual change, include inspected before/after captures at comparable
   widths and states, with a short statement of the expected difference. For
   interaction, show the opened state or a short recording as well as the entry
   view. Label mockups as proposed and captures as observed; screenshots of a
   prototype do not prove a production rollout. If the interactive machine is
   unreachable, keep the share link and report it with the source path.

## Evidence: captures and claims

A figure that carries evidence — a screenshot of a live page, a capture of a real
product — is the part a reader trusts most, so it is held above "the command
exited 0."

- **Settle a live page before capturing it.** Lazy-loaded images and scroll-reveal
  animations make the visible pixels lag the DOM, so a load count ("7/7 images
  loaded") is not "fully rendered." Scroll through to trigger lazy content, wait for
  the network to go idle and animations to finish, then look at the capture. Scrolling
  back to the top can re-trigger an entrance animation — capture in place, and read the
  image before embedding it. A mid-animation screenshot embedded as proof of a problem
  undercuts the very point it illustrates.
- **A claim about how a live surface behaves is confirmed by performing the action,
  not by reading the DOM once.** Whether a card, icon, or link navigates — click or
  hover it and observe the result. A single `<a>`-tag scan misses JS click handlers and
  mispositioned hit targets, and asserting "dead link" from one static probe puts a
  wrong claim in a deliverable. State in the figure how the behavior was verified.

## Review pages (hand-written HTML)

When the owner asks to see a change, a before/after, or what you made of their
feedback, build this page:

- Open each section with the owner's own words, with the recording time when
  there is one.
- Left: the real before, a capture of the live product or the command output you
  ran. Right: the proposed or built after, in the product's own components and
  tokens; a working mockup when interaction is the point.
- Number the marks: red on the problem in the before, gold on the change in the
  after, the same number for the same issue. Put a mark beside the thing it names,
  never over text.
- Under each side, one or two sentences per number. Code locations go last, on one
  muted line.
- Label every after as built, tested, mockup, or proposed.
- Nothing the owner needs to judge is folded away. End with a table mapping each
  thing the owner said to the section that answers it.

Review page contract:

- One `index.html` in `~/.agents/artifacts/<date>/<slug>/` (or the durable
  directory from step 2), images embedded, with a `.artifact.json` beside it and
  any evidence files the page cites.
- Each section captured at desktop and phone width with a headless browser on your
  own machine, and the pixels read: every mark sits on what its note names, and
  nothing overflows.
- The `artifact-critic` reviewed the page before the owner sees it; record its
  verdict as `"review": {"agent", "session", "verdict"}` in `.artifact.json`.
- Shared owner-only and its link opened on the owner's machine without being
  asked (step 8); the reply names the link.

## `kind: plan`

Write `<selected artifact directory>/plan.md` with frontmatter shaped like:

```yaml
---
kind: plan
surface: internal # internal | cli | web | native | api | workflow
title: <plain factual headline>
summary: <problem and intended outcome>
status: draft
links:
  - <ticket-or-PR-url>
---
```

The plan must begin with behavior the reviewer can judge, then explain the
implementation. Read [references/product-brief.md](references/product-brief.md)
for the product overview, goals, non-goals, journeys, and acceptance checks. Keep the floor headings below, in this relative order.
`artifacts check` errors if Purpose, Proposed Changes, Public Interface,
Validation, or Risks are missing.

Extra `##` sections that carry evidence belong between Intent/Purpose and
Proposed Changes. They are **content**, not a second closed heading list. Do
not mint empty `## Behavior first` / `## Competitive teardown` / `## Options
considered` shells to look complete. Put the evidence under whatever title
reads. When the topic has a live product, a competitor, or a real architecture,
the plan must actually contain:

- the flows the change must deliver, each with today's gap
- field notes from driving the live product, with captures
- a proposed-architecture system diagram (modules, arrows, layers — follow the
  diagram recipe in [references/authoring.md](references/authoring.md))
- load-bearing choices with options / implications / winner
- independent-panel findings (ADOPTED / REJECTED, linked to `file:line`) when a panel ran
- external URLs for outside-world claims

A one-file bugfix skips this (one line for alternatives is enough). Do not
invent a second frontmatter schema. Do not drop required headings to make room.
A heading skeleton plus one invented SVG compiles and is not a plan a reviewer
can judge.

Floor headings, in this relative order:

1. `## Focus for review` — two to five concrete decisions or tradeoffs.
2. `## Intent` — restate the user's ask. (`## Purpose` also satisfies the checker.)
3. `## Current architecture` — a system diagram of how affected modules
   communicate today (boxes + arrows for calls / data / control; layers distinct).
   A filename table does not replace it. Add a proposed-state diagram when the
   architecture changes.
4. `## Proposed Changes` — show load-bearing changes as per-file `diff` fences.
5. `## Public Interface` — commands, flags, APIs, or visible behavior.
6. `## Plan` — render the task checklist.
7. `## Validation` — commands and end-to-end proof.
8. `## Risks` — concrete corner cases linked to `file:line` (misconfig, leaked
   resource, boot path that dies), not "this might be hard".
9. `## Tracking` — linked tickets and PRs.

### Plan figure contract

Declare `surface` exactly as `internal`, `cli`, `web`, `native`, `api`, or
`workflow`. The plan-presentation guard reads this frontmatter before allowing a
plan to be presented.

For `surface: internal`, include at least one live drawn `<svg>` containing real
SVG primitives. Every `## ...architecture...` section must contain its own drawn
figure; a table names components but does not show their relationships.

For `cli`, `web`, `native`, `api`, and `workflow`, include one product-faithful
current-versus-proposed figure with this exact semantic contract:

```html
<figure class="artifact-figure artifact-behavior">
  <section data-state="current" data-evidence="capture">...</section>
  <section data-state="proposed" data-evidence="mockup">...</section>
</figure>
```

Each state must use `data-evidence="capture"` or `data-evidence="mockup"`.
Prefer a real capture of the live current product; otherwise build a faithful
mockup matching the actual layout, typography, components, and output. An
architecture SVG does not replace this behavior figure. A plan that lists
`.tsx`, `.jsx`, `.vue`, or `.svelte` components is treated as user-visible even
if it declares `surface: internal`.

The compiler's figure requirement is a floor (one drawn SVG, or one
current/proposed behavior figure). Live captures of the current product or
competitors, and a drawing inside every architecture section, are how the
plan becomes reviewable.

Also include one fenced code block and one `artifact-callout`. Treat warnings
about these as work to fix before presenting. A table is not a floor and never
was a substitute for the required behavior or architecture figure; choose other
forms by the reading-task guidance in step 3.
For multi-step plans, create the local harness task checklist before presenting;
this does not require creating or claiming tracker tickets during planning. The
Stop/plan-exit guard checks for it separately from the render.

## `kind: visual`

Write `<selected artifact directory>/<slug>.md` with `kind: visual`, a precise
title, and a short single-takeaway summary. Choose the page shape from the
content: infographic, explainer, status dashboard, data story, or comparison.

Make one hero figure the visual spine of the page. A table alone does not count.
Headings state their point; there are no required section names. A feature
leads with its capture or clip, a system with its `diagram`. Choose supporting evidence by its job: excerpts, captures, charts, or exact-value
tables. Give it a clear reading order, labeled connectors or axes, a
caption, and — when color or line style carries meaning — direct labels on the
marks where the figure stays clean, or a legend when direct labels would clutter.

Use interaction to reveal structure, compare states, or inspect evidence while
keeping the main conclusion visible. In Markdown, use a supported component over a
hand-built control; a visual that needs working controls is a hand-written page. Show an explicit affordance and useful opened
state; hover alone must not hide essential information. Motion is optional and
must respect reduced motion. Do not add scripts to Markdown: the renderer owns
behavior there, and authored scripts are rejected.

Quantitative charts must use honest scales, units, source labels, and accessible
color choices. Use the `bar-chart`, `waterfall` and `line-chart` fences for data,
inline SVG only for bespoke explanatory graphics, and the project's established
chart system when one exists.

Follow the forms, table and diagram guidance and real-things rule in `commands/visualize.md`, and read
[references/gallery.md](references/gallery.md) for rejected pages beside their rewrites. Name
the *Big Idea* in one sentence and the reader's *"so what"* before you chart, and
give the piece a narrative arc — beginning, tension, resolution or call to action.
Pick each visual by its job from the effective set — simple text or one big number,
table or heatmap, scatterplot, line, slopegraph, bar, stacked bar, waterfall — and
avoid donut, 3D, and dual-axis (pie only up to ~3 slices). *Declutter*: cut chartjunk, reduce cognitive
load, group with Gestalt proximity and alignment. Then steer the eye with
*preattentive attributes* (size, color, position) — gray the context and highlight
the one thing that matters in a single accent color, keeping labels next to the
marks they name. Chart mechanics: bars start at zero, every axis carries its quantity
and unit, palettes are colorblind-safe (Okabe-Ito categorical, Viridis sequential),
and color is always paired with a label, shape, or line style.

## When the artifact recommends

Make the current problem, proposed result and reason for the change reviewable.
For visible UI changes, show a real current capture beside a product-faithful
proposed state or working prototype. Match the viewport and task; label what was
observed, inferred from code, proposed, or actually verified after implementation.
For behavior or architecture, show the relevant flow or relationship and retain
exact conditions in nearby prose. A simple recommendation can remain a sentence;
putting paragraphs inside SVG boxes does not improve communication.

Keep the comparison close to the recommendation, and attach the evidence that
lets the reader check it. Distinguish merged code from released and verified
behavior. Quantitative claims need sources and timeframes; estimated reductions
remain estimates until measured. Do not invent precision, causal links, module
breakdowns or live results to make a visual look complete.

## Voice

- State what the artifact shows; do not write a slogan for a plan.
- Name concrete files, functions, flags, metrics, and error strings.
- Avoid marketing filler and slop nouns. "Registry" / "platform" / "runtime"
  must resolve to a config table, an OCI image, a protocol, or they do not ship.
- Use at most one em dash per paragraph.
- Write architecture the way a staff engineer would: coupling points, boot
  sequence, control vs data plane, alternatives considered.

## Completion contract (Markdown artifacts)

- Markdown remains the source of truth in the dated artifact directory.
- `artifacts check` and `artifacts render` exit successfully.
- A plan satisfies its declared surface contract exactly.
- A visual contains one hero figure that carries the explanation.
- What the owner must decide or do is in `needs:`, task progress shows in the top
  band, and PRs, tickets, commits and files are cited by id so they link.
- Every embedded capture was viewed at the pixel level before shipping, and any live
  page was fully settled before it was captured.
- Recommendations include their rationale and evidence; visible changes have a
  comparable before/after or working demonstration. Quantities retain sources and
  timeframes. Interactive figures have been exercised in their opened states.
- The rendered HTML is self-contained and branded in light and dark themes.
- The output has been inspected headlessly at desktop and mobile widths.
- A plan, report or visual carries `review:` with `verdict: pass` from the artifact
  critic, a session that is not the author's, and every table it still holds
  is one the critic accepted.
- Shared with `artifacts share --visibility me` and the link opened on the owner's
  machine with `browser show`; headless inspection used your own browser.
- Report the share URL, the source path, and any accepted warnings.
