# Diagram engine upgrade regression checks

Compound ELK layout, nested ZenUML calls and a JSON object exercise the offline engines.

## D092 — Mermaid / ELK compound graph

```mermaid
---
config:
  layout: elk
  elk:
    mergeEdges: true
---
flowchart LR
  subgraph Reader[Native reader]
    Open[Open file] --> Parse[Parse Markdown]
  end
  subgraph Worker[Offline renderer]
    Queue[Queue] --> SVG[SVG output]
  end
  Parse --> Queue
  SVG --> Open
```

## D093 — ZenUML / nested calls and fragments

```zenuml
@Actor User
User -> Viewer.open() {
  Parser.parse()
  if (hasDiagrams) {
    loop (eachDiagram) {
      Worker.render() {
        Engine.layout()
      }
    }
  }
  return document
}
```

## D116 — Mermaid / nested JSON

```mermaid
json
{
  "document": "README.md",
  "engines": ["Mermaid", "PlantUML"],
  "options": {"offline": true}
}
```
