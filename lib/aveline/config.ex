defmodule Aveline.Config do
  @landing_page_url Application.compile_env!(:aveline, :landing_page_url)
  @session_options Application.compile_env!(:aveline, :session_options)

  @moduledoc """
  Helper functions for accessing application configuration.
  """

  @doc """
  Returns the landing page URL for the application ("https://aveline.ai",
  set in config/config.exs).
  """
  def landing_page_url!, do: @landing_page_url

  @doc """
  This instance's public address, e.g. "https://charlie.aveline.ai": the
  endpoint's `url` config, which production sets at boot from `PHX_HOST`
  (config/runtime.exs). Nothing about the address is compiled in.
  """
  def base_url, do: AvelineWeb.Endpoint.url()

  @doc """
  Corsica origin check (`origins: {Aveline.Config, :own_origin?, []}`):
  only this instance's own address, read per request.
  """
  def own_origin?(_conn, origin), do: origin == base_url()

  @doc """
  Old host names this instance used to live at (env `LEGACY_HOSTS`, comma
  separated, default none). See `AvelineWeb.Plugs.LegacyHosts`.
  """
  def legacy_hosts, do: Application.get_env(:aveline, :legacy_hosts, [])

  @doc """
  Parse a comma-separated host list (`LEGACY_HOSTS`): trimmed, lowercase,
  empty entries dropped.
  """
  def parse_hosts(nil), do: []

  def parse_hosts(raw) when is_binary(raw) do
    raw |> String.split(",") |> Enum.map(&(&1 |> String.trim() |> String.downcase())) |> Enum.reject(&(&1 == ""))
  end

  @doc """
  The websocket `check_origin` list: `CHECK_ORIGIN` when set (an
  instance reached at a scheme or port other than https on 443, such as
  docker compose on http://localhost:7151), otherwise only the app's own
  address. Legacy hosts are never in it.
  """
  def check_origins(host, nil), do: ["https://" <> host]
  def check_origins(_host, raw) when is_binary(raw), do: String.split(raw, ",", trim: true)

  @doc """
  Returns the session options for the application.
  """
  def session_options!, do: @session_options

  @doc """
  Who may create an account on this instance (env `SIGNUP`, read at boot):
  `:open` (anyone), `:invite` (only with a valid workspace invite code) or
  `:closed` (nobody). Signing in is never affected.
  """
  def signup_mode, do: Application.get_env(:aveline, :signup, :open)

  @doc "The sentence every door shows when it refuses to create an account."
  def signup_closed_message,
    do: "Sign-up is closed on this instance. Aveline is self-hosted: https://github.com/aveline-ai/aveline"
end
