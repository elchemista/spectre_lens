# Migrate Lens to Spectre 0.5

Lens 0.2 requires Spectre 0.5 for Stack integration. Add both dependencies
and use the Stack, Agent and Server setup in the [README](../README.md).
Standalone applications can keep their existing `SpectreLens` calls.

## Replace the helper with scoped tool calls

Use the installation identifier and operation to select a browser tool from
the Agent's Stack. Lens's installation identifier defaults to `:lens`.

| Lens 0.1 helper input | Lens 0.2 command |
| --- | --- |
| `lens(ctx, {:open, url})` | `call_tool(ctx, {:lens, :open}, %{url: url})` |
| `lens(ctx, {:look, url})` | `call_tool(ctx, {:lens, :look}, %{target: %{url: url}})` |
| `lens(ctx, {:look, tab})` | `call_tool(ctx, {:lens, :look}, %{target: %{tab: tab}})` |
| `lens(ctx, {:close, tab})` | `call_tool(ctx, {:lens, :close}, %{tab: tab})` |
| `lens(ctx, {:act, tab, action})` | `call_tool(ctx, {:lens, :act}, %{tab: tab, action: action})` |

Retain `on_result:` to use an existing continuation tag. Without an explicit
tag, use the operation name in `handle_result/3`. For a cognitive operation,
the handler receives the portable result. For a governed operation, inspect
the GAM outcome and handle refused, expired or uncertain results. The
[core tool guide](https://github.com/elchemista/spectre/blob/main/docs/STACK_TOOLS.md)
documents these return shapes, validation and recovery.

Applications migrating from the 0.3 Instance or Action-provider path should
move effects from flow bodies into Server callbacks. Agent flows declare
routes. Server callbacks queue the operation and receive its result. Use
`SpectreLens.discover/2` and `SpectreLens.export/3` for caller-owned workflows
that use discovery and exports. [Historical Instance examples](LEGACY_0_3.md).

## Require GAM consent for navigation

Use both `:open` and `:look` when requiring authorization to access a website.
Lens validates that the bindings come as a pair and use distinct names.

```elixir
install Spectre.Lens,
  bind: [open: :browser_open, look: :browser_look, act: :browser_action] do
  backend(SpectreLens.Browsers.Lightpanda, instances: 1)
end
```

Configure those names under the root's `gam: [operations: ...]`, with
`confirm: true` for each operation that needs human consent. The same scoped
call uses the configured GAM operation. `handle_action/2` can apply application
checks before the proposal. Spectre invokes the registered Lens effect adapter
after admissibility and consent are established. `:close` releases a known tab
as a cognitive operation.

A governed action receives a portable tab map and an object containing a
supported `type` and its fields. For example, `%{type: "click", ref: "#save"}`
identifies the action and DOM reference. The other supported types are
`"navigate"`, `"fill"`, `"submit"` and `"scroll"`. Browser and network options
come from the trusted runtime or installation policy.

A mounted Activity needs its `governed:` references to allow the bound host
operations. An Activity can use the same scoped tools within its permitted
tool scope. [Activity and GAM configuration](https://github.com/elchemista/spectre/blob/main/docs/ACTIVITY_MOUNTS.md).

## Resources, recovery and trust

- Give the root Server the supervised Stack runtime with `stack_runtime:`.
  Stopping that supervisor releases its tabs and browser processes.
- Treat returned tab maps as resource identifiers. Keep browser runtimes
  scoped to the sessions that should access their tabs.
- Treat observations as external data. The projected view includes
  `trust: :untrusted` and an escaped context payload.
- Close known tabs. Configure browser cleanup for abandoned tabs. When
  a nonrepeatable operation's result is unknown, reconcile before retrying.
- Verify allowed and refused consent paths before migrating live
  conversations. Resolve old pending commands before changing the installed
  bindings or restoring on a new build.
