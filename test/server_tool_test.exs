defmodule Spectre.Lens.ServerToolTest do
  use ExUnit.Case, async: true

  alias Spectre.GAM.Value
  alias Spectre.Lens.ServerTool
  alias Spectre.Server
  alias Spectre.Stack.Effects
  alias SpectreLens.{ActionRef, TabRef, View}

  test "managed catalog exposes only bound act and does not promote browser reads" do
    assert %{} = Spectre.Lens.effects(%{options: []})
    effects = Spectre.Lens.effects(%{options: [bind: [act: :browser_action]]})
    assert %{browser_action: %{adapter: ServerTool, operation: :act}} = effects
    assert map_size(effects) == 1
    assert Effects.validate!(effects) == effects
  end

  test "navigation bindings govern both URL entry points" do
    config = %{options: [bind: [open: :browser_open, look: :browser_look, act: :browser_act]]}
    assert %Spectre.Integration{tools: scoped} = Spectre.Lens.integration(config)
    assert scoped.open.descriptor.operations.open.operation == :browser_open
    assert scoped.look.descriptor.operations.look.operation == :browser_look
    assert scoped.close.descriptor.operations.close.path == :cognitive

    effects = Spectre.Lens.effects(config)
    assert effects.browser_open.operation == :open
    assert effects.browser_look.operation == :look
    assert Effects.validate!(effects) == effects

    for bind <- [
          [open: :open],
          [look: :look],
          [open: :same, look: :same],
          [open: nil, look: :look]
        ] do
      assert_raise ArgumentError, fn -> Spectre.Lens.integration(%{options: [bind: bind]}) end
    end
  end

  defmodule BrowserProtocol do
    use SpectreLens.Protocol.Adapter

    def new_tab(instance, opts) do
      {:ok,
       %SpectreLens.Tab{
         id: "tool-tab",
         instance_id: instance.id,
         protocol: __MODULE__,
         handle: %{owner: instance.owner},
         url_policy: SpectreLens.URLPolicy.take_options(opts)
       }}
    end

    def navigate(_tab, "https://unavailable.test", _opts), do: {:error, :navigation_failed}

    def navigate(tab, url, _opts) do
      send(tab.handle.owner, {:browser_navigated, tab.id, url})
      :ok
    end

    def click(tab, ref, _opts) do
      send(tab.handle.owner, {:browser_clicked, tab.id, ref})
      :ok
    end

    def close_tab(tab) do
      send(tab.handle.owner, {:browser_closed, tab.id})
      if is_pid(tab.runtime), do: SpectreLens.Runtime.release_tab(tab.runtime, tab)
      :ok
    end
  end

  defmodule Browser do
    @behaviour SpectreLens.Browser
    def default_protocol, do: BrowserProtocol

    def start_instance(index, opts),
      do:
        {:ok,
         %SpectreLens.Browser.Instance{
           id: index,
           backend: __MODULE__,
           protocol: BrowserProtocol,
           owner: opts[:test_pid]
         }}

    def stop_instance(_instance), do: :ok
    def max_tabs(_instance, _opts), do: 1
  end

  defmodule Stack do
    use Spectre.Stack

    install Spectre.Lens, bind: [act: :browser_action] do
      backend(Browser, instances: 1)
    end
  end

  defmodule Agent do
    use Spectre.Agent, stack: Stack
  end

  defmodule ScopedServer do
    use Spectre.Server

    def init(observer, ctx), do: {:ok, put_private(ctx, :observer, observer)}

    def handle_call({operation, args}, _from, ctx),
      do: {:reply, :queued, call_tool(ctx, {:web, operation}, args)}

    def handle_call(message, from, ctx), do: super(message, from, ctx)

    def handle_result(operation, result, ctx) do
      send(get_private(ctx, :observer), {:lens_result, operation, result})
      no_response(ctx)
    end
  end

  defmodule ScopedStack do
    use Spectre.Stack

    install Spectre.Lens,
      as: :web,
      bind: [open: :browser_open, look: :browser_look, act: :browser_action] do
      backend(Browser, instances: 1, network_policy: :any)
    end
  end

  defmodule ScopedAgent do
    use Spectre.Agent, stack: ScopedStack, server: ScopedServer
  end

  @config %{options: [], backend: nil, policy: nil}

  test "the scoped AgentServer cannot navigate or click before GAM consent" do
    assert {:error, _} = Spectre.ActionConfig.provider(ScopedAgent, :lens)

    stack_runtime =
      start_supervised!(
        {Spectre.Stack.Runtime, stack: ScopedStack, packages: [web: [test_pid: self()]]}
      )

    server =
      start_supervised!(
        {Server,
         agent: ScopedAgent,
         consumer: self(),
         identity: %{subject: "browser-owner"},
         init_arg: self(),
         stack_runtime: stack_runtime,
         gam: [
           operations: %{
             browser_open: [confirm: true],
             browser_look: [confirm: true],
             browser_action: [confirm: true]
           }
         ]}
      )

    url = "https://example.test"
    assert :queued = GenServer.call(server, {:look, %{target: %{url: url}}})
    reject = acknowledge_presentation(server)
    refute_received {:browser_navigated, _, _}
    assert {:ok, _} = Server.decide(server, nil, reject, :reject)
    assert_receive {:lens_result, :look, {:consent, :rejected}}, 5_000
    refute_received {:browser_navigated, _, _}

    assert :queued = GenServer.call(server, {:open, %{url: url}})
    approve = acknowledge_presentation(server)
    refute_received {:browser_navigated, _, _}
    assert {:ok, _} = Server.decide(server, nil, approve, :confirm)
    assert_receive {:browser_navigated, "tool-tab", ^url}, 5_000
    assert_receive {:lens_result, :open, {:governed, %{outcome: %{status: :succeeded}}}}, 5_000

    assert {:ok, tab} = TabRef.to_map(%TabRef{id: "tool-tab", instance_id: 1})
    args = %{tab: tab, action: %{type: "click", ref: "#save"}}
    assert :queued = GenServer.call(server, {:act, args})
    approve = acknowledge_presentation(server)
    refute_received {:browser_clicked, _, _}
    assert {:ok, _} = Server.decide(server, nil, approve, :confirm)
    assert_receive {:browser_clicked, "tool-tab", "#save"}, 5_000
    assert_receive {:lens_result, :act, {:governed, %{outcome: %{status: :succeeded}}}}, 5_000

    assert :queued = GenServer.call(server, {:close, %{tab: tab}})
    assert_receive {:browser_closed, "tool-tab"}, 5_000
    assert_receive {:lens_result, :close, {:ok, %{closed: true}}}, 5_000
    refute_received {:browser_navigated, _, _}
    refute_received {:browser_clicked, _, _}
  end

  defp acknowledge_presentation(server) do
    assert_receive {Server.GAM.Managed, _, {:presentation, %{"presentation_ref" => ref}}}, 5_000
    assert :ok = Server.presented(server, ref)
    assert_receive {Server, ^server, {:pending, _, _}}, 5_000
    ref
  end

  test "all action types use the same explicit governed binding" do
    config = %{options: [bind: [act: :browser_action]]}
    scoped = Spectre.Lens.integration(config).tools
    assert scoped.open.descriptor.operations.open.retry == :never
    assert scoped.look.descriptor.operations.look.retry == :safe
    assert scoped.act.descriptor.operations.act.path == :governed
    assert scoped.act.descriptor.operations.act.operation == :browser_action
    refute Map.has_key?(Spectre.Lens.integration(@config).tools, :act)
  end

  test "preparation validates the provider's closed schema before any browser access" do
    {:ok, tab} = TabRef.to_map(%TabRef{id: "tab", instance_id: 1})
    trusted = %{config: @config}

    assert {:ok, %{"url" => "https://example.test"}} =
             ServerTool.prepare(:open, %{url: "https://example.test"}, trusted)

    assert {:ok, _} = ServerTool.prepare(:look, %{target: %{tab: tab}}, trusted)

    assert {:ok, _} =
             ServerTool.prepare(:look, %{target: %{url: "https://example.test"}}, trusted)

    assert {:ok, _} =
             ServerTool.prepare(:close, %{tab: %TabRef{id: "tab", instance_id: 1}}, trusted)

    assert {:ok, _} =
             ServerTool.prepare(
               :act,
               %{tab: tab, action: %{type: "click", text: "Save"}},
               trusted
             )

    assert {:error, _} =
             ServerTool.prepare(:act, %{tab: tab, action: %{type: "execute_javascript"}}, trusted)

    assert {:error, _} =
             ServerTool.prepare(
               :act,
               %{tab: tab, action: %{type: "click", runtime: self()}},
               trusted
             )

    assert {:error, :lens_tab_reference_required} =
             ServerTool.prepare(:look, %{target: %{tab: self()}}, trusted)

    assert {:error, :invalid_lens_request} = ServerTool.prepare(:unknown, %{}, trusted)
  end

  test "scoped arguments use the same canonical data and reject ambiguous input" do
    url = "https://example.test"
    {:ok, tab} = TabRef.to_map(%TabRef{id: "tab", instance_id: 1})
    trusted = %{config: @config}

    assert {:ok, %{"url" => ^url}} =
             ServerTool.prepare(:look, %{"target" => %{"url" => url}}, trusted)

    assert {:ok, %{"tab" => ^tab}} = ServerTool.prepare(:look, %{target: %{tab: tab}}, trusted)

    refute match?({:ok, _}, ServerTool.prepare(:open, %{"url" => url, url: url}, trusted))
    refute match?({:ok, _}, ServerTool.prepare(:open, %{url: url, opts: []}, trusted))
    refute match?({:ok, _}, ServerTool.prepare(:look, %{target: %{tab: url}}, trusted))
    refute match?({:ok, _}, ServerTool.prepare(:look, %{target: %{url: url, tab: tab}}, trusted))
  end

  test "view projection preserves untrusted content without live handles or native records" do
    view = %View{
      url: "https://example.test",
      title: "Luca",
      markdown: "Uses Shopify",
      actions: [%ActionRef{id: "save", kind: :button, label: "Save"}]
    }

    assert {:ok, {:ok, result}} = ServerTool.project(:look, {:ok, view})
    assert result.trust == :untrusted
    assert result.markdown == "Uses Shopify"
    assert result.actions == [Map.from_struct(hd(view.actions))]
    assert is_binary(result.context)
    assert {:ok, _} = Value.encode(result)
    assert {:error, :nonportable_lens_result} = ServerTool.project(:open, {:ok, %{tab: self()}})

    assert {:error, :nonportable_lens_result} =
             ServerTool.project(:look, {:ok, %{view | links: [%URI{path: "/private"}]}})

    assert {:ok, {:ok, %{receipt: {:snapshot, 1}}}} =
             ServerTool.project(:open, {:ok, %{receipt: {:snapshot, 1}}})

    assert {:ok, {:error, :browser_down}} = ServerTool.project(:look, {:error, :browser_down})
    assert {:ok, :ok} = ServerTool.project(:close, :ok)
    assert {:error, :invalid_lens_result} = ServerTool.project(:look, :unexpected)
  end

  test "failed tab creation releases its reservation and retains outcome uncertainty" do
    stack_runtime =
      start_supervised!(
        {Spectre.Stack.Runtime, stack: Stack, packages: [lens: [test_pid: self()]]}
      )

    context = %{
      agent: Agent,
      options: [stack_runtime: stack_runtime, lens_opts: [network_policy: :any]]
    }

    assert {:error, :definitive_no_effect, {:invalid_lens_arguments, _}} =
             ServerTool.execute_effect(:open, %{}, context)

    refute_received {:browser_closed, _}

    assert {:error, :ambiguous, :navigation_failed} =
             ServerTool.execute_effect(:open, %{"url" => "https://unavailable.test"}, context)

    assert_receive {:browser_closed, "tool-tab"}
    assert {:ok, runtime} = Spectre.Lens.runtime(Agent, context.options)
    assert %{instances: [%{active_tabs: 0, pending_tabs: 0}]} = SpectreLens.Runtime.info(runtime)

    assert {:ok, tab} =
             ServerTool.execute_effect(:open, %{"url" => "https://example.test"}, context)

    assert {:ok, %{closed: true}} =
             ServerTool.invoke(:close, %{"tab" => tab}, %{service_context: context})

    assert_receive {:browser_closed, "tool-tab"}

    assert {:error, :definitive_no_effect, :invalid_lens_effect} =
             ServerTool.execute_effect(:close, %{}, context)
  end

  test "executor adapter acts once through the real provider and close releases the resource" do
    runtime =
      start_supervised!(
        {Spectre.Stack.Runtime, stack: Stack, packages: [lens: [test_pid: self()]]}
      )

    context = %{
      agent: Agent,
      options: [stack_runtime: runtime, lens_opts: [network_policy: :any]]
    }

    {:ok, config} = Spectre.Lens.config(Agent)
    tool_context = %{service_context: context, config: config}

    assert {:ok, tab} =
             ServerTool.execute_effect(:open, %{"url" => "https://example.test"}, context)

    assert {:ok, ref} = TabRef.from_map(tab)
    assert {:ok, browser_runtime} = Spectre.Lens.runtime(Agent, context.options)
    assert {:ok, _live_tab} = SpectreLens.resolve_tab(browser_runtime, ref)

    assert {:ok, args} =
             ServerTool.prepare(:act, %{tab: tab, action: %{type: "click", ref: "#save"}}, %{
               config: config
             })

    refute_received {:browser_clicked, _, _}
    assert {:ok, :ok} = ServerTool.execute(:act, args, context)
    assert_receive {:browser_clicked, "tool-tab", "#save"}
    refute_received {:browser_clicked, _, _}

    assert {:error, _} =
             ServerTool.execute(
               :act,
               %{"tab" => tab, "action" => %{"type" => "execute_javascript"}},
               context
             )

    refute_received {:browser_clicked, _, _}

    assert {:ok, close_args} = ServerTool.prepare(:close, %{tab: tab}, %{config: config})
    assert {:ok, %{closed: true}} = ServerTool.invoke(:close, close_args, tool_context)
    assert_receive {:browser_closed, "tool-tab"}
    # Synchronize the runtime after the protocol's release cast.
    :sys.get_state(browser_runtime)
    assert {:error, _} = SpectreLens.resolve_tab(browser_runtime, ref)
    assert {:error, _} = ServerTool.invoke(:close, close_args, tool_context)
    refute_received {:browser_closed, _}
  end
end
