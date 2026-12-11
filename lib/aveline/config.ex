defmodule Aveline.Config do
  @client_base_url Application.compile_env!(:aveline, :client_base_url)
  @landing_page_url Application.compile_env!(:aveline, :landing_page_url)
  @session_options Application.compile_env!(:aveline, :session_options)

  @moduledoc """
  Helper functions for accessing application configuration.
  """

  @doc """
  Returns the landing page URL for the application.
  Defaults to "https://aveline.ai" if not configured.
  """
  def landing_page_url!, do: @landing_page_url

  @doc """
  Returns the client base URL for the application.
  """
  def client_base_url!, do: @client_base_url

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
