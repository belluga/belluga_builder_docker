# Builder artifact checks

Use authenticated Builder MCP for Project operations and published artifact readback. The shared [Delphi artifact preflight](../delphi-ai/local-api/contract.md#agent-artifact-preflight) checks the exact local checkout in a prepared evaluator with network access disabled.

From the Builder root, use the canonical absolute Git root of the selected artifact checkout:

```sh
delphi-ai/tools/builder_artifact_preflight.py prototypes \
  --company-id '<company-id>' --project-id '<project-id>' \
  --checkout '<canonical-absolute-git-root>' --mode working-tree
```

Use `design-system` for structural Design System validation and `landing-freshness` for local Knowledge origin freshness. Landing freshness takes no mode flag. For the explicit offline Foundation Design System mode, supply the authorized workspace roots and trusted map only as required by the contract. Keep local paths, maps and credentials private.

Consume fresh stdout. Structural results do not render, publish or approve an artifact. The Registry and Project Reader stay on private service connections.
