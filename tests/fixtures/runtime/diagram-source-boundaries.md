# Diagram source boundaries

## Multiline DOT label

```dot
digraph {
  a [label=<
    <TABLE><TR><TD>Hello</TD></TR></TABLE>
>];
}
```

## PlantUML DOT with surrounding comments

```puml
' Comment before the diagram.
@startdot
digraph { A -> B }
@enddot
' Comment after the diagram.
```

## Mermaid in a block quote

> ```mermaid
> flowchart LR
>   Hello --> World
> ```
