---
name: wiki-diagram
description: Add Mermaid diagrams (mind maps, flowcharts, sequences, timelines, state diagrams) inside fenced blocks in wiki nodes and map hubs. Use when a node or hub needs a visual supplement or the user asks for a diagram, mind map, or flowchart of vault content. Visual layer only, never a substitute for [[wikilinks]].
---

# Wiki Diagrams (Mermaid)

## When to use
- You need to add visual structure (mind maps, flowcharts, sequence diagrams) inside a wiki node or map.
- The user requests a diagram, map, or flowchart that can be expressed as Mermaid text.

## When NOT to use
- You need to embed a screenshot, photograph, or complex visual that cannot be Mermaid (use `wiki-image`).
- You are trying to replace `[[wikilinks]]` with a diagram (diagrams are supplementary).

Turn a node's knowledge into a durable, human-readable visual artifact for learning and recall, rendered as Mermaid embedded in plain `.md`. The diagram stays as text inside a fenced block, so it survives any tool and renders natively in Obsidian and GitHub.

## When to use

- Break a concept into its parts (mind map).
- Show a process, decision tree, or dependency order (flowchart).
- Show who calls whom across an interaction or protocol (sequence).
- Show a lifecycle or status transition (state diagram).
- Lay out a chronology of events (timeline).
- Compare items on two axes (2x2 quadrant).

## Pick the diagram type

| Learning intent | Mermaid type | Why |
|-----------------|--------------|-----|
| Break a concept into branches | `mindmap` | One root, radial child topics, fast recall scaffold |
| Process, decision tree, dependencies | `flowchart` (`graph TD` or `graph LR`) | Boxes plus arrows model steps, branches, and order |
| Interactions, protocols, who calls whom | `sequenceDiagram` | Actors on lanes, ordered messages over time |
| Lifecycles, status transitions | `stateDiagram-v2` | States plus guarded transitions model allowed moves |
| Chronology | `timeline` | Dated rows order events along one axis |
| Data and relationship models | `erDiagram` | Entities, attributes, cardinality of links |
| Taxonomies, type hierarchies | `classDiagram` | Classes plus inheritance and composition lines |
| 2x2 comparison | `quadrantChart` | Points placed by two scored dimensions |
| Mood or step satisfaction | `journey` | Ranks each step of a user path |
| Part-to-whole proportion | `pie` | One ring split by share |
| Branch and merge history | `gitGraph` | Commits, branches, merges on a timeline |
| Scheduled tasks over dates | `gantt` | Bars span start and end per task |

## Guardrails

- A diagram SUPPLEMENTS the `[[wikilink]]` graph, never replaces it. Add one only where the prose links already meet link-density. No diagram-only knowledge: a diagram alone never satisfies the link-density requirement.
- Prefer clean ASCII labels in diagram text (banned tokens and banned punctuation stay out of labels by habit). The anti-slop checker does NOT scan fenced Mermaid blocks: it strips fenced code before matching, so a sloppy label inside a fence will not FAIL the gate. Mermaid arrows `-->` and `---` are allowed.
- Mermaid-in-`.md` is the default. `.canvas` stays optional and Obsidian-only under C7. Core knowledge never depends on it. The JSON Canvas helper skill is not kept in this repo.
- Place each diagram in a node's `## Diagram` section or a map hub. Keep it small and readable.

## Link a diagram node to a wiki note

Inside a mermaid block, add a `class NodeId internal-link;` line where `NodeId` matches the target note's filename slug. The named mermaid node then clicks through to that Obsidian note, so the diagram joins the wikilink graph instead of standing apart from it.

````markdown
```mermaid
graph LR
    2026-0815-spaced-repetition[Spaced Repetition] --> 2026-0815-active-recall[Active Recall]
    class 2026-0815-spaced-repetition internal-link;
    class 2026-0815-active-recall internal-link;
```
````

For deeper Mermaid syntax (callouts, embeds, link styling), see `.agents/skills/obsidian-markdown`.

## Examples

(a) Status enum lifecycle. A node moves forward as evidence strengthens, and a human can override at any point.

````markdown
```mermaid
stateDiagram-v2
    [*] --> speculative
    speculative --> claimed: one uncontradicted source
    claimed --> verified: two sources or human confirms
    speculative --> verified: human confirms
    verified --> claimed: human override
    claimed --> speculative: human override
```
````

(b) Mind map breaking one concept into branches.

````markdown
```mermaid
mindmap
  root((Photosynthesis))
    Inputs
      Light
      Water
      Carbon dioxide
    Outputs
      Glucose
      Oxygen
    Stages
      Light reactions
      Calvin cycle
```
````
