defmodule Aveline.Doctor do
  @moduledoc """
  The boot's self-check: one log line per degraded mode the instance runs
  in (`Aveline.BootConfig.warnings/1`: no mail, no CLOAK_KEY, SIGNUP open,
  on Fly without CLIENT_IP_HEADER, QUERY_READ_ALL_HOSTS or QUERY_OWN_SERVER
  set, ...), never a secret. Production only;
  `Aveline.Release.doctor/0` prints the same list on demand.
  """
  require Logger

  @doc "Log each problem the environment has, one line each; the list."
  @spec log(%{optional(String.t()) => String.t()}) :: [String.t()]
  def log(env) do
    problems = Aveline.BootConfig.warnings(env)
    Enum.each(problems, &Logger.warning("config: " <> &1))
    Logger.info("config: " <> Aveline.BootConfig.files_line(Aveline.Settings.files()))
    problems
  end
end
