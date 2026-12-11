defmodule Aveline.Release do
  @moduledoc """
  Operator tasks for a release, run without Mix:

      bin/aveline eval 'Aveline.Release.migrate()'
      bin/aveline rpc  'Aveline.Release.sign_in_link("you@example.com")'
      bin/aveline rpc  'Aveline.Release.sign_in_link("you@example.com", create: true)'

  `sign_in_link/2` is how anyone signs in on an instance with no mail
  configured (docs/identity.md, "No mail"): it prints a one-time link,
  good for fifteen minutes, which signs in whichever browser opens it and
  presses Log in. It makes the account only if SIGNUP allows, or with
  `create: true`.
  """
  @app :aveline

  @spec migrate() :: [term()]
  def migrate do
    Application.load(@app)

    for repo <- Application.fetch_env!(@app, :ecto_repos) do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  @spec rollback(module(), integer()) :: term()
  def rollback(repo, version) do
    Application.load(@app)
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  @doc "Print a one-time sign-in link for `email` (the app must be running: use `rpc`)."
  @spec sign_in_link(String.t(), keyword()) :: :ok | {:error, atom()}
  def sign_in_link(email, opts \\ []) do
    context = Aveline.Settings.operator_context(DateTime.utc_now())

    case Aveline.SignIn.operator_link(email, Keyword.get(opts, :create, false), context) do
      {:ok, link} ->
        IO.puts("One-time sign-in link for #{email} (15 minutes, single use):\n\n  #{link}\n")
        :ok

      {:error, :not_an_address} ->
        IO.puts("That doesn't look like an email address.")
        {:error, :not_an_address}

      {:error, :signup_closed} ->
        IO.puts("No account has that address and SIGNUP does not allow new ones. Pass create: true to make it.")
        {:error, :signup_closed}
    end
  end

  @doc """
  Mint (or rotate) a workspace's deployer key and print it once (the app
  must be running: use `rpc`). The old key stops at once. The key is
  recorded as an operator's (`minted_by` null). docs/agents.md.
  """
  @spec mint_deployer(String.t()) :: :ok | {:error, :no_such_workspace}
  def mint_deployer(slug) when is_binary(slug) do
    case Aveline.Agents.scope_of(slug) do
      nil ->
        IO.puts("No workspace has the address #{slug}.")
        {:error, :no_such_workspace}

      scope ->
        {:ok, %{key: key, revoked: revoked}} = Aveline.Agents.mint_deployer(scope, nil, DateTime.utc_now())
        if revoked, do: IO.puts("The old deployer key is revoked.")
        IO.puts("The deployer key for #{slug}, shown this once:\n\n  #{key}\n")
        :ok
    end
  end
end
