defmodule Mix.Tasks.Aveline.CreateWorkspace do
  @shortdoc "Make a workspace owned by an account (dry run unless --write)"
  @moduledoc """
      mix aveline.create_workspace SLUG NAME OWNER_USERNAME [--write]

  `Aveline.Release.create_workspace/4` from a checkout.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, rest, _} = OptionParser.parse(args, strict: [write: :boolean])
    Mix.Task.run("app.start")

    case rest do
      [slug, name, owner] -> Aveline.Release.create_workspace(slug, name, owner, opts)
      _ -> Mix.raise("usage: mix aveline.create_workspace SLUG NAME OWNER_USERNAME [--write]")
    end
  end
end
