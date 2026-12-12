defmodule AvelineWeb.SessionCookie do
  @moduledoc """
  Pure: data in, data out. The session cookie's name, the one place it is
  decided: `__Host-avl_session` wherever the cookie is `Secure` (every
  build but dev's, and a compose build over http), so a browser refuses it
  a Domain, a path but `/`, or plain http; `avl_session` where it cannot
  be Secure (a `__Host-` cookie without Secure is dropped by the browser).
  """

  @spec name(boolean()) :: String.t()
  def name(true), do: "__Host-avl_session"
  def name(false), do: "avl_session"

  @doc "The remembered-accounts cookie's name, by the same rule."
  @spec remembered(boolean()) :: String.t()
  def remembered(true), do: "__Host-avl_known"
  def remembered(false), do: "avl_known"
end
