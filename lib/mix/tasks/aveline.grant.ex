defmodule Mix.Tasks.Aveline.Grant do
  @shortdoc "Give an account a role in a workspace (dry run unless --write)"
  @moduledoc """
      mix aveline.grant SLUG USERNAME owner|member [--write]

  `Aveline.Release.grant/4` from a checkout.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, rest, _} = OptionParser.parse(args, strict: [write: :boolean])
    Mix.Task.run("app.start")

    case rest do
      [slug, username, role] -> Aveline.Release.grant(slug, username, role, opts)
      _ -> Mix.raise("usage: mix aveline.grant SLUG USERNAME owner|member [--write]")
    end
  end
end
