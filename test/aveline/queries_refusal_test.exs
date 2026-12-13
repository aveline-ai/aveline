defmodule Aveline.QueriesRefusalTest do
  @moduledoc """
  Every refusal of the connections' and saved queries' doors, as data,
  and its rendered answer, byte for byte (`Aveline.Queries.Refusal`): the
  wire the doors spoke before their refusals became data, pinned. A new
  reason gets a row here.
  """
  use ExUnit.Case, async: true

  alias Aveline.Queries.Refusal

  @rendered [
    {:not_found, 404, "{\"ok\":false,\"error\":{\"code\":\"not_found\",\"message\":\"Not found\"}}"},
    {:not_a_request, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That is not a request.\"}}"},
    {{:rate_limited, 7}, 429,
     "{\"ok\":false,\"error\":{\"code\":\"rate_limited\",\"message\":\"That's a lot at once. Try again in a minute.\",\"retry_after_s\":7}}"},
    {{:invalid, :name, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A query needs a name.\"}}"},
    {{:invalid, :name, :format}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A name is lowercase letters, digits and hyphens, starting with a letter, 40 at most.\"}}"},
    {{:invalid, :connection_name, :format}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A connection's name is lowercase letters, digits and hyphens, starting with a letter, 40 at most.\"}}"},
    {{:invalid, :description, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A query needs a description: what it answers.\"}}"},
    {{:invalid, :description, :empty}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A query's description cannot be empty.\"}}"},
    {{:invalid, :description, :multiline}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A query's description is one line.\"}}"},
    {{:invalid, :description, :nul}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :description, :controls}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A query's description is plain text on one line: no tabs or control characters.\"}}"},
    {{:invalid, :description, {:too_long, 280}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A query's description is 280 characters at most.\"}}"},
    {{:invalid, :sql, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A query needs its SQL.\"}}"},
    {{:invalid, :sql, :not_text}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :sql, :too_long}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A query is 10,000 characters at most.\"}}"},
    {{:invalid, :sql, :not_a_query}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A saved query reads: it starts with SELECT, WITH, VALUES, TABLE or a parenthesis.\"}}"},
    {{:invalid, :url, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A connection needs its URL.\"}}"},
    {{:invalid, :url, :too_long}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A URL is 2,000 characters at most.\"}}"},
    {{:invalid, :url, :scheme}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A connection is postgres://user:<password>@host:5432/database.\"}}"},
    {{:invalid, :url, :password_placeholder}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Write the password as <password>: it is kept apart, encrypted.\"}}"},
    {{:invalid, :url, :user}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A connection names its user.\"}}"},
    {{:invalid, :url, :host}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A connection names its host.\"}}"},
    {{:invalid, :url, :database}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A connection names its database.\"}}"},
    {{:invalid, :url, :query}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A connection's URL takes sslmode alone after the ?.\"}}"},
    {{:invalid, :url, :sslmode}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"sslmode is disable, require or verify-full.\"}}"},
    {{:invalid, :password, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A connection needs its password.\"}}"},
    {{:invalid, :password, :too_long}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A password is 1,000 characters at most.\"}}"},
    {{:invalid, :password, :multiline}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A password is one line.\"}}"},
    {{:invalid, :password, :readdress}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"This changes where the connection dials or as whom (its host, port, database, user, or a weaker sslmode): give the password again. A saved password goes only to the address it was entered for.\"}}"},
    {{:invalid, :why, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Say why, in a line: it is kept in the doc's history.\"}}"},
    {{:invalid, :why, :multiline}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A why is one line.\"}}"},
    {{:invalid, :why, :nul}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :why, :controls}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A why is plain text on one line: no tabs or control characters.\"}}"},
    {{:invalid, :why, {:too_long, 500}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A why is 500 characters at most.\"}}"},
    {{:invalid, :connection, :shape}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A connection is {name, description, url, password}.\"}}"},
    {{:invalid, :connection, :unknown}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Name a connection of this workspace (`connection`).\"}}"},
    {{:invalid, :base, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Name the version you read (`base`).\"}}"},
    {{:invalid, :version, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Name the version to restore.\"}}"},
    {{:invalid, :version, :current}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That is the current version already.\"}}"},
    {{:conflict, :connection_taken}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"taken\",\"message\":\"A connection has that name already.\"}}"},
    {{:conflict, :query_taken}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"taken\",\"message\":\"A query has that name already.\"}}"},
    {{:conflict, {:in_use, 1}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"in_use\",\"message\":\"1 saved query reads it: change them first.\"}}"},
    {{:conflict, {:in_use, 3}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"in_use\",\"message\":\"3 saved queries read it: change them first.\"}}"},
    {{:conflict, {:changed, 4, 6}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"changed\",\"message\":\"This query changed since version 4: it is at version 6 now. Read it again.\",\"current\":6}}"},
    {{:conflict, :deleted_undelete_first}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"deleted\",\"message\":\"That query is deleted: undelete it first.\"}}"},
    {{:conflict, :deleted}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"deleted\",\"message\":\"That query is deleted.\"}}"},
    {{:conflict, :already_deleted}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"unchanged\",\"message\":\"That query is deleted already.\"}}"},
    {{:conflict, :not_deleted}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"unchanged\",\"message\":\"That query is not deleted.\"}}"},
    {{:conflict, :connection_gone}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"connection_gone\",\"message\":\"That query's connection was deleted: choose another.\"}}"},
    {{:conflict, {:queries_off, :hidden}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"queries_off\",\"message\":\"Queries on this connection are switched off.\"}}"},
    {{:conflict, {:queries_off, "Queries are off: this connection logs in as a superuser."}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"queries_off\",\"message\":\"Queries are off: this connection logs in as a superuser.\"}}"},
    {{:conflict, {:key, :no_key}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"connections_key\",\"message\":\"Connections are unavailable: this instance's CLOAK_KEY is not set. Its operator sets it (docs/queries.md).\"}}"},
    {{:conflict, {:key, :unreadable}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"connections_key\",\"message\":\"This connection's password cannot be read with this instance's key (CLOAK_KEY changed). An owner sets its password again.\"}}"},
    {{:over_cap, 200}, 429,
     "{\"ok\":false,\"error\":{\"code\":\"docs_budget\",\"message\":\"200 query versions a day for each writer. Try again tomorrow.\",\"retry_after_s\":3600}}"},
    {:busy, 429,
     "{\"ok\":false,\"error\":{\"code\":\"queries_busy\",\"message\":\"Other queries are running. Try again in a moment.\",\"retry_after_s\":2}}"},
    {:run_limited, 429,
     "{\"ok\":false,\"error\":{\"code\":\"queries_limited\",\"message\":\"You have run a lot of queries this minute. Try again in a minute.\",\"retry_after_s\":60}}"},
    {:fresh_limited, 429,
     "{\"ok\":false,\"error\":{\"code\":\"queries_limited\",\"message\":\"Too many runs for now. Try again in a minute.\",\"retry_after_s\":60}}"},
    {:test_busy, 429,
     "{\"ok\":false,\"error\":{\"code\":\"queries_busy\",\"message\":\"Other queries or tests are running. Try again in a moment.\",\"retry_after_s\":2}}"},
    {:test_limited, 429,
     "{\"ok\":false,\"error\":{\"code\":\"queries_limited\",\"message\":\"Too many tests for now. Try again in a minute.\",\"retry_after_s\":60}}"}
  ]

  test "every reason renders exactly as the doors said it" do
    for {reason, status, body} <- @rendered do
      assert Aveline.Chat.Json.error(Refusal.render(reason)) == {status, body}, inspect(reason)
    end
  end

  # The role guard's sentences (`Refusal.guard_off/1`), byte for byte: the
  # ones it said before they became data are unchanged.
  @guard [
    {:login_superuser,
     "Queries are off: this connection logs in as a superuser. Connect with a read-only login: see docs/queries.md."},
    {{:can_become_superuser, ["admin", "root"]},
     "Queries are off: this connection's role can become admin, root, a superuser. Connect with a read-only login: see docs/queries.md."},
    {{:attribute, :replication},
     "Queries are off: this connection's role, or a role it can become, has REPLICATION. Connect with a read-only login: see docs/queries.md."},
    {{:attribute, :createrole},
     "Queries are off: this connection's role, or a role it can become, has CREATEROLE. Connect with a read-only login: see docs/queries.md."},
    {{:attribute, :createdb},
     "Queries are off: this connection's role, or a role it can become, has CREATEDB. Connect with a read-only login: see docs/queries.md."},
    {{:attribute, :bypassrls},
     "Queries are off: this connection's role, or a role it can become, has BYPASSRLS. Connect with a read-only login: see docs/queries.md."},
    {{:roles, ["pg_monitor"]},
     "Queries are off: this connection's role is or can become pg_monitor. Connect with a read-only login: see docs/queries.md."},
    {{:roles, ["pg_read_all_data", "pg_signal_backend"]},
     "Queries are off: this connection's role is or can become pg_read_all_data, pg_signal_backend. Connect with a read-only login: see docs/queries.md."},
    {:read_all_unlisted,
     "Queries are off: this connection's role is or can become pg_read_all_data, which reads every table of its database; the instance's operator can accept that for this server by listing it in QUERY_READ_ALL_HOSTS (docs/queries.md)."},
    {:dblink,
     "Queries are off: this connection's role can use dblink, a second connection that is not read-only. Connect with a read-only login: see docs/queries.md."},
    {:fdw,
     "Queries are off: this connection's role can use a foreign server (postgres_fdw), a second connection that is not read-only. Connect with a read-only login: see docs/queries.md."},
    {:unknown, "Queries are off: the database would not say what this connection's role may do. Try again."}
  ]

  test "every reason the role guard turns queries off for, said exactly" do
    for {reason, sentence} <- @guard do
      assert Refusal.guard_off(reason) == sentence, inspect(reason)

      assert Aveline.Chat.Json.error(Refusal.render({:conflict, {:queries_off, sentence}})) ==
               {409, ~s|{"ok":false,"error":{"code":"queries_off","message":#{Jason.encode!(sentence)}}}|}
    end

    assert Refusal.guard_warning(:emit_message) ==
             "This connection's role can call pg_logical_emit_message, which writes to the database's log even from a read-only query. See docs/queries.md."
  end

  # What a failed dial says (`Refusal.dial/1`, the reasons of
  # `Aveline.Queries.DialFailure`), byte for byte: a connection's test
  # carries it as its `error`, a run as its answer.
  @dial [
    {:resolve, "That host name does not resolve."},
    {:unreachable, "Could not connect to that database: the connection was refused, or nothing answered in time."},
    {:tls_none, "That database does not offer TLS, which its sslmode asks for."},
    {:tls_unreadable,
     "That database's TLS certificate could not be read: it breaks a rule of the certificate format that this instance's TLS enforces. See docs/queries.md, \"TLS\"."},
    {:tls_unverified,
     "That database's TLS certificate could not be verified (sslmode=verify-full): it is not signed by a known authority, has expired, or is not for that host name."},
    {:tls_failed, "The TLS handshake with that database failed."},
    {:sign_in, "That database refused the sign-in: the user or the password is wrong."},
    {:no_database, "That server has no database by that name."},
    {:too_many, "That database has too many connections open. Try again later."},
    {:refused, "That database refused the connection."},
    {:not_postgres, "That did not answer as Postgres."}
  ]

  test "every reason a dial fails for, said exactly" do
    for {reason, sentence} <- @dial, do: assert(Refusal.dial(reason) == sentence, inspect(reason))
  end

  test "the area's lib holds no refusal sentence but its renderer's" do
    for file <- ~w(lib/aveline/queries.ex lib/aveline/queries/rules.ex lib/aveline/queries/connections.ex
                  lib/aveline/queries/guard.ex lib/aveline/queries/guard_rules.ex lib/aveline/queries/dial.ex
                  lib/aveline/queries/dial_failure.ex) do
      text = File.read!(file)
      refute text =~ ~r/\{:(conflict|limited|invalid|not_found|forbidden), "/, file
      refute text =~ ~r/\{:error, "[A-Z]/, file
    end
  end
end
