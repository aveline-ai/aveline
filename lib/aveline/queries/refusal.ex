defmodule Aveline.Queries.Refusal do
  @moduledoc """
  Pure: data in, data out. Every refusal of the connections' and saved
  queries' doors (`Aveline.Queries`), as data, and the one place each is
  said: `render/1` maps a reason to the envelope's error (status, code,
  the person's sentence; docs/api.md, "Queries"). The doors, the rules
  and the stores return reasons; nothing else in the area holds a
  sentence for a refusal.
  """

  alias Aveline.Chat.Json
  alias Aveline.Line
  alias Aveline.Refusal

  @type url_reason ::
          :missing | :too_long | :scheme | :password_placeholder | :user | :host | :database | :query | :sslmode

  @type t ::
          Refusal.common()
          | {:invalid, :name, :missing | :format}
          | {:invalid, :connection_name, :format}
          | {:invalid, :description, :missing | Line.reason()}
          | {:invalid, :sql, :missing | :not_text | :too_long | :not_a_query}
          | {:invalid, :url, url_reason()}
          | {:invalid, :password, :missing | :too_long | :multiline | :readdress}
          | {:invalid, :why, :missing | Line.reason()}
          | {:invalid, :connection, :shape | :unknown}
          | {:invalid, :base, :missing}
          | {:invalid, :version, :missing | :current}
          | {:conflict, :connection_taken}
          | {:conflict, :query_taken}
          | {:conflict, {:in_use, pos_integer()}}
          | {:conflict, {:changed, pos_integer() | nil, pos_integer()}}
          | {:conflict, :deleted_undelete_first}
          | {:conflict, :deleted}
          | {:conflict, :already_deleted}
          | {:conflict, :not_deleted}
          | {:conflict, :connection_gone}
          | {:conflict, {:queries_off, String.t() | :hidden}}
          | {:conflict, {:key, :no_key | :unreadable}}
          | {:over_cap, pos_integer()}
          | :busy
          | :run_limited
          | :fresh_limited
          | :test_busy
          | :test_limited

  @doc "The envelope's error for a reason."
  @spec render(t()) :: Json.error()
  def render(:not_found), do: Refusal.render(:not_found)
  def render(:not_a_request), do: Refusal.render(:not_a_request)
  def render({:rate_limited, _} = r), do: Refusal.render(r)

  def render({:invalid, :name, :missing}), do: invalid("A query needs a name.")

  def render({:invalid, :name, :format}),
    do: invalid("A name is lowercase letters, digits and hyphens, starting with a letter, 40 at most.")

  def render({:invalid, :connection_name, :format}),
    do: invalid("A connection's name is lowercase letters, digits and hyphens, starting with a letter, 40 at most.")

  def render({:invalid, :description, :missing}), do: invalid("A query needs a description: what it answers.")
  def render({:invalid, :description, line}), do: invalid(Refusal.line("A query's description", line))

  def render({:invalid, :sql, :missing}), do: invalid("A query needs its SQL.")
  def render({:invalid, :sql, :not_text}), do: invalid("Plain text only.")
  def render({:invalid, :sql, :too_long}), do: invalid("A query is 10,000 characters at most.")
  def render({:invalid, :sql, :not_a_query}), do: invalid(not_a_query())

  def render({:invalid, :url, :missing}), do: invalid("A connection needs its URL.")
  def render({:invalid, :url, :too_long}), do: invalid("A URL is 2,000 characters at most.")
  def render({:invalid, :url, :scheme}), do: invalid("A connection is postgres://user:<password>@host:5432/database.")

  def render({:invalid, :url, :password_placeholder}),
    do: invalid("Write the password as <password>: it is kept apart, encrypted.")

  def render({:invalid, :url, :user}), do: invalid("A connection names its user.")
  def render({:invalid, :url, :host}), do: invalid("A connection names its host.")
  def render({:invalid, :url, :database}), do: invalid("A connection names its database.")
  def render({:invalid, :url, :query}), do: invalid("A connection's URL takes sslmode alone after the ?.")
  def render({:invalid, :url, :sslmode}), do: invalid("sslmode is disable, require or verify-full.")

  def render({:invalid, :password, :missing}), do: invalid("A connection needs its password.")
  def render({:invalid, :password, :too_long}), do: invalid("A password is 1,000 characters at most.")
  def render({:invalid, :password, :multiline}), do: invalid("A password is one line.")

  def render({:invalid, :password, :readdress}),
    do:
      invalid(
        "This changes where the connection dials or as whom (its host, port, database, user, or a weaker sslmode): " <>
          "give the password again. A saved password goes only to the address it was entered for."
      )

  def render({:invalid, :why, :missing}), do: invalid("Say why, in a line: it is kept in the doc's history.")
  def render({:invalid, :why, line}), do: invalid(Refusal.line("A why", line))

  def render({:invalid, :connection, :shape}), do: invalid("A connection is {name, description, url, password}.")
  def render({:invalid, :connection, :unknown}), do: invalid("Name a connection of this workspace (`connection`).")
  def render({:invalid, :base, :missing}), do: invalid("Name the version you read (`base`).")
  def render({:invalid, :version, :missing}), do: invalid("Name the version to restore.")
  def render({:invalid, :version, :current}), do: invalid("That is the current version already.")

  def render({:conflict, :connection_taken}), do: {:conflict, "taken", "A connection has that name already."}
  def render({:conflict, :query_taken}), do: {:conflict, "taken", "A query has that name already."}

  def render({:conflict, {:in_use, n}}),
    do: {:conflict, "in_use", "#{n} saved #{if n == 1, do: "query reads", else: "queries read"} it: change them first."}

  def render({:conflict, {:changed, base, current}}),
    do:
      {:conflict, "changed",
       "This query changed since version #{base}: it is at version #{current} now. Read it again.",
       [{"current", current}]}

  def render({:conflict, :deleted_undelete_first}),
    do: {:conflict, "deleted", "That query is deleted: undelete it first."}

  def render({:conflict, :deleted}), do: {:conflict, "deleted", "That query is deleted."}
  def render({:conflict, :already_deleted}), do: {:conflict, "unchanged", "That query is deleted already."}
  def render({:conflict, :not_deleted}), do: {:conflict, "unchanged", "That query is not deleted."}

  def render({:conflict, :connection_gone}),
    do: {:conflict, "connection_gone", "That query's connection was deleted: choose another."}

  def render({:conflict, {:queries_off, :hidden}}),
    do: {:conflict, "queries_off", "Queries on this connection are switched off."}

  def render({:conflict, {:queries_off, sentence}}) when is_binary(sentence),
    do: {:conflict, "queries_off", sentence}

  def render({:conflict, {:key, :no_key}}),
    do:
      {:conflict, "connections_key",
       "Connections are unavailable: this instance's CLOAK_KEY is not set. Its operator sets it (docs/queries.md)."}

  def render({:conflict, {:key, :unreadable}}),
    do:
      {:conflict, "connections_key",
       "This connection's password cannot be read with this instance's key (CLOAK_KEY changed). An owner sets its password again."}

  def render({:over_cap, cap}),
    do: {:limited, "docs_budget", "#{cap} query versions a day for each writer. Try again tomorrow.", 3600}

  def render(:busy), do: {:limited, "queries_busy", "Other queries are running. Try again in a moment.", 2}

  def render(:run_limited),
    do: {:limited, "queries_limited", "You have run a lot of queries this minute. Try again in a minute.", 60}

  def render(:fresh_limited), do: {:limited, "queries_limited", "Too many runs for now. Try again in a minute.", 60}

  def render(:test_busy),
    do: {:limited, "queries_busy", "Other queries or tests are running. Try again in a moment.", 2}

  def render(:test_limited), do: {:limited, "queries_limited", "Too many tests for now. Try again in a minute.", 60}

  @off_prefix "Queries are off: "
  @read_only_login " Connect with a read-only login: see docs/queries.md."

  @doc """
  Why the role guard turned a connection's queries off
  (`Aveline.Queries.GuardRules.decide/2`), as the owners read it on the
  connection's test and on a run (`{:conflict, {:queries_off, sentence}}`).
  """
  @spec guard_off(Aveline.Queries.GuardRules.reason()) :: String.t()
  def guard_off(:login_superuser), do: off("this connection logs in as a superuser.")

  def guard_off({:can_become_superuser, names}),
    do: off("this connection's role can become #{join(names)}, a superuser.")

  def guard_off({:attribute, :replication}),
    do: off("this connection's role, or a role it can become, has REPLICATION.")

  def guard_off({:attribute, :createrole}), do: off("this connection's role, or a role it can become, has CREATEROLE.")
  def guard_off({:attribute, :createdb}), do: off("this connection's role, or a role it can become, has CREATEDB.")
  def guard_off({:attribute, :bypassrls}), do: off("this connection's role, or a role it can become, has BYPASSRLS.")
  def guard_off({:roles, names}), do: off("this connection's role is or can become #{join(names)}.")

  def guard_off(:read_all_unlisted),
    do:
      @off_prefix <>
        "this connection's role is or can become pg_read_all_data, which reads every table of its database; " <>
        "the instance's operator can accept that for this server by listing it in QUERY_READ_ALL_HOSTS (docs/queries.md)."

  def guard_off(:dblink), do: off("this connection's role can use dblink, a second connection that is not read-only.")

  def guard_off(:fdw),
    do:
      off("this connection's role can use a foreign server (postgres_fdw), a second connection that is not read-only.")

  def guard_off(:unknown),
    do: @off_prefix <> "the database would not say what this connection's role may do. Try again."

  @doc "A warning the owners read on a connection's test (the guard let it on)."
  @spec guard_warning(Aveline.Queries.GuardRules.warning()) :: String.t()
  def guard_warning(:emit_message),
    do:
      "This connection's role can call pg_logical_emit_message, which writes to the database's log even from a read-only query. See docs/queries.md."

  @doc """
  What a failed dial says (`Aveline.Queries.DialFailure`), on a
  connection's test and on a run: fixed sentences, never the driver's or
  the server's words. A wrong user and a wrong password read the same.
  """
  @spec dial(Aveline.Queries.DialFailure.reason()) :: String.t()
  def dial(:resolve), do: "That host name does not resolve."

  def dial(:unreachable),
    do: "Could not connect to that database: the connection was refused, or nothing answered in time."

  def dial(:tls_none), do: "That database does not offer TLS, which its sslmode asks for."

  def dial(:tls_unreadable),
    do:
      "That database's TLS certificate could not be read: it breaks a rule of the certificate format that " <>
        "this instance's TLS enforces. See docs/queries.md, \"TLS\"."

  def dial(:tls_unverified),
    do:
      "That database's TLS certificate could not be verified (sslmode=verify-full): it is not signed by a " <>
        "known authority, has expired, or is not for that host name."

  def dial(:tls_failed), do: "The TLS handshake with that database failed."
  def dial(:sign_in), do: "That database refused the sign-in: the user or the password is wrong."
  def dial(:no_database), do: "That server has no database by that name."
  def dial(:too_many), do: "That database has too many connections open. Try again later."
  def dial(:refused), do: "That database refused the connection."
  def dial(:not_postgres), do: "That did not answer as Postgres."

  defp off(why), do: @off_prefix <> why <> @read_only_login

  # Role names come from the server: kept short, whatever it sends.
  defp join(names), do: names |> Enum.join(", ") |> String.slice(0, 200)

  @doc "What a saved SQL that does not start as a query is told (a refusal, and a run's answer)."
  @spec not_a_query() :: String.t()
  def not_a_query, do: "A saved query reads: it starts with SELECT, WITH, VALUES, TABLE or a parenthesis."

  @doc "A door's answer with its refusal, if any, rendered."
  @spec answer({:ok, String.t()} | {:error, t()}) :: Json.answer()
  def answer({:ok, json}), do: {:ok, json}
  def answer({:error, reason}), do: {:error, render(reason)}

  defp invalid(sentence), do: Refusal.invalid(sentence)
end
