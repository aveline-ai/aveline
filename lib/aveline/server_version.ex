defmodule Aveline.ServerVersion do
  @moduledoc """
  What this server tells a CLI (`GET /api/heartbeat` and every agent's
  `whoami`; docs/api.md, "The CLI handshake"): its own version, and the
  oldest `aveline` CLI it accepts. A CLI older than `min_cli/0` refuses to
  run, with a sentence saying to upgrade; a server older than the CLI
  expects gets one warning from the CLI.
  """

  @min_cli "1.0.0-dev"

  @doc "The oldest CLI this server accepts (semver; a pre-release is older than its release)."
  @spec min_cli() :: String.t()
  def min_cli, do: @min_cli

  @doc "This server's version: the application's."
  @spec version() :: String.t()
  def version, do: :aveline |> Application.spec(:vsn) |> to_string()

  @doc "Both, as the wire carries them."
  @spec fields() :: [{String.t(), String.t()}]
  def fields, do: [{"version", version()}, {"min_cli", min_cli()}]
end
