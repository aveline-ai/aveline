defmodule Mix.Tasks.Aveline.Revoke do
  @shortdoc "Take an account's role in a workspace away (dry run unless --write)"
  @moduledoc """
      mix aveline.revoke SLUG USERNAME [--write]

  `Aveline.Release.revoke/3` from a checkout (never the last owner).
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, rest, _} = OptionParser.parse(args, strict: [write: :boolean])
    Mix.Task.run("app.start")

    case rest do
      [slug, username] -> Aveline.Release.revoke(slug, username, opts)
      _ -> Mix.raise("usage: mix aveline.revoke SLUG USERNAME [--write]")
    end
  end
end
