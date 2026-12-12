defmodule Aveline.SignIn.SignupMode do
  @moduledoc """
  Pure: data in, data out. Who may create an account on this instance
  (`SIGNUP`, read at boot in config/runtime.exs; docs/identity.md,
  "Sign-up mode"):

    * `:open`: anyone who proves an address;
    * `:invite`: only a sign-in started by a browser holding a valid
      workspace invite link (and still valid when the sign-in is spent);
    * `:closed`: nobody. Existing accounts still sign in, and the operator's
      printed link with `--create` still makes one.

  Signing in is never affected, and starting a sign-in answers the same
  in every mode (`Aveline.SignIn.Rules.decide_start/4`).
  """

  @type t :: :open | :invite | :closed

  @doc "The setting as written in the environment."
  @spec parse(String.t()) :: {:ok, t()} | {:error, :unknown_mode}
  def parse("open"), do: {:ok, :open}
  def parse("invite"), do: {:ok, :invite}
  def parse("closed"), do: {:ok, :closed}
  def parse(_other), do: {:error, :unknown_mode}

  @doc "Whether an unknown address may become an account in this mode, with or without a valid invite."
  @spec may_create?(t(), boolean()) :: boolean()
  def may_create?(:open, _invited), do: true
  def may_create?(:invite, invited), do: invited
  def may_create?(:closed, _invited), do: false
end
