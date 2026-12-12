defmodule Aveline.Release do
  @moduledoc """
  An instance's operator tasks (docs/deploy.md, "Operator tasks"), run in
  the live release with `rpc` (they need the running app), each with a mix
  twin for a checkout:

      bin/aveline rpc 'Aveline.Release.doctor()'
      bin/aveline rpc 'Aveline.Release.sign_in_link("you@example.com", create: true, write: true)'
      bin/aveline rpc 'Aveline.Release.create_workspace("acme", "Acme", "you", write: true)'
      bin/aveline rpc 'Aveline.Release.mint_deployer("acme", write: true)'
      bin/aveline rpc 'Aveline.Release.grant("acme", "them", "owner", write: true)'
      bin/aveline rpc 'Aveline.Release.revoke("acme", "them", write: true)'
      bin/aveline eval 'Aveline.Release.migrate()'     # what deploys run (bin/migrate)

  **Every task but `migrate/0` and `doctor/0` is a dry run** unless given
  `write: true`: it prints what it would do and writes nothing. Each
  prints what it did; none prints a secret but the one it exists to show
  (a sign-in link, a deployer key), once.
  """
  @app :aveline

  alias Aveline.Accounts.Users
  alias Aveline.Workspaces.{Members, NewWorkspace, Rules}

  @doc "Run every pending migration (the deploy's release command, bin/migrate). Writes."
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

  @doc """
  What is wrong with this instance, one line each (writes nothing): the
  degraded modes its settings put it in (`Aveline.BootConfig.warnings/1`),
  whether the database answers, migrations not yet run, and whether the
  encryption key is usable. `:ok` with nothing to say, else the lines.
  """
  @spec doctor() :: :ok | {:problems, [String.t()]}
  def doctor do
    problems =
      Aveline.BootConfig.warnings(System.get_env()) ++
        database_problems() ++
        if(Aveline.Vault.usable?(), do: [], else: ["the encryption key is not usable: connections are unavailable"])

    case problems do
      [] ->
        say("doctor: nothing to report")
        :ok

      problems ->
        Enum.each(problems, &say("doctor: " <> &1))
        {:problems, problems}
    end
  end

  defp database_problems do
    for {:down, version, name} <- Ecto.Migrator.migrations(Aveline.Repo),
        do: "migration #{version} #{name} has not run"
  rescue
    _ -> ["the database does not answer (DATABASE_URL)"]
  end

  @doc """
  A one-time sign-in link for `email` (fifteen minutes, single use): how
  anyone signs in on an instance with no mail, and how a closed instance's
  first account is made (`create: true`). A dry run says whether the link
  would sign in an account or make one, and prints none.
  """
  @spec sign_in_link(String.t(), keyword()) :: :ok | {:error, atom()}
  def sign_in_link(email, opts \\ []) do
    context = Aveline.Settings.operator_context(DateTime.utc_now())
    create? = Keyword.get(opts, :create, false)

    result =
      if write?(opts),
        do: Aveline.SignIn.operator_link(email, create?, context),
        else: Aveline.SignIn.operator_plan(email, create?, context)

    case result do
      {:ok, :existing} ->
        dry("a one-time sign-in link for #{email} (its account exists)")

      {:ok, :create} ->
        dry("a one-time sign-in link for #{email}, which makes its account")

      {:ok, link} ->
        say("One-time sign-in link for #{email} (15 minutes, single use):\n\n  #{link}\n")

      {:error, :not_an_address} ->
        refused(:not_an_address, "That doesn't look like an email address.")

      {:error, :signup_closed} ->
        refused(:signup_closed, "No account has that address and SIGNUP does not allow new ones. Pass create: true.")
    end
  end

  @doc """
  Make a workspace at `slug` named `name`, its owner the account
  `owner_username` (bootstrap; the page does the same).
  """
  @spec create_workspace(String.t(), String.t(), String.t(), keyword()) :: :ok | {:error, atom()}
  def create_workspace(slug, name, owner_username, opts \\ []) do
    with {:ok, owner} <- account(owner_username),
         {:ok, %NewWorkspace{} = new} <- parsed(Rules.parse_new(%{"name" => name, "slug" => slug})) do
      cond do
        Aveline.Agents.scope_of(new.slug) -> refused(:slug_taken, "A workspace has the address #{new.slug} already.")
        not write?(opts) -> dry("the workspace #{new.slug} (\"#{new.name}\"), owned by #{owner.username}")
        true -> created(Aveline.Workspaces.Store.create(new, owner.id, DateTime.utc_now()), owner)
      end
    end
  end

  defp created({:ok, place}, owner),
    do: say("Made the workspace #{place.slug} (\"#{place.name}\"), owned by #{owner.username}.")

  defp created({:error, :slug_taken}, _owner), do: refused(:slug_taken, "That address was taken just now.")
  defp created({:error, :workspace_cap}, _owner), do: refused(:workspace_cap, "That account has made 20 workspaces.")

  @doc """
  Mint (or rotate) a workspace's deployer key and print it once. The old
  key stops at once; the key is recorded as an operator's (`minted_by`
  null). docs/agents.md.
  """
  @spec mint_deployer(String.t(), keyword()) :: :ok | {:error, :no_such_workspace}
  def mint_deployer(slug, opts \\ []) when is_binary(slug) do
    with {:ok, scope} <- workspace(slug) do
      if write?(opts) do
        {:ok, %{key: key, revoked: revoked}} = Aveline.Agents.mint_deployer(scope, nil, DateTime.utc_now())
        if revoked, do: say("The old deployer key is revoked.")
        say("The deployer key for #{slug}, shown this once:\n\n  #{key}\n")
      else
        dry("a new deployer key for #{slug} (any old one stops)")
      end
    end
  end

  @doc "Give `username` the role `role` (`owner` or `member`) in the workspace at `slug`."
  @spec grant(String.t(), String.t(), String.t(), keyword()) :: :ok | {:error, atom()}
  def grant(slug, username, role, opts \\ []) do
    case Aveline.Workspaces.MemberRules.parse_role(role) do
      {:ok, role} -> set_role(slug, username, role, opts)
      {:error, :bad_role} -> refused(:bad_role, "The role is owner or member.")
    end
  end

  @doc "Take `username`'s role in the workspace at `slug` away (never the last owner's)."
  @spec revoke(String.t(), String.t(), keyword()) :: :ok | {:error, atom()}
  def revoke(slug, username, opts \\ []), do: set_role(slug, username, nil, opts)

  defp set_role(slug, username, to, opts) do
    with {:ok, user} <- account(username),
         {:ok, scope} <- workspace(slug) do
      case Members.operator_set(scope, user.id, to, write?(opts), DateTime.utc_now()) do
        {:ok, %{effect: effect, from: from, to: after_role}} ->
          line = "#{user.username} in #{slug}: #{role_word(from)} -> #{role_word(after_role)} (#{effect})"

          if write?(opts) do
            if effect != :unchanged, do: Aveline.Workspaces.Live.tell_role_changed(scope.workspace_id, user.id)
            say("Done: " <> line)
          else
            dry(line)
          end

        {:error, :last_owner} ->
          refused(:last_owner, "#{user.username} is #{slug}'s last owner: make someone else an owner first.")

        {:error, :no_such_member} ->
          refused(:no_such_member, "#{user.username} holds no role in #{slug}.")
      end
    end
  end

  defp role_word(nil), do: "no role"
  defp role_word(role), do: Atom.to_string(role)

  # ---------- Plumbing ----------

  defp write?(opts), do: Keyword.get(opts, :write, false) == true

  defp account(username) do
    case Users.by_username(username) do
      nil -> refused(:no_such_account, "No account is called #{username}.")
      user -> {:ok, user}
    end
  end

  defp workspace(slug) do
    case Aveline.Agents.scope_of(slug) do
      nil -> refused(:no_such_workspace, "No workspace has the address #{slug}.")
      scope -> {:ok, scope}
    end
  end

  defp parsed({:ok, new}), do: {:ok, new}
  defp parsed({:error, reason}), do: refused(reason, "That name or address will not do (#{reason}).")

  defp dry(what), do: say("dry run: would make #{what}; pass write: true (--write) to do it")

  defp say(line) do
    IO.puts(line)
    :ok
  end

  defp refused(reason, line) do
    IO.puts(line)
    {:error, reason}
  end
end
