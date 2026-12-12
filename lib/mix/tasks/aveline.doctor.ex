defmodule Mix.Tasks.Aveline.Doctor do
  @shortdoc "What is wrong with this instance's settings and database (writes nothing)"
  @moduledoc """
      mix aveline.doctor

  `Aveline.Release.doctor/0` from a checkout.
  """
  use Mix.Task

  @impl true
  def run(_args) do
    Mix.Task.run("app.start")
    Aveline.Release.doctor()
  end
end
