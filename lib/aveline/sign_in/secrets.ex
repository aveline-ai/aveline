defmodule Aveline.SignIn.Secrets do
  @moduledoc """
  The random half of signing in (so not pure): a link's token, a
  six-digit code, a browser's key and a session's token, all from the
  system's strong source; and `hash/1`, the only form any of them is ever
  stored, compared or logged in.
  """

  @doc "32 random bytes, URL-safe: a link's token or a session's."
  @spec token() :: String.t()
  def token, do: :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)

  @doc "16 random bytes, URL-safe: the key a browser's session holds while it signs in."
  @spec browser_key() :: String.t()
  def browser_key, do: :crypto.strong_rand_bytes(16) |> Base.url_encode64(padding: false)

  @doc "Six digits, leading zeros kept (`004821` is a code like any other)."
  @spec code() :: String.t()
  def code do
    :crypto.strong_rand_bytes(8)
    |> :binary.decode_unsigned()
    |> rem(1_000_000)
    |> Integer.to_string()
    |> String.pad_leading(6, "0")
  end

  @doc """
  The tag a browser keeps for an account it has signed in to (the
  `avl_known` cookie): an HMAC of the account's id under the instance's
  secret, so nobody can make one for an account they have not signed in
  to. Not a credential: it only lets that browser skip the address's
  sign-in bucket.
  """
  @spec remember_tag(binary(), String.t()) :: String.t()
  def remember_tag(secret, user_id) when is_binary(secret) and is_binary(user_id),
    do: :crypto.mac(:hmac, :sha256, secret, "remember:" <> user_id) |> Base.url_encode64(padding: false)

  @doc "The sha256 of a secret: what is stored and compared."
  @spec hash(String.t()) :: binary()
  def hash(secret) when is_binary(secret), do: :crypto.hash(:sha256, secret)
end
