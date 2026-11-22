# Spectre Lens

Browser automation and page observation for Elixir. Use `SpectreLens` directly
to navigate, extract views and manage browser sessions. In a Spectre 0.4.1
application, install Lens in a Stack to call those browser operations from a
Server, Skill or Activity.

## Standalone usage

Add Lens to your application's dependencies:

```elixir
{:spectre_lens, github: "elchemista/spectre_lens", branch: "0.2.0"}
```

Install Lightpanda with `mix spectre.lens.install` and verify it with
`mix spectre.lens.doctor`. You can also use an existing Lightpanda binary, a
remote CDP endpoint or a custom browser backend. The runtime uses the browser
you provisioned. [Standalone installation and backends](docs/STANDALONE.md).

```elixir
{:ok, browser} = SpectreLens.open(instances: 1)

try do
  {:ok, tab} = SpectreLens.new_tab(browser, url: "https://example.com")
  {:ok, view} = SpectreLens.look(tab, include: [:markdown, :links])
  IO.puts(view.markdown)
after
  SpectreLens.close(browser)
end
```

`open/1` starts the browser runtime, `new_tab/2` navigates a tab, and `look/2`
collects the requested sections. `close/1` releases the runtime and its tabs.
The standalone dependency graph contains no Spectre core.

## Integration with Spectre 0.4.1

Add `{:spectre, "~> 0.4.1"}` alongside Lens. The Stack installs the browser
tools, the Agent recognizes a URL, and the Server asks Lens to observe it.

```elixir
defmodule MyApp.WebStack do
  use Spectre.Stack

  install Spectre.Lens do
    backend(SpectreLens.Browsers.Lightpanda, instances: 1)
  end
end

defmodule MyApp.WebServer do
  use Spectre.Server

  def handle_flow({:web, :read_url}, %{text: url}, ctx) do
    call_tool(ctx, {:lens, :look}, %{target: %{url: url}}, on_result: :page)
  end

  def handle_result(:page, {:ok, view}, ctx), do: respond(ctx, view.markdown || "")
  def handle_result(:page, {:error, _}, ctx), do: respond(ctx, "I couldn't read that page.")
  def handle_result(tag, result, ctx), do: super(tag, result, ctx)
end

defmodule MyApp.WebAgent do
  use Spectre.Agent, stack: MyApp.WebStack, server: MyApp.WebServer

  flow :web do
    on(:read_url, regex: ~r{^https://[^\s]+$})
  end
end
```

Add the Stack runtime to your application's supervised children. Pass its name
to the Server so both cognitive and governed calls can resolve the browser.

```elixir
{Spectre.Stack.Runtime, stack: MyApp.WebStack, name: MyApp.WebRuntime}
```

```elixir
{:ok, server} =
  Spectre.Server.start_link(
    agent: MyApp.WebAgent,
    stack_runtime: MyApp.WebRuntime,
    consumer: self()
  )

{:ok, _interaction} = Spectre.Server.input(server, "https://example.com")
```

`{:lens, :look}` identifies the installation and operation. Use the installation
alias in place of `:lens` if you set `as:` on `install`. `on_result: :page`
selects the first argument of `handle_result/3`. If omitted, that argument
defaults to the operation name. The consumer receives the Server's response.

### Browser operations

| Operation | Arguments to `call_tool` | Result and behavior |
| --- | --- | --- |
| `{:lens, :open}` | `%{url: url}` | `{:ok, tab}` for a cognitive open. Keep the portable tab map to reuse or close it. |
| `{:lens, :look}` | `%{target: %{url: url}}` or `%{target: %{tab: tab}}` | `{:ok, view}` for a cognitive read. A URL uses a temporary tab that Lens closes. A supplied tab stays open. |
| `{:lens, :close}` | `%{tab: tab}` | `{:ok, %{closed: true}}` when the tab is released. |
| `{:lens, :act}` | `%{tab: tab, action: %{type: "click", ref: "#save"}}` | A GAM result. Available when an `:act` binding is configured. |

A view carries `trust: :untrusted` and escaped `context` for prompt use. Keep
live tab handles, connections and credentials in the caller-owned runtime.
Scope that runtime to the intended users because a portable tab reference
identifies a resource. URL policy defaults to public destinations.

### Require consent with GAM

Pair the navigation bindings because both `:open` and `:look` can access a URL.
The optional `:act` binding covers click, fill, submit, scroll and navigation
through an existing tab. Each binding names a distinct application operation.

```elixir
install Spectre.Lens,
  bind: [open: :browser_open, look: :browser_look, act: :browser_action] do
  backend(SpectreLens.Browsers.Lightpanda, instances: 1)
end
```

With that Stack, pass the allowed operations to the root Server:

```elixir
gam: [
  operations: %{
    browser_open: [confirm: true],
    browser_look: [confirm: true],
    browser_action: [confirm: true]
  }
]
```

The same `call_tool` queues the proposal. Spectre admits the operation after
consent and reports `{:governed, %{outcome: %{status: :succeeded}}}` on success
or a consent result such as `{:consent, :rejected}`. `{:governed_unknown, details}`
means the effect needs reconciliation. For cognitive opens and closes,
`{:tool_unknown, details}` likewise calls for checking the browser state before
retrying. [Core tool execution and results](https://github.com/elchemista/spectre/blob/0.4.1/docs/STACK_TOOLS.md).

## Documentation

- [Standalone API, browser backends, sessions and exports](docs/STANDALONE.md)
- [Migration to scoped tools and GAM configuration](docs/MIGRATING_TO_SPECTRE_0_4.md)
- [Public API](docs/PUBLIC_API.md)
- [Spectre LiveView demo](https://github.com/elchemista/demo_spectre)
