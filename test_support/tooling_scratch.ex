defmodule Aveline.ToolingScratch do
  @moduledoc """
  A scratch world for testing the shell scripts (bin/merge, bin/gate,
  bin/deploy, bin/smokes-for) without GitHub, Fly or the real repo: a
  directory holding a bare `origin.git` with the trunk on it, a clone
  `checkout` carrying copies of the real scripts and a fake `bin/check`, and
  `fakebin` with a fake `fly`, `gh` and `curl` first on PATH. Everything the
  fakes and the fake check are asked goes, one line each, into `calls`.

  The scripts make their worktrees (aveline-gate, aveline-gate-merge,
  aveline-deploy) beside `checkout`, so inside the scratch directory, and
  their state in its `.git/aveline-gate`. Git runs with no global or system
  config, so nobody's signing or hooks reach it.
  """

  @repo Path.expand("..", __DIR__)
  @scripts ~w(bin/merge bin/gate bin/deploy bin/smokes-for bin/lib/trunk bin/lib/worktrees)

  @git_env [
    {"GIT_CONFIG_GLOBAL", "/dev/null"},
    {"GIT_CONFIG_NOSYSTEM", "1"},
    {"GIT_AUTHOR_NAME", "t"},
    {"GIT_AUTHOR_EMAIL", "t@t"},
    {"GIT_COMMITTER_NAME", "t"},
    {"GIT_COMMITTER_EMAIL", "t@t"}
  ]

  # Logs every call with the environment the gate and merge give it,
  # appends a line to FAKE_CHECK_TOUCH (a file) if named, and exits
  # FAKE_CHECK_EXIT (0).
  @fake_check """
  #!/usr/bin/env bash
  echo "check $* PORT=${PORT:-} DB=${AVELINE_DEV_DATABASE:-} TEST_DB=${AVELINE_TEST_DATABASE:-} FRESH=${AVELINE_FRESH_TEST_DB:-}" >>"$SCRATCH_CALLS"
  if [[ -n "${FAKE_CHECK_TOUCH:-}" ]]; then echo "# touched during the gate" >>"$FAKE_CHECK_TOUCH"; fi
  exit "${FAKE_CHECK_EXIT:-0}"
  """

  # `pr view` answers the tab-separated line in $GH_FACTS; `pr merge` exits
  # GH_MERGE_EXIT (0).
  @fake_gh """
  #!/usr/bin/env bash
  echo "gh $*" >>"$SCRATCH_CALLS"
  case "$1 $2" in
    "pr view") cat "$GH_FACTS" ;;
    "pr merge") exit "${GH_MERGE_EXIT:-0}" ;;
    *) exit 64 ;;
  esac
  """

  # `machines list` answers $FLY_MACHINES; `deploy` exits FLY_DEPLOY_EXIT
  # (0) and notes the directory it ran in.
  @fake_fly """
  #!/usr/bin/env bash
  echo "fly $* (in $(basename "$PWD"))" >>"$SCRATCH_CALLS"
  case "$1" in
    deploy) exit "${FLY_DEPLOY_EXIT:-0}" ;;
    machines) cat "$FLY_MACHINES" ;;
    *) exit 64 ;;
  esac
  """

  @fake_curl """
  #!/usr/bin/env bash
  echo "curl $*" >>"$SCRATCH_CALLS"
  printf '%s' "${CURL_CODE:-200}"
  """

  @enforce_keys [:root, :checkout, :origin, :fakebin, :calls, :state]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          root: Path.t(),
          checkout: Path.t(),
          origin: Path.t(),
          fakebin: Path.t(),
          calls: Path.t(),
          state: Path.t()
        }

  @doc "A fresh scratch world, removed when the test exits."
  @spec new!() :: t()
  def new! do
    root = Path.join(System.tmp_dir!(), "aveline-tooling-#{System.unique_integer([:positive])}")
    File.rm_rf!(root)
    File.mkdir_p!(root)
    ExUnit.Callbacks.on_exit(fn -> File.rm_rf!(root) end)

    s = %__MODULE__{
      root: root,
      checkout: Path.join(root, "checkout"),
      origin: Path.join(root, "origin.git"),
      fakebin: Path.join(root, "fakebin"),
      calls: Path.join(root, "calls"),
      state: Path.join([root, "checkout", ".git", "aveline-gate"])
    }

    File.mkdir_p!(s.fakebin)
    exe!(Path.join(s.fakebin, "gh"), @fake_gh)
    exe!(Path.join(s.fakebin, "fly"), @fake_fly)
    exe!(Path.join(s.fakebin, "curl"), @fake_curl)

    git!(root, ["init", "-q", "--bare", "-b", "v2", s.origin])
    File.mkdir_p!(s.checkout)
    git!(s.checkout, ["init", "-q", "-b", "v2"])

    for script <- @scripts do
      dest = Path.join(s.checkout, script)
      File.mkdir_p!(Path.dirname(dest))
      File.cp!(Path.join(@repo, script), dest)
      File.chmod!(dest, 0o755)
    end

    exe!(Path.join(s.checkout, "bin/check"), @fake_check)
    write!(s, "playwright/lanes.txt", "1 test-signin\n")

    write!(
      s,
      "playwright/test-signin/test.js",
      ~s|page.click("#signin-email"); page.click("#signin-send"); page.click("#signin-code");\n|
    )

    write!(s, ".gitignore", ".aveline-deploy\n/fly.toml\n")
    write!(s, "fly.toml.example", File.read!(Path.join(@repo, "fly.toml.example")))
    write!(s, "README.md", "scratch\n")
    commit!(s, "the trunk")
    git!(s.checkout, ["remote", "add", "origin", s.origin])
    git!(s.checkout, ["push", "-q", "origin", "v2"])
    git!(s.checkout, ["fetch", "-q", "origin"])
    s
  end

  @doc "Write a file under the checkout (not committed)."
  @spec write!(t(), Path.t(), iodata()) :: :ok
  def write!(s, path, body) do
    dest = Path.join(s.checkout, path)
    File.mkdir_p!(Path.dirname(dest))
    File.write!(dest, body)
  end

  @doc """
  The operator's untracked fly.toml for `app`: the committed
  fly.toml.example with its app set, then `edit` (a function of the text).
  """
  @spec fly_toml!(t(), String.t(), (String.t() -> String.t())) :: :ok
  def fly_toml!(s, app, edit \\ & &1) do
    body = File.read!(Path.join(s.checkout, "fly.toml.example"))
    write!(s, "fly.toml", body |> String.replace("app = 'YOUR-FLY-APP'", "app = '#{app}'") |> edit.())
  end

  @doc "Commit everything in the checkout; the new HEAD."
  @spec commit!(t(), String.t()) :: String.t()
  def commit!(s, message) do
    git!(s.checkout, ["add", "-A"])
    git!(s.checkout, ["commit", "-q", "--allow-empty", "-m", message])
    head(s)
  end

  @spec head(t()) :: String.t()
  def head(s), do: git!(s.checkout, ["rev-parse", "HEAD"]) |> String.trim()

  @doc "A git command in `dir`, with the scratch's git environment; its output."
  @spec git!(Path.t(), [String.t()]) :: String.t()
  def git!(dir, args) do
    case System.cmd("git", args, cd: dir, env: @git_env, stderr_to_stdout: true) do
      {out, 0} -> out
      {out, status} -> raise "git #{Enum.join(args, " ")} exited #{status}: #{out}"
    end
  end

  @doc """
  Run a script of the checkout (`bin/deploy`, ...) with the fakes first on
  PATH and `env` on top; `{output, exit status}`.
  """
  @spec run(t(), String.t(), [String.t()], [{String.t(), String.t()}]) :: {String.t(), non_neg_integer()}
  def run(s, script, args, env \\ []) do
    base =
      @git_env ++
        [
          {"PATH", s.fakebin <> ":" <> System.get_env("PATH")},
          {"SCRATCH_CALLS", s.calls},
          {"LOCK_WAIT_S", "0"},
          # Whatever the suite itself runs under stays out of the scripts.
          {"AVELINE_FLY_APP", nil},
          {"AVELINE_HEALTH_URL", nil},
          {"PORT", nil},
          {"AVELINE_DEV_DATABASE", nil},
          {"AVELINE_TEST_DATABASE", nil},
          {"MIX_TEST_PARTITION", nil},
          {"GATE_PORT", nil},
          {"GATE_DB", nil},
          {"GATE_FORCE", nil},
          {"MERGE_PORT", nil},
          {"MERGE_DB", nil},
          {"AVELINE_FRESH_TEST_DB", nil}
        ]

    env = Enum.reduce(env, base, fn {k, _} = kv, acc -> List.keystore(acc, k, 0, kv) end)
    System.cmd(Path.join(s.checkout, script), args, cd: s.checkout, env: env, stderr_to_stdout: true)
  end

  @doc "Record a full gate pass for HEAD's tree, as bin/gate would, so a test can skip the gate."
  @spec pass!(t()) :: :ok
  def pass!(s) do
    tree = s.checkout |> git!(["rev-parse", "HEAD^{tree}"]) |> String.trim()
    File.mkdir_p!(Path.join(s.state, "pass"))
    File.write!(Path.join([s.state, "pass", tree]), head(s) <> " (a test's)\n")
  end

  @doc "Every call the fakes and the fake check were asked, in order."
  @spec calls(t()) :: [String.t()]
  def calls(s) do
    case File.read(s.calls) do
      {:ok, body} -> String.split(body, "\n", trim: true)
      {:error, :enoent} -> []
    end
  end

  defp exe!(path, body) do
    File.write!(path, body)
    File.chmod!(path, 0o755)
  end
end
