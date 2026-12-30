defmodule Spectre.Lens.ServerTool do
  @moduledoc """
  Spectre 0.5 tool boundary for supervised Lens browser resources.

  Bound browser interactions through `:act`, `:open` and `:look` are governed.
  Navigation bindings require both open and look. Opening a tab is non-repeatable after an
  uncertain result; look is repeatable. Close explicitly releases a known tab.
  Hosts must also configure browser leases/cleanup for abandoned or uncertain
  opens. No live Tab or connection handle crosses the Server checkpoint.
  """

  alias Spectre.Lens.ActionProvider
  alias SpectreLens.{TabRef, View}

  @schema Module.concat(["Spectre", "Action", "Schema"])

  if Code.ensure_loaded?(Spectre.Server.GAM.EffectAdapter) do
    @behaviour Spectre.Server.GAM.EffectAdapter
  end

  @doc "Runs a registered browser action after admission, without retry."
  @spec execute_effect(:act | :open | :look, map(), map()) ::
          {:ok, term()} | {:error, :definitive_no_effect | :ambiguous, term()}
  def execute_effect(operation, args, context) when operation in [:act, :open, :look] do
    with {:ok, config} <- installation_config(context),
         {:ok, args} <- validate(operation, args, config) do
      case execute_validated(operation, args, context, config) do
        {:ok, receipt} -> {:ok, receipt}
        {:error, reason} -> {:error, :ambiguous, reason}
      end
    else
      {:error, reason} -> {:error, :definitive_no_effect, reason}
    end
  end

  def execute_effect(_, _, _), do: {:error, :definitive_no_effect, :invalid_lens_effect}

  @doc "Validates and normalizes the scoped tool arguments."
  @spec prepare(atom(), term(), map()) :: {:ok, map()} | {:error, term()}
  def prepare(operation, payload, %{config: config})
      when is_map(payload) and not is_struct(payload) do
    with {:ok, payload} <- string_keys(payload),
         {:ok, args} <- scoped_arguments(operation, payload) do
      if operation == :close, do: {:ok, args}, else: validate(operation, args, config)
    end
  end

  def prepare(_operation, _payload, _trusted), do: {:error, :invalid_lens_request}

  @doc "Runs cognitive browser operations using the already bound browser resource."
  @spec invoke(atom(), map(), map()) :: {:ok, term()} | {:error, term()}
  def invoke(operation, args, %{service_context: context, config: config} = binding)
      when operation in [:open, :look],
      do:
        invoke_provider(
          operation,
          args,
          Map.merge(context, Map.take(binding, [:installation])),
          config
        )

  def invoke(:close, %{"tab" => tab}, %{service_context: context} = binding) do
    with {:ok, runtime} <-
           Spectre.Lens.runtime(context.agent, context.options, binding[:installation]),
         {:ok, ref} <- TabRef.from_map(tab),
         {:ok, live_tab} <- SpectreLens.resolve_tab(runtime, ref),
         :ok <- SpectreLens.close_tab(live_tab) do
      {:ok, %{closed: true}}
    end
  end

  @doc "Called only inside an admitted host GAM executor; projects before Outcome attestation."
  @spec execute(:act | :open | :look, map(), map()) :: {:ok, term()} | {:error, term()}
  def execute(operation, args, context) when operation in [:act, :open, :look] do
    with {:ok, config} <- installation_config(context),
         {:ok, args} <- validate(operation, args, config),
         do: execute_validated(operation, args, context, config)
  end

  @doc "Projects browser results into portable data for Server callbacks."
  @spec project(atom(), term()) :: {:ok, term()} | {:error, term()}
  def project(:look, {:ok, %View{} = view}) do
    with {:ok, content} <- SpectreLens.agent_context(view) do
      projected =
        view
        |> Map.take([:url, :title, :markdown, :semantic_text, :links, :forms, :actions])
        |> Map.merge(%{trust: :untrusted, context: content})
        |> portable()

      {:ok, {:ok, projected}}
    end
  rescue
    ArgumentError -> {:error, :nonportable_lens_result}
  end

  def project(_operation, {:ok, value}) do
    {:ok, {:ok, portable(value)}}
  rescue
    ArgumentError -> {:error, :nonportable_lens_result}
  end

  def project(_operation, {:error, reason}), do: {:ok, {:error, reason}}
  def project(_operation, :ok), do: {:ok, :ok}
  def project(_operation, _result), do: {:error, :invalid_lens_result}

  defp execute_validated(operation, args, context, config) do
    raw = invoke_provider(operation, args, context, config)
    with {:ok, projected} <- project(operation, raw), do: projected
  end

  defp installation_config(%{installation: %{config: config}}), do: {:ok, config}
  defp installation_config(%{agent: agent}), do: Spectre.Lens.config(agent)

  defp scoped_arguments(:open, %{"url" => _url} = payload) when map_size(payload) == 1,
    do: {:ok, payload}

  defp scoped_arguments(:look, %{"target" => target} = payload)
       when map_size(payload) == 1 and is_map(target) and not is_struct(target) do
    case string_keys(target) do
      {:ok, %{"url" => _url} = target} when map_size(target) == 1 ->
        {:ok, target}

      {:ok, %{"tab" => _tab} = target} when map_size(target) == 1 ->
        normalize_tab_argument(target)

      _ ->
        {:error, :invalid_lens_request}
    end
  end

  defp scoped_arguments(:close, %{"tab" => _tab} = payload) when map_size(payload) == 1,
    do: normalize_tab_argument(payload)

  defp scoped_arguments(:act, %{"tab" => _tab, "action" => _action} = payload)
       when map_size(payload) == 2,
       do: normalize_tab_argument(payload)

  defp scoped_arguments(_operation, _payload), do: {:error, :invalid_lens_request}

  defp normalize_tab_argument(%{"tab" => tab} = args) do
    with {:ok, tab} <- tab_map(tab), do: {:ok, %{args | "tab" => tab}}
  end

  defp string_keys(map) do
    normalized =
      Map.new(map, fn
        {key, value} when is_atom(key) -> {Atom.to_string(key), value}
        pair -> pair
      end)

    if map_size(normalized) == map_size(map),
      do: {:ok, normalized},
      else: {:error, :invalid_lens_request}
  end

  defp invoke_provider(operation, args, context, config) do
    ActionProvider.execute(
      %{name: operation, via: :lens, args: args},
      %{agent: context.agent, opts: context.options, installation: context[:installation]},
      config: config
    )
  end

  defp validate(operation, args, config) do
    spec = Enum.find(ActionProvider.actions(config: config), &(&1.name == operation))
    validate_arguments(@schema, spec.schema, args)
  end

  defp validate_arguments(validator, schema, args) do
    case validator.validate(schema, args) do
      :ok -> {:ok, args}
      {:error, reason} -> {:error, {:invalid_lens_arguments, reason}}
    end
  end

  defp tab_map(%TabRef{} = ref), do: TabRef.to_map(ref)

  defp tab_map(map) when is_map(map) and not is_struct(map) do
    with {:ok, ref} <- TabRef.from_map(map), do: TabRef.to_map(ref)
  end

  defp tab_map(_), do: {:error, :lens_tab_reference_required}

  defp portable(%SpectreLens.ActionRef{} = ref), do: ref |> Map.from_struct() |> portable()
  defp portable(%_{}), do: raise(ArgumentError, "unsupported browser record")

  defp portable(value) when is_map(value),
    do: Map.new(value, fn {key, item} -> {portable(key), portable(item)} end)

  defp portable(value) when is_list(value), do: Enum.map(value, &portable/1)

  defp portable(value) when is_tuple(value),
    do: value |> Tuple.to_list() |> Enum.map(&portable/1) |> List.to_tuple()

  defp portable(value) when is_atom(value) or is_binary(value) or is_number(value), do: value
  defp portable(_), do: raise(ArgumentError, "nonportable browser value")
end
