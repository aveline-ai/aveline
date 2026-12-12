defmodule Mix.Tasks.Aveline.SignInLink do
  @shortdoc "A one-time sign-in link (dry run unless --write)"
  @moduledoc """
      mix aveline.sign_in_link you@example.com [--create] [--write]

  `Aveline.Release.sign_in_link/2` from a checkout: a one-time link (15
  minutes, single use) that signs in whichever browser opens it and
  presses Log in. `--create` makes the account even when SIGNUP is closed.
  Without `--write` it only says what it would do.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, rest, _} = OptionParser.parse(args, strict: [create: :boolean, write: :boolean])
    Mix.Task.run("app.start")

    case rest do
      [email] -> Aveline.Release.sign_in_link(email, opts)
      _ -> Mix.raise("usage: mix aveline.sign_in_link EMAIL [--create] [--write]")
    end
  end
end
