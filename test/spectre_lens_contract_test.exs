defmodule SpectreLens.ContractTest.InvalidPolicy do
  @moduledoc false

  def loaded?, do: true
end

defmodule SpectreLens.ContractTest do
  use ExUnit.Case, async: true

  alias Spectre.Action
  alias Spectre.Context
  alias Spectre.Effect
  alias Spectre.Lens.ActionProvider
  alias Spectre.State
  alias Spectre.State.Codec
  alias SpectreLens.StackContractAgent
  alias SpectreLens.Tab
  alias SpectreLens.TabRef
  alias SpectreLens.URLPolicy

  defmodule Server do
    use Spectre.Server
  end

  defmodule Agent do
    use Spectre.Agent, stack: SpectreLens.StackContractStack, server: Server
  end

  test "TabRef is portable while the process-local Tab is rejected by the state codec" do
    tab = %Tab{
      conn: self(),
      runtime: self(),
      request_guard: self(),
      instance_id: 1,
      target_id: "target-1",
      session_id: "session-1"
    }

    assert {:ok, %TabRef{} = ref} = TabRef.new(tab)
    assert TabRef.matches?(ref, tab)

    portable_effect =
      %{name: :open, args: %{url: "https://example.com"}, payload: %{via: :lens}}
      |> Effect.stage_action(StackContractAgent, :agent)
      |> Effect.complete(ref)

    state = %State{planned_effects: [portable_effect]}

    assert {:ok, encoded_state} = Codec.encode(state)
    assert {:ok, restored_state} = Codec.decode(encoded_state)
    assert [%Effect{result: ^ref}] = restored_state.planned_effects

    local_effect = Effect.complete(portable_effect, tab)

    assert {:error, {:unsupported_state_value, :pid}} =
             Codec.encode(%{state | planned_effects: [local_effect]})
  end

  test "a declared but unavailable or invalid Lens policy fails closed before runtime access" do
    policy = SpectreLens.ContractTest.MissingPolicy

    action =
      Action.new(:look,
        via: :lens,
        args: %{url: "https://example.com"}
      )

    context = %Context{agent: StackContractAgent, opts: []}
    config = %{options: [], backend: nil, policy: %{module: policy, options: []}}

    assert {:error, {:lens_policy_unavailable, ^policy}} =
             ActionProvider.execute(action, context, config: config)

    invalid_policy = SpectreLens.ContractTest.InvalidPolicy
    invalid_config = put_in(config, [:policy, :module], invalid_policy)

    assert {:error, {:invalid_lens_policy, ^invalid_policy, :authorize}} =
             ActionProvider.execute(action, context, config: invalid_config)
  end

  test "the built-in URL policy satisfies the Stack authorization contract" do
    action =
      Action.new(:open,
        via: :lens,
        args: %{url: "file:///etc/passwd"}
      )

    context = %Context{agent: StackContractAgent, opts: []}
    config = %{options: [], backend: nil, policy: %{module: URLPolicy, options: []}}

    assert {:error, {:unsupported_url_scheme, "file"}} =
             ActionProvider.execute(action, context, config: config)
  end

  test "an AgentServer can answer successive requests without opening a browser" do
    server = start_supervised!({Spectre.Server, agent: Agent, consumer: self()})

    for input <- ["first passive message", "second passive message"] do
      assert {:ok, interaction} = Spectre.Server.input(server, input)
      assert_receive {Spectre.Server, ^server, {:response, ^interaction, _, _}}, 1_000
    end
  end
end
