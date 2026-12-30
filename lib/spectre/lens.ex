defmodule Spectre.Lens do
  @moduledoc """
  Stack integration for browser perception in Spectre 0.5.

  Install Lens in a Stack and use scoped Server tools through `call_tool/4`.

      install Spectre.Lens, bind: [act: :browser_action] do
        backend MyApp.BrowserBackend, instances: 2
      end

  Start a named `Spectre.Stack.Runtime` for browser resources and pass its
  name through the Server's `stack_runtime` option. Open, look, and close
  complete asynchronously through `handle_result/3` with portable values;
  page content is untrusted evidence. Open and close are not blindly retried
  after an uncertain result. Hosts must enforce tab ownership and cleanup.

  Binding `:act` names the host operation to propose. Spectre calls the
  registered Lens adapter after GAM admits the operation. The host configures
  network and disclosure restrictions for the browser runtime.

  This facade compiles without Spectre; the direct `SpectreLens` browser API
  remains available for standalone applications. See the README, migration
  guide, and [Governed Act Model](https://spectre.guide/en/governed-act-model).
  """

  @version "0.2.3"
  @max_tool_bytes 1_048_576
  @spectre_definition Module.concat(["Spectre", "Definition"])
  @spectre_extension Module.concat(["Spectre", "Extension"])
  @spectre_integration Module.concat(["Spectre", "Integration"])
  @spectre_stack Module.concat(["Spectre", "Stack"])
  @spectre_stack_dsl Module.concat(["Spectre", "Stack", "DSL"])
  @spectre_stack_runtime Module.concat(["Spectre", "Stack", "Runtime"])

  @type component_config :: %{
          required(:module) => module(),
          required(:options) => keyword()
        }

  @type config :: %{
          required(:options) => keyword(),
          required(:backend) => component_config() | nil,
          required(:policy) => component_config() | nil
        }

  @doc false
  @spec manifest() :: keyword()
  def manifest do
    [
      id: :lens,
      module: __MODULE__,
      version: @version,
      contract: 1,
      spectre: "~> 0.5.0",
      provides: [{:service, :lens}],
      resources: [{:lens, :runtime}],
      agent_extensions: [Spectre.Lens.Extension],
      dsl: __MODULE__,
      metadata: %{role: :perception}
    ]
  end

  @doc false
  @spec compile(keyword(), Macro.t() | nil, Macro.Env.t()) :: {:ok, config()}
  def compile(opts, block, caller) do
    with :ok <- ensure_exported(@spectre_stack_dsl, :compile!, 3) do
      config =
        invoke(@spectre_stack_dsl, :compile!, block, caller,
          backend: [1, 2],
          policy: [1, 2]
        )
        |> Enum.reduce(%{backend: nil, policy: nil}, &put_component!/2)
        |> Map.put(:options, opts)

      {:ok, config}
    end
  end

  @doc false
  @spec child_specs(map(), keyword()) :: [{tuple(), Supervisor.child_spec()}]
  def child_specs(installation, runtime_opts) do
    config = installation.config

    backend_opts =
      case config.backend do
        %{module: module, options: options} -> Keyword.put(options, :backend, module)
        nil -> []
      end

    opts =
      backend_opts
      |> Keyword.merge(config.options)
      |> Keyword.merge(runtime_opts)

    child_spec =
      Supervisor.child_spec(
        {SpectreLens.Runtime, opts},
        id: {:spectre_lens_runtime, installation.id}
      )

    [{{:lens, :runtime}, child_spec}]
  end

  @doc "Declares scoped browser operations for the Spectre 0.5 Stack."
  @spec integration(config()) :: struct() | {:error, :spectre_not_available}
  def integration(config), do: build_integration(config, @spectre_integration)

  defp build_integration(config, builder) do
    with :ok <- ensure_exported(builder, :new, 0) do
      Enum.reduce(operations(config), builder.new(), &register_tool(&1, &2, builder))
    end
  end

  defp register_tool({name, operation}, integration, builder) do
    options =
      case operation do
        %{path: :governed, operation: host} -> [governed: host]
        %{path: :cognitive, retry: retry} -> [retry: retry]
      end

    builder.tool(
      integration,
      name,
      Spectre.Lens.ServerTool,
      [max_bytes: @max_tool_bytes] ++ tool_schema(name) ++ options
    )
  end

  defp tool_schema(:open), do: [args: [url: :string], description: "Open a browser tab"]

  defp tool_schema(:look) do
    [args: [target: :object], description: "Read a page by specifying one URL or tab"]
  end

  defp tool_schema(:close), do: [args: [tab: :object], description: "Close a browser tab"]

  defp tool_schema(:act),
    do: [args: [tab: :object, action: :object], description: "Perform a bound browser action"]

  defp operations(config) do
    bindings = config |> Map.get(:options, []) |> Keyword.get(:bind, [])

    unless Keyword.keyword?(bindings) and Keyword.keys(bindings) -- [:open, :look, :act] == [] and
             length(bindings) == length(Enum.uniq(Keyword.keys(bindings))) and
             Enum.all?(bindings, fn {_, op} -> is_atom(op) and not is_nil(op) end) and
             length(Keyword.values(bindings)) == length(Enum.uniq(Keyword.values(bindings))),
           do:
             raise(
               ArgumentError,
               "Lens bind accepts distinct open:, look: and act: host operations"
             )

    if Keyword.has_key?(bindings, :open) != Keyword.has_key?(bindings, :look),
      do: raise(ArgumentError, "Lens navigation requires both open: and look: bindings")

    operations = %{
      open: %{path: :cognitive, retry: :never},
      look: %{path: :cognitive, retry: :safe},
      close: %{path: :cognitive, retry: :never}
    }

    Enum.reduce(bindings, operations, fn {name, operation}, acc ->
      Map.put(acc, name, %{path: :governed, operation: operation})
    end)
  end

  @doc "Registers bound browser actions for managed GAM execution."
  @spec effects(map()) :: map()
  def effects(config) do
    config
    |> operations()
    |> Enum.reduce(%{}, fn
      {name, %{path: :governed, operation: operation}}, effects ->
        Map.put(effects, operation, %{
          contract: 1,
          adapter: Spectre.Lens.ServerTool,
          operation: name,
          side_effect: :non_idempotent,
          material: :arguments,
          partition: [],
          schema_hash: nil,
          config: %{}
        })

      _, effects ->
        effects
    end)
  end

  @doc """
  Returns the immutable Lens installation bound to an Agent.
  """
  @spec config(module()) :: {:ok, config()} | {:error, term()}
  def config(agent) when is_atom(agent) do
    with :ok <- ensure_exported(@spectre_extension, :fetch, 2),
         {:ok, mount} <- invoke(@spectre_extension, :fetch, agent, :lens),
         config when is_map(config) <- Map.get(mount, :compiled) do
      {:ok, config}
    else
      {:error, _reason} = error -> error
      _other -> {:error, :invalid_lens_configuration}
    end
  end

  @doc """
  Resolves the caller-owned Lens runtime from execution options.

  Pass `lens_runtime:` directly, or pass the running `Spectre.Stack.Runtime`
  supervisor as `stack_runtime:`.
  """
  @spec runtime(module(), keyword()) :: {:ok, pid() | SpectreLens.Runtime.t()} | {:error, term()}
  def runtime(agent, opts \\ []) when is_atom(agent) and is_list(opts),
    do: runtime(agent, opts, nil)

  @doc false
  @spec runtime(module(), keyword(), term()) ::
          {:ok, pid() | SpectreLens.Runtime.t()} | {:error, term()}
  def runtime(agent, opts, installation) when is_atom(agent) and is_list(opts) do
    case Keyword.get(opts, :lens_runtime) do
      %SpectreLens.Runtime{} = runtime ->
        {:ok, runtime}

      runtime when is_pid(runtime) ->
        {:ok, runtime}

      nil ->
        resolve_stack_runtime(agent, Keyword.get(opts, :stack_runtime), installation)

      invalid ->
        {:error, {:invalid_lens_runtime, invalid}}
    end
  end

  @spec resolve_stack_runtime(module(), term(), term()) :: {:ok, pid()} | {:error, term()}
  defp resolve_stack_runtime(_agent, nil, _installation), do: {:error, :lens_runtime_required}

  defp resolve_stack_runtime(agent, supervisor, installation) do
    with :ok <- ensure_exported(@spectre_definition, :fetch!, 1),
         :ok <- ensure_exported(@spectre_stack, :resolve, 3),
         :ok <- ensure_exported(@spectre_stack_runtime, :resolve, 2),
         %{stack: stack} when is_atom(stack) and not is_nil(stack) <-
           invoke(@spectre_definition, :fetch!, agent),
         {:ok, ref} <- invoke(@spectre_stack, :resolve, stack, :resource, {:lens, :runtime}),
         :ok <- verify_resource_owner(ref, installation),
         {:ok, pid} <- invoke(@spectre_stack_runtime, :resolve, supervisor, ref) do
      {:ok, pid}
    else
      %{stack: nil} -> {:error, :lens_stack_required}
      {:error, _reason} = error -> error
      _other -> {:error, :invalid_lens_stack_binding}
    end
  end

  defp verify_resource_owner(_ref, nil), do: :ok
  defp verify_resource_owner(%{installation: id}, %{id: id}), do: :ok
  defp verify_resource_owner(_ref, _installation), do: {:error, :invalid_lens_stack_binding}

  @spec ensure_exported(module(), atom(), non_neg_integer()) ::
          :ok | {:error, :spectre_not_available}
  defp ensure_exported(module, function, arity) do
    if Code.ensure_loaded?(module) and function_exported?(module, function, arity),
      do: :ok,
      else: {:error, :spectre_not_available}
  end

  @spec invoke(module(), atom(), term()) :: term()
  defp invoke(module, function, argument) do
    fun = Function.capture(module, function, 1)
    fun.(argument)
  end

  @spec invoke(module(), atom(), term(), term()) :: term()
  defp invoke(module, function, argument1, argument2) do
    fun = Function.capture(module, function, 2)
    fun.(argument1, argument2)
  end

  @spec invoke(module(), atom(), term(), term(), term()) :: term()
  defp invoke(module, function, argument1, argument2, argument3) do
    fun = Function.capture(module, function, 3)
    fun.(argument1, argument2, argument3)
  end

  @spec put_component!({:backend | :policy, [term()]}, map()) :: map()
  defp put_component!({kind, arguments}, config) do
    case Map.fetch!(config, kind) do
      nil -> Map.put(config, kind, component_config!(kind, arguments))
      _configured -> raise ArgumentError, "Spectre.Lens #{kind} may only be declared once"
    end
  end

  @spec component_config!(:backend | :policy, [term()]) :: component_config()
  defp component_config!(kind, [module]), do: component_config!(kind, module, [])

  defp component_config!(kind, [module, options]),
    do: component_config!(kind, module, options)

  @spec component_config!(:backend | :policy, term(), term()) :: component_config()
  defp component_config!(kind, module, options)
       when is_atom(module) and not is_nil(module) and is_list(options) do
    if Keyword.keyword?(options) do
      %{module: module, options: options}
    else
      raise ArgumentError,
            "Spectre.Lens #{kind} options must be a keyword list, got: #{inspect(options)}"
    end
  end

  defp component_config!(kind, module, options) do
    raise ArgumentError,
          "Spectre.Lens #{kind} must be a module with keyword options, got: " <>
            "#{inspect(module)}, #{inspect(options)}"
  end
end
