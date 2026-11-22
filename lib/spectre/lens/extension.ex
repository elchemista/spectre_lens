defmodule Spectre.Lens.Extension do
  @moduledoc false

  @spec id() :: :lens
  def id, do: :lens

  @spec api_version() :: 1
  def api_version, do: 1

  @spec compile(module(), keyword()) :: {:ok, map()} | {:error, term()}
  def compile(_owner, opts), do: config(Keyword.get(opts, :stack_config))

  defp config(config) when is_map(config), do: {:ok, config}
  defp config(invalid), do: {:error, {:invalid_lens_stack_config, invalid}}

  @spec agent_config(map()) :: keyword()
  def agent_config(config) when is_map(config), do: [lens: config]
end
