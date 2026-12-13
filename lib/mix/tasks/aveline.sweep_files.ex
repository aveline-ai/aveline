defmodule Mix.Tasks.Aveline.SweepFiles do
  @shortdoc "List the bucket's orphaned objects; delete them with --write"
  @moduledoc """
      mix aveline.sweep_files [--write]

  `Aveline.Release.sweep_files/1` from a checkout.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, rest, _} = OptionParser.parse(args, strict: [write: :boolean])
    Mix.Task.run("app.start")

    case rest do
      [] -> Aveline.Release.sweep_files(opts)
      _ -> Mix.raise("usage: mix aveline.sweep_files [--write]")
    end
  end
end
