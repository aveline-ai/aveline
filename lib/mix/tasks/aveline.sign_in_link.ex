defmodule Mix.Tasks.Aveline.SignInLink do
  @shortdoc "Print a one-time sign-in link (for an instance with no mail)"
  @moduledoc """
      mix aveline.sign_in_link you@example.com [--create]

  Prints a one-time link (15 minutes, single use) that signs in whichever
  browser opens it and presses Log in. `--create` makes the account even
  when SIGNUP is closed. A release runs `Aveline.Release.sign_in_link/2`.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, rest, _} = OptionParser.parse(args, strict: [create: :boolean])
    Mix.Task.run("app.start")

    case rest do
      [email] -> Aveline.Release.sign_in_link(email, create: Keyword.get(opts, :create, false))
      _ -> Mix.raise("usage: mix aveline.sign_in_link EMAIL [--create]")
    end
  end
end
