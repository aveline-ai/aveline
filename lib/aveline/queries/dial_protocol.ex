defmodule Aveline.Queries.DialProtocol do
  @moduledoc """
  Postgrex's protocol for a workspace connection's one dial
  (`Aveline.Queries.Dial`), with one difference: the connect's outcome
  is sent to the process that dials (`:dial_owner`, `:dial_ref` in the
  options): `:connected`, or `{:failed, reason}` with the reason the
  error was (`Aveline.Queries.DialFailure.classify/1`), and the error
  itself goes no further (nor is copied: a hostile server's message can
  be large). The driver connects in a process of its own and, without a
  reconnect, only crashes when it fails, so the dial could not otherwise
  tell a refused sign-in from a closed port; and the error it would log
  carries the server's words (a user name, among them). Every other
  callback is Postgrex's.
  """

  @behaviour DBConnection

  alias Postgrex.Protocol

  @impl true
  def connect(opts) do
    {owner, opts} = Keyword.pop!(opts, :dial_owner)
    {ref, opts} = Keyword.pop!(opts, :dial_ref)

    case Protocol.connect(opts) do
      {:ok, state} ->
        send(owner, {ref, :connected})
        {:ok, state}

      {:error, error} ->
        send(owner, {ref, {:failed, Aveline.Queries.DialFailure.classify(error)}})
        {:error, DBConnection.ConnectionError.exception("the dial failed (its log line says why)")}
    end
  end

  @impl true
  defdelegate disconnect(error, state), to: Protocol
  @impl true
  defdelegate checkout(state), to: Protocol
  @impl true
  defdelegate ping(state), to: Protocol
  @impl true
  defdelegate handle_begin(opts, state), to: Protocol
  @impl true
  defdelegate handle_commit(opts, state), to: Protocol
  @impl true
  defdelegate handle_rollback(opts, state), to: Protocol
  @impl true
  defdelegate handle_status(opts, state), to: Protocol
  @impl true
  defdelegate handle_prepare(query, opts, state), to: Protocol
  @impl true
  defdelegate handle_execute(query, params, opts, state), to: Protocol
  @impl true
  defdelegate handle_close(query, opts, state), to: Protocol
  @impl true
  defdelegate handle_declare(query, params, opts, state), to: Protocol
  @impl true
  defdelegate handle_fetch(query, cursor, opts, state), to: Protocol
  @impl true
  defdelegate handle_deallocate(query, cursor, opts, state), to: Protocol
end
