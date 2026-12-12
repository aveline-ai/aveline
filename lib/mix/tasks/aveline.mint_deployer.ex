defmodule Mix.Tasks.Aveline.MintDeployer do
  @shortdoc "Mint (rotate) a workspace's deployer key (dry run unless --write)"
  @moduledoc """
      mix aveline.mint_deployer SLUG [--write]

  `Aveline.Release.mint_deployer/2` from a checkout: the key is printed once.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, rest, _} = OptionParser.parse(args, strict: [write: :boolean])
    Mix.Task.run("app.start")

    case rest do
      [slug] -> Aveline.Release.mint_deployer(slug, opts)
      _ -> Mix.raise("usage: mix aveline.mint_deployer SLUG [--write]")
    end
  end
end
