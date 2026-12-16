defmodule Aveline.GuardsTest do
  @moduledoc """
  The tree's standing rules (AGENTS.md, "Rules that bite"), checked:

    * no LiveView anywhere: not in mix.lock, not in lib/;
    * no Gleam: not one `.gleam` file, no gleam.toml;
    * a module marked pure (its moduledoc opens "Pure: data in, data
      out.") reaches for no IO and no hidden input: no `Repo`, `Req`,
      `Ecto.Query`, `System`, `DateTime.utc_now`, `Application` env,
      randomness or the process dictionary. Every `*rules.ex` is marked; none calls a store or a process module, by any name.
  """
  use ExUnit.Case, async: true

  @marker "Pure: data in, data out."

  test "no LiveView in the lock file or the code" do
    refute File.read!("mix.lock") =~ "phoenix_live_view"
    refute File.read!("mix.lock") =~ "lazy_html"

    for file <- Path.wildcard("lib/**/*.{ex,exs}") do
      refute File.read!(file) =~ ~r/Phoenix\.LiveView|Phoenix\.Component|LiveSocket/, file
    end
  end

  test "no Gleam file exists" do
    files =
      Path.wildcard("**/*.gleam", match_dot: false)
      |> Enum.reject(&String.starts_with?(&1, ["deps/", "_build/", "node_modules/", "assets/node_modules/"]))

    assert files == []
    refute File.exists?("gleam.toml")
    refute File.exists?("manifest.toml")
  end

  test "every rules module is marked pure" do
    for file <- Path.wildcard("lib/**/*rules.ex") do
      assert File.read!(file) =~ @marker, "#{file} is a rules module and must say it is pure"
    end
  end

  test "a module marked pure reaches for no IO and no hidden input" do
    pure = for file <- Path.wildcard("lib/**/*.ex"), File.read!(file) =~ @marker, do: file
    assert length(pure) >= 8, "fewer pure modules than expected: #{inspect(pure)}"

    for file <- pure do
      offences = file |> File.read!() |> Code.string_to_quoted!() |> offences()
      assert offences == [], "#{file} is marked pure but uses #{Enum.join(Enum.uniq(offences), ", ")}"
    end
  end

  @forbidden_aliases [
    [:Repo],
    [:Aveline, :Repo],
    [:Req],
    [:Ecto, :Query],
    [:Ecto, :Adapters, :SQL],
    [:System],
    [:Application],
    [:Process],
    [:Logger],
    [:File],
    [:GenServer],
    [:Swoosh, :Mailer]
  ]

  @forbidden_calls [
    {[:DateTime], :utc_now},
    {[:NaiveDateTime], :utc_now},
    {[:Date], :utc_today},
    {[:Ecto, :UUID], :generate}
  ]

  @forbidden_erlang [:rand, :crypto, :os, :ets, :persistent_term, :erlang]

  # The calls of a forbidden Erlang module that are pure functions of their
  # arguments: a digest and an HMAC (the SigV4 signer,
  # `Aveline.Files.SigV4`; a copy's checksum). Never its randomness.
  @pure_erlang_calls [{:crypto, :hash}, {:crypto, :mac}]

  # The stores and processes: a pure module never calls one, by any name
  # (a full alias, a multi-alias `{Users}`, or an `alias ..., as:`), and
  # nothing under a `Store` (the chat's `Store.Threads`, `Store.Cards`, ...).
  @impure_last_segments [
    :Repo,
    :Users,
    :Sessions,
    :LoginTokens,
    :CodeStrikes,
    :Store,
    :Limiter,
    :Mailer,
    :Endpoint,
    :Tags,
    :Views,
    :Search,
    :Links,
    :Members,
    :Broadcasts,
    :Presence,
    :UploadSlots,
    :SearchSlots,
    :Slots,
    :Builders
  ]

  defp offences(ast) do
    {_ast, found} =
      Macro.prewalk(ast, [], fn
        {{:., _, [{:__aliases__, _, mod}, fun]}, _, _} = node, acc ->
          if {mod, fun} in @forbidden_calls, do: {node, ["#{Enum.join(mod, ".")}.#{fun}" | acc]}, else: {node, acc}

        {:__aliases__, _, mod} = node, acc ->
          if mod in @forbidden_aliases or List.last(mod) in @impure_last_segments or :Store in mod,
            do: {node, [Enum.join(mod, ".") | acc]},
            else: {node, acc}

        {:alias, _, [erlang_mod | _]} = node, acc when is_atom(erlang_mod) ->
          if erlang_mod in @forbidden_erlang, do: {node, ["alias :#{erlang_mod}" | acc]}, else: {node, acc}

        {{:., _, [erlang_mod, fun]}, _, _} = node, acc when is_atom(erlang_mod) ->
          if erlang_mod in @forbidden_erlang and {erlang_mod, fun} not in @pure_erlang_calls,
            do: {node, [":#{erlang_mod}" | acc]},
            else: {node, acc}

        {:import, _, [{:__aliases__, _, [:Ecto, :Query]} | _]} = node, acc ->
          {node, ["import Ecto.Query" | acc]}

        node, acc ->
          {node, acc}
      end)

    found
  end

  test "the guard sees what it guards" do
    bad = """
    defmodule Bad do
      @moduledoc "#{@marker}"
      import Ecto.Query
      def a, do: Aveline.Repo.all(x)
      def b, do: DateTime.utc_now()
      def c, do: :rand.uniform(3)
      def d, do: System.get_env("X")
      def e, do: Application.get_env(:a, :b)
      def f, do: :crypto.strong_rand_bytes(16)
    end
    """

    aliased = """
    defmodule AlsoBad do
      @moduledoc "#{@marker}"
      alias Aveline.Accounts.Users, as: People
      alias Aveline.Workspaces.{Store}
      alias Aveline.SignIn.LoginTokens
      alias :crypto, as: C
      def a, do: People.get("x")
      def b, do: Store.lookup("x", nil)
      def c, do: C.strong_rand_bytes(4)
      def d, do: Aveline.Accounts.Sessions.lookup("x")
      def e, do: Aveline.Chat.Store.Threads.thread(nil, 1)
      def f, do: Store.Cards.spend(nil, 1)
      def g, do: Aveline.Chat.Store.Broadcasts.announce(nil, :inbox)
    end
    """

    found_aliased = aliased |> Code.string_to_quoted!() |> offences() |> Enum.uniq()
    assert "Aveline.Accounts.Users" in found_aliased
    assert "Store" in found_aliased
    assert "Aveline.SignIn.LoginTokens" in found_aliased
    assert "alias :crypto" in found_aliased
    assert "Aveline.Accounts.Sessions" in found_aliased
    assert "Aveline.Chat.Store.Threads" in found_aliased
    assert "Store.Cards" in found_aliased
    assert "Aveline.Chat.Store.Broadcasts" in found_aliased

    clean = """
    defmodule Fine do
      @moduledoc "#{@marker}"
      alias Aveline.SignIn.{Pending, SignupMode}
      def a(p), do: {Pending, SignupMode.may_create?(p, true)}
      def b(x), do: {:crypto.hash(:sha256, x), :crypto.mac(:hmac, :sha256, "k", x)}
    end
    """

    assert clean |> Code.string_to_quoted!() |> offences() == []

    found = bad |> Code.string_to_quoted!() |> offences() |> Enum.uniq() |> Enum.sort()
    assert "Aveline.Repo" in found
    assert "DateTime.utc_now" in found
    assert ":rand" in found
    assert "System" in found
    assert "Application" in found
    assert ":crypto" in found
    assert "import Ecto.Query" in found
  end

  test "every public function has a @spec (callbacks marked @impl excepted)" do
    for file <- Path.wildcard("lib/**/*.ex") do
      assert missing_specs(file) == [], "#{file}: public functions without a @spec: #{inspect(missing_specs(file))}"
    end
  end

  test "every struct says which keys it must have" do
    for file <- Path.wildcard("lib/**/*.ex"), source = File.read!(file), source =~ ~r/^\s*defstruct /m do
      assert source =~ "@enforce_keys", "#{file} defines a struct with no @enforce_keys"
    end
  end

  defp missing_specs(file) do
    {_ast, acc} =
      file
      |> File.read!()
      |> Code.string_to_quoted!()
      |> Macro.prewalk(%{specs: MapSet.new(), defs: [], impl: MapSet.new(), next_impl: false}, &spec_walk/2)

    acc.defs
    |> Enum.uniq()
    |> Enum.reject(fn {name, arity} = def ->
      MapSet.member?(acc.specs, def) or MapSet.member?(acc.impl, {name, arity})
    end)
  end

  defp spec_walk({:@, _, [{:spec, _, [{:when, _, [{:"::", _, [head | _]} | _]}]}]} = node, acc),
    do: {node, %{acc | specs: MapSet.put(acc.specs, name_arity(head))}}

  defp spec_walk({:@, _, [{:spec, _, [{:"::", _, [head | _]}]}]} = node, acc),
    do: {node, %{acc | specs: MapSet.put(acc.specs, name_arity(head))}}

  defp spec_walk({:@, _, [{:impl, _, _}]} = node, acc), do: {node, %{acc | next_impl: true}}

  defp spec_walk({:def, _, [{:when, _, [head | _]} | _]} = node, acc), do: {node, record_def(acc, name_arity(head))}
  defp spec_walk({:def, _, [head | _]} = node, acc), do: {node, record_def(acc, name_arity(head))}
  defp spec_walk(node, acc), do: {node, acc}

  defp name_arity({name, _, args}) when is_list(args), do: {name, length(args)}
  defp name_arity({name, _, _}), do: {name, 0}

  defp record_def(%{next_impl: true} = acc, def), do: %{acc | impl: MapSet.put(acc.impl, def), next_impl: false}
  defp record_def(acc, def), do: %{acc | defs: [def | acc.defs]}
end
