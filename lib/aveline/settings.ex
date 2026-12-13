defmodule Aveline.Settings do
  @moduledoc """
  The instance's settings, read from the application environment (set at
  boot in config/runtime.exs). Read only at the edge, by the code that
  builds a door's context: pure modules are handed these values.
  """
  alias Aveline.SignIn.{Context, SignupMode}

  @spec signup_mode() :: SignupMode.t()
  def signup_mode, do: Application.get_env(:aveline, :signup, :open)

  @spec sign_in_mail_budget() :: keyword()
  def sign_in_mail_budget, do: Application.fetch_env!(:aveline, :sign_in_mail_budget)

  @spec mail() :: %{from: String.t(), stream: String.t() | nil}
  def mail do
    %{
      from: Application.get_env(:aveline, :mail_from, "aveline@localhost"),
      stream: Application.get_env(:aveline, :postmark_stream)
    }
  end

  @doc "This instance's public address, e.g. https://aveline.example.com."
  @spec base_url() :: String.t()
  def base_url, do: AvelineWeb.Endpoint.url()

  @doc "A sign-in context for a caller with no browser (an operator's task)."
  @spec operator_context(DateTime.t()) :: Context.t()
  def operator_context(now) do
    %Context{
      now: now,
      browser: nil,
      tag: nil,
      remembered: [],
      remember_secret: AvelineWeb.Endpoint.config(:secret_key_base),
      source: nil,
      signup_mode: signup_mode(),
      budget: sign_in_mail_budget(),
      base_url: base_url(),
      mail: mail()
    }
  end

  @doc "The hosts and CIDRs a connection may reach although not public (QUERY_CONNECTION_ALLOW)."
  @spec query_allow() :: [Aveline.Queries.AddressRules.allow()]
  def query_allow, do: Application.get_env(:aveline, :query_connection_allow, [])

  @doc """
  The operator's settings for where a connection may point and what the
  role guard accepts there (`Aveline.Queries.AddressRules.operator/0`):
  QUERY_CONNECTION_ALLOW, QUERY_CONNECTION_PORTS, QUERY_OWN_SERVER,
  QUERY_READ_ALL_HOSTS.
  """
  @spec query_operator() :: Aveline.Queries.AddressRules.operator()
  def query_operator do
    %{
      allow: query_allow(),
      ports: query_ports(),
      own_server: Application.get_env(:aveline, :query_own_server, :refuse),
      read_all: Application.get_env(:aveline, :query_read_all_hosts, [])
    }
  end

  @doc "The ports a connection may use (QUERY_CONNECTION_PORTS)."
  @spec query_ports() :: [pos_integer()]
  def query_ports,
    do: Application.get_env(:aveline, :query_connection_ports, Aveline.Queries.AddressRules.default_ports())

  @doc """
  Where file bytes live (FILE_STORE and the bucket's settings,
  `Aveline.BootConfig.files/1`): handed to `Aveline.Files` as data. Unset
  (tests, a bare checkout): the database, no bucket.
  """
  @spec files() :: Aveline.Files.Setting.t()
  def files, do: Application.get_env(:aveline, :files, Aveline.Files.Setting.database())
end
