defmodule AvelineWeb.Plugs.Reader do
  @moduledoc """
  Who is reading, once per request: the session cookie's token, looked up
  in `sessions`. A live row (`SessionRules.state/2`) names its account;
  a revoked, expired or idle one is nobody. Assigns `:reader`, an
  `Aveline.Accounts.Reader` or nil. Writes no cookie; moves a live
  session's `last_seen_at` forward at most once an hour.
  """
  @behaviour Plug
  import Plug.Conn

  alias Aveline.Accounts.{SessionRules, Sessions}
  alias Aveline.SignIn.Secrets

  @session_key "token"

  @doc "Where the session cookie keeps the session's token."
  @spec session_key() :: String.t()
  def session_key, do: @session_key

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    reader =
      case get_session(conn, @session_key) do
        token when is_binary(token) -> token |> Secrets.hash() |> Sessions.lookup() |> live(DateTime.utc_now())
        _ -> nil
      end

    assign(conn, :reader, reader)
  end

  @doc """
  The reader a session token's hash names now, or nil (a revoked, expired
  or idle session is nobody). Writes nothing: what the socket asks at
  join, every minute and before every push.
  """
  @spec reader_now(binary() | nil, DateTime.t()) :: Aveline.Accounts.Reader.t() | nil
  def reader_now(nil, _now), do: nil

  def reader_now(hash, now) do
    case Sessions.lookup(hash) do
      {reader, times} -> if SessionRules.state(times, now) == :live, do: reader
      nil -> nil
    end
  end

  defp live(nil, _now), do: nil

  defp live({reader, times}, now) do
    case SessionRules.state(times, now) do
      :live ->
        if SessionRules.touch?(times, now), do: :ok = Sessions.touch(times.id, now)
        reader

      _gone ->
        nil
    end
  end
end
