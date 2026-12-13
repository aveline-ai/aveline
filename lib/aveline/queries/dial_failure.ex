defmodule Aveline.Queries.DialFailure do
  @moduledoc """
  Pure: data in, data out. Why a dial failed (docs/queries.md, "What a
  failed dial says"), as a closed reason, from the driver's error: what
  the owner testing a connection reads (`Aveline.Queries.Refusal.dial/1`)
  and what the dial's log line names. Never the driver's or the server's
  own words: they go no further than this function.

  What a server says at sign-in is told only where it says nothing a
  password guesser could use about the instance's own server: there
  (`QUERY_OWN_SERVER=other_databases`) every refusal the server sends
  reads as one (`told/2`), since a missing database, a connection limit
  and a missing privilege are answered only after the password was
  right.
  """

  @typedoc """
  * `:resolve` the host name does not resolve;
  * `:unreachable` the connection was refused, or nothing answered in time;
  * `:tls_none` the server offers no TLS;
  * `:tls_unreadable` its certificate could not be read (decoded);
  * `:tls_unverified` its certificate is not trusted, or not for that host;
  * `:tls_failed` any other TLS failure;
  * `:sign_in` a wrong user or password (28P01, 28000);
  * `:no_database` no database by that name (3D000);
  * `:too_many` too many connections (53300);
  * `:refused` any other refusal from the server;
  * `:not_postgres` it answered, but not as Postgres.
  """
  @type reason ::
          :resolve
          | :unreachable
          | :tls_none
          | :tls_unreadable
          | :tls_unverified
          | :tls_failed
          | :sign_in
          | :no_database
          | :too_many
          | :refused
          | :not_postgres

  # The TLS alerts that say the peer's certificate was not accepted (the
  # verification's, under sslmode=verify-full).
  @unverified ~w(unknown_ca bad_certificate certificate_expired certificate_revoked unsupported_certificate certificate_unknown)

  @doc """
  The reason for what the driver reported: a `Postgrex.Error` (the
  server's refusal, or the driver's own words), a
  `DBConnection.ConnectionError` (the socket's or TLS's), or `:timeout`
  (nothing was heard from the connection in time).
  """
  @spec classify(term()) :: reason()
  def classify(%Postgrex.Error{postgres: %{code: code}}), do: server(code)
  def classify(%Postgrex.Error{message: "ssl not available"}), do: :tls_none
  def classify(%Postgrex.Error{message: message}) when is_binary(message), do: driver(message)
  def classify(%DBConnection.ConnectionError{message: message}), do: connection(message)
  def classify(:timeout), do: :unreachable
  def classify(_), do: :not_postgres

  @doc """
  What the owner is told: the reason, but on the instance's own database
  server every refusal the server sent reads as `:refused`.
  """
  @spec told(reason(), boolean()) :: reason()
  def told(reason, true) when reason in [:sign_in, :no_database, :too_many, :refused], do: :refused
  def told(reason, _own_server), do: reason

  defp server(:invalid_password), do: :sign_in
  defp server(:invalid_authorization_specification), do: :sign_in
  defp server(:invalid_catalog_name), do: :no_database
  defp server(:too_many_connections), do: :too_many
  defp server(_), do: :refused

  # The driver's own Postgrex.Error without a server's code: TLS's ALPN
  # check, or a protocol it could not follow.
  defp driver(message) do
    if message =~ ~r/\b(ssl|alpn)\b/i, do: :tls_failed, else: :not_postgres
  end

  # Postgrex writes "<tcp|ssl> <action>: <formatted> - <inspected reason>"
  # (or "<tcp|ssl> <action>: timeout|closed").
  defp connection("ssl connect: " <> detail), do: tls(detail)

  defp connection(message) do
    cond do
      message =~ ~r/\btimeout\b|timed out/i -> :unreachable
      message =~ ~r/^(tcp|ssl) (connect|recv|send|async_recv)\b/ -> :unreachable
      true -> :not_postgres
    end
  end

  defp tls(detail) do
    alert =
      case Regex.run(~r/\{:tls_alert, \{:([a-z_]+),/, detail) do
        [_, name] -> name
        nil -> nil
      end

    cond do
      detail =~ ~r/failed_to_decode_certificate|asn1/ -> :tls_unreadable
      detail =~ ~r/hostname_check_failed/ -> :tls_unverified
      alert in @unverified -> :tls_unverified
      detail =~ ~r/\btimeout\b/ -> :unreachable
      true -> :tls_failed
    end
  end
end
