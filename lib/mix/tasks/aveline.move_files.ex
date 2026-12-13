defmodule Mix.Tasks.Aveline.MoveFiles do
  @shortdoc "Move the files into the store FILE_STORE names (dry run unless --write)"
  @moduledoc """
      mix aveline.move_files [--to s3|database] [--pause-ms N] [--write]

  `Aveline.Release.move_files/1` from a checkout.
  """
  use Mix.Task

  @impl true
  def run(args) do
    {opts, rest, _} = OptionParser.parse(args, strict: [write: :boolean, to: :string, pause_ms: :integer])
    Mix.Task.run("app.start")

    to =
      case opts[:to] do
        nil -> []
        "s3" -> [to: :s3]
        "database" -> [to: :database]
        _ -> Mix.raise("--to is s3 or database")
      end

    case rest do
      [] -> Aveline.Release.move_files(Keyword.take(opts, [:write, :pause_ms]) ++ to)
      _ -> Mix.raise("usage: mix aveline.move_files [--to s3|database] [--pause-ms N] [--write]")
    end
  end
end
