defmodule Aveline.QueriesRunnerTest do
  @moduledoc """
  How a saved query runs (ported from the Workshop's
  `Workshop.QueriesRunnerTest`), against the suite's own second database
  (`Aveline.QueryDB`), dialled afresh per run as the plain login role
  `Aveline.QueryDB.role/0`: a read-only transaction that is always rolled
  back; one statement; writes, locks, sequences, `COPY` and a second
  statement refused; session state and advisory locks never outlive the
  run; rows and the result's size capped; every value as text JSON can
  carry. And the node's runs (`Aveline.Queries.Runs`): cached, single
  flight, a cap on runs at once, a caller's minute, a hard stop.

  Changed from the Workshop: a run's statement timeout is a fixed 5 s
  (the Workshop's tests lowered it to 1 s by config; there is no such
  config here), so the timeout cases sleep past 5 s and are `:slow`. The
  host-settings test (`query_repo`, `query_timeout_ms`,
  `query_concurrency`) is dropped: those settings do not exist (a run
  dials its connection; the timeout and the cap are fixed). The
  pool-wide "no prepared statement left" checks and the telemetry test of
  one server connection are dropped: a run's connection is its own, dialled
  for that run and closed after it, so nothing it prepared can outlive it,
  and a raw Postgrex connection emits no repo telemetry to count
  statements by. The guard's role tests ask `Aveline.Queries.Guard` of a
  connection as the suite's role (or as the test user, the superuser).
  """
  use ExUnit.Case, async: false

  @moduletag :pg_query_role

  alias Aveline.QueryDB
  alias Aveline.Queries.{Guard, Runner, Runs}
  alias Aveline.Queries.Rules, as: Queries
  alias Aveline.Queries.AddressRules, as: A

  defp r(sql), do: Postgrex.query!(QueryDB.admin(), sql, [])

  setup_all do
    r("DROP TABLE IF EXISTS ws_runner_probe")
    r("CREATE TABLE ws_runner_probe (id serial PRIMARY KEY, word text)")
    r("INSERT INTO ws_runner_probe (word) VALUES ('one'), ('two')")
    # Every right but the read-only transaction's: what stops a write is the run.
    r("GRANT SELECT, INSERT, UPDATE, DELETE, TRUNCATE ON ws_runner_probe TO #{QueryDB.role()}")
    r("GRANT USAGE ON SEQUENCE ws_runner_probe_id_seq TO #{QueryDB.role()}")
    on_exit(fn -> r("DROP TABLE IF EXISTS ws_runner_probe") end)
    :ok
  end

  setup do
    # The dial asks the instance's own database who it is (the own-database
    # check), from the run's task: a sandbox connection every process shares.
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Aveline.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    Runs.clear()
    Guard.forget()
    :ok
  end

  defp tag, do: Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)

  # A run, in a task of its own (the runner traps exits in its process).
  defp run(sql, target \\ QueryDB.target()) do
    Task.async(fn -> Runner.run(target, {:test, make_ref()}, sql, tag()) end) |> Task.await(20_000)
  end

  defp words, do: r("SELECT word FROM ws_runner_probe ORDER BY id").rows

  # A connection as the suite's role, for the guard.
  defp as_role(fun) do
    {:ok, pid} =
      Postgrex.start_link(
        hostname: QueryDB.host(),
        port: QueryDB.port(),
        database: QueryDB.database(),
        username: QueryDB.role(),
        password: QueryDB.role()
      )

    try do
      fun.(fn sql, params -> Postgrex.query(pid, sql, params) end)
    after
      GenServer.stop(pid)
    end
  end

  test "a query answers its columns and rows" do
    assert {:ok, %{columns: ["id", "word"], rows: [[1, "one"], [2, "two"]], truncated: false}} =
             run("SELECT id, word FROM ws_runner_probe ORDER BY id")

    assert {:ok, %{rows: [[1]]}} = run("SELECT 1 AS n -- the end\n;")
    assert {:ok, %{rows: [[3]]}} = run("WITH x AS (SELECT 3 AS n) SELECT n FROM x")
  end

  test "writes, DDL, COPY and a second statement are refused before they run" do
    for sql <- [
          "INSERT INTO ws_runner_probe (word) VALUES ('three')",
          "UPDATE ws_runner_probe SET word = 'x'",
          "DELETE FROM ws_runner_probe",
          "DROP TABLE ws_runner_probe",
          "CREATE TABLE ws_runner_new (id int)",
          "TRUNCATE ws_runner_probe",
          "COPY ws_runner_probe TO STDOUT",
          "SELECT 1; DELETE FROM ws_runner_probe",
          "SELECT 1) AS q; DELETE FROM ws_runner_probe; SELECT (1",
          "WITH gone AS (DELETE FROM ws_runner_probe RETURNING *) SELECT * FROM gone",
          "SELECT * FROM ws_runner_probe FOR UPDATE",
          "SELECT nextval('ws_runner_probe_id_seq')"
        ] do
      assert {:error, sentence} = run(sql), sql
      refute sentence =~ "Postgrex", sql
      assert words() == [["one"], ["two"]], sql
    end

    assert r("SELECT to_regclass('ws_runner_new')").rows == [[nil]]
    assert r("SELECT last_value FROM ws_runner_probe_id_seq").rows == [[2]]
  end

  test "a read-only transaction: a write hidden in a function is refused too" do
    r(
      "CREATE OR REPLACE FUNCTION ws_runner_write() RETURNS int LANGUAGE sql AS " <>
        "$$ INSERT INTO ws_runner_probe (word) VALUES ('sneaky') RETURNING id $$"
    )

    assert {:error, sentence} = run("SELECT ws_runner_write()")
    assert sentence =~ "read-only transaction"
    assert words() == [["one"], ["two"]]
  after
    r("DROP FUNCTION IF EXISTS ws_runner_write()")
  end

  @tag :slow
  test "a query past the statement timeout is stopped, and the next run is fine" do
    started = System.monotonic_time(:millisecond)
    assert {:error, "The query ran past 5000 ms and was stopped."} = run("SELECT pg_sleep(8)")
    assert System.monotonic_time(:millisecond) - started < 7_500
    assert {:ok, %{rows: [[1]]}} = run("SELECT 1")
  end

  test "session settings and advisory locks never outlive the run" do
    for _ <- 1..4 do
      assert {:ok, _} = run("SELECT set_config('application_name', 'ws-pwned', false)")
      assert {:ok, _} = run("SELECT pg_advisory_lock(424242)")
      assert {:ok, _} = run("SELECT pg_notify('ws_runner', 'hello')")
    end

    assert r("SELECT count(*) FROM pg_stat_activity WHERE application_name = 'ws-pwned'").rows == [[0]]
    assert r("SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND objid = 424242").rows == [[0]]
  end

  test "at most 1,000 rows, said when cut; a result over 1 MB is cut" do
    assert {:ok, %{rows: rows, truncated: true}} = run("SELECT g FROM generate_series(1, 5000) g")
    assert length(rows) == 1_000
    assert {:ok, %{truncated: false}} = run("SELECT g FROM generate_series(1, 1000) g")

    assert {:ok, %{rows: rows, truncated: true}} = run("SELECT repeat('x', 3000) FROM generate_series(1, 1000)")
    assert length(rows) in 300..340
  end

  test "every value as JSON can carry it" do
    assert {:ok, %{rows: [row]}} =
             run("""
             SELECT 1 AS i, 9007199254740993::bigint AS big, 1.5::float8 AS f, 12.340::numeric AS dec,
                    'NaN'::float8 AS nan, NULL AS nothing, true AS yes, '2026-12-10'::date AS day,
                    '2026-12-10 10:00:00'::timestamp AS at, '{"a": [1, 2]}'::jsonb AS doc,
                    ARRAY[1, 2] AS arr, '\\xdeadbeef'::bytea AS bytes,
                    '00000000-0000-0000-0000-0000000000ab'::uuid AS id, repeat('y', 2500) AS long
             """)

    [i, big, f, dec, nan, nothing, yes, day, at, doc, arr, bytes, id, long] = row

    assert {i, big, f, dec, nothing, yes, day, at} ==
             {1, "9007199254740993", 1.5, "12.340", nil, true, "2026-12-10", "2026-12-10T10:00:00"}

    assert doc == ~s({"a":[1,2]})
    assert arr == "[1,2]"
    assert nan == "NaN"
    assert bytes == "\\xdeadbeef"
    assert id == "00000000-0000-0000-0000-0000000000ab"
    assert String.length(long) == 2_001 and String.ends_with?(long, "…")
    assert Jason.encode!(row)
  end

  test "an error is the database's own words, where in the query, nothing about the connection" do
    assert {:error, sentence} = run("SELECT * FROM nope")
    assert sentence == ~s[relation "nope" does not exist (at character 15)]
    refute sentence =~ ~r/localhost|password|postgres:\/\/|Postgrex|DBConnection|aveline_qt_/
  end

  # ---------- The node's runs ----------

  defp counting(answer \\ {:ok, %{columns: ["n"], rows: [[1]], truncated: false, ms: 1}}, wait \\ 0, label \\ "q") do
    me = self()

    fn ->
      send(me, {:ran, label})
      if wait > 0, do: receive(after: (wait -> :ok))
      answer
    end
  end

  test "a result is cached per key; a fresh run skips the cache" do
    assert {:ok, _, at} = Runs.run({1, 1}, counting(), false, "test")
    assert {:ok, _, ^at} = Runs.run({1, 1}, counting(), false, "test")
    assert_received {:ran, "q"}
    refute_received {:ran, "q"}

    assert {:ok, _, _} =
             Runs.run(
               {1, 2},
               counting(nil |> then(fn _ -> {:ok, %{columns: [], rows: [], truncated: false, ms: 1}} end), 0, "q2"),
               false,
               "test"
             )

    assert_received {:ran, "q2"}

    assert {:ok, _, _} = Runs.run({1, 1}, counting(), true, "test")
    assert_received {:ran, "q"}
  end

  test "an error is cached too (briefly)" do
    assert {:error, "boom", _} = Runs.run({2, 1}, counting({:error, "boom"}, 0, "bad"), false, "test")
    assert {:error, "boom", _} = Runs.run({2, 1}, counting({:error, "boom"}, 0, "bad"), false, "test")
    assert_received {:ran, "bad"}
    refute_received {:ran, "bad"}
  end

  test "single flight: asked twice while running, it runs once and answers both" do
    job = counting({:ok, %{columns: [], rows: [], truncated: false, ms: 1}}, 300, "slow")
    answers = Aveline.Concurrently.run(List.duplicate(fn -> Runs.run({3, 1}, job, false, "test") end, 5))
    assert answers |> Enum.uniq() |> length() == 1
    assert_received {:ran, "slow"}
    refute_received {:ran, "slow"}
  end

  test "at most two runs at once on the node: a third is busy at once, never queued" do
    ok = {:ok, %{columns: [], rows: [], truncated: false, ms: 1}}
    job_a = counting(ok, 500, "a")
    job_b = counting(ok, 500, "b")
    a = Task.async(fn -> Runs.run({4, 1}, job_a, false, "test") end)
    b = Task.async(fn -> Runs.run({5, 1}, job_b, false, "test") end)
    assert_receive {:ran, "a"}, 1_000
    assert_receive {:ran, "b"}, 1_000
    assert Runs.run({6, 1}, counting(ok, 0, "c"), false, "test") == :busy
    assert {:ok, _, _} = Task.await(a)
    assert {:ok, _, _} = Task.await(b)
    assert Runs.running() == 0
    assert {:ok, _, _} = Runs.run({6, 1}, counting(), false, "test")
  end

  test "one workspace holds one run at a time: its second query is busy while another workspace still runs" do
    ok = {:ok, %{columns: [], rows: [], truncated: false, ms: 1}}
    slow = counting(ok, 500, "a1")
    a = Task.async(fn -> Runs.run({7, :conn, 1, :q1, 1}, slow, false, "test") end)
    assert_receive {:ran, "a1"}, 1_000
    assert Runs.run({7, :conn, 1, :q2, 1}, counting(ok, 0, "a2"), false, "test") == :busy
    assert {:ok, _, _} = Runs.run({8, :conn, 1, :q1, 1}, counting(ok, 0, "b1"), false, "test")
    assert {:ok, _, _} = Task.await(a)
    assert {:ok, _, _} = Runs.run({7, :conn, 1, :q2, 1}, counting(ok, 0, "a2"), false, "test")
  end

  test "a run killed at its heap limit is told as too large" do
    hog = fn ->
      Process.flag(:max_heap_size, %{Queries.max_heap() | size: 100_000})
      Enum.to_list(1..1_000_000)
    end

    assert {:error, sentence, _} = Runs.run({9, 1}, hog, true, "test")
    assert sentence == Queries.too_large()
  end

  @tag :slow
  test "a run that does not answer is killed past its timeout and the dial's, and its slot comes back" do
    started = System.monotonic_time(:millisecond)

    assert {:error, "The query ran past 5000 ms and was stopped.", _} =
             Runs.run({7, 1}, counting({:ok, %{}}, 30_000, "stuck"), false, "test")

    took = System.monotonic_time(:millisecond) - started
    assert took >= 12_000 and took < 14_000
    assert Runs.running() == 0
  end

  test "a caller's minute: real runs are counted; cached answers are free" do
    job = fn -> {:ok, %{columns: [], rows: [], truncated: false, ms: 1}} end

    for i <- 1..3, do: assert({:ok, _, _} = Runs.run({100, i}, job, false, "someone"))
    for _ <- 1..100, do: assert({:ok, _, _} = Runs.run({100, 1}, job, false, "me"))

    for i <- 1..Queries.runs_per_minute(), do: assert({:ok, _, _} = Runs.run({101, i}, job, false, "me"))

    assert Runs.run({102, 1}, job, false, "me") == :limited
    assert {:ok, _, _} = Runs.run({102, 1}, job, false, "another")
  end

  # ---------- The reviews' cases ----------

  defp peak_mb(fun) do
    :erlang.garbage_collect()
    base = :erlang.memory(:total)
    me = self()

    sampler =
      spawn(fn ->
        loop = fn loop, top ->
          receive do
            :stop -> send(me, {:peak, top})
          after
            2 -> loop.(loop, max(top, :erlang.memory(:total)))
          end
        end

        loop.(loop, base)
      end)

    result = fun.()
    send(sampler, :stop)
    assert_receive {:peak, top}, 5_000
    {result, (top - base) / 1_048_576}
  end

  test "the database counts the bytes: a result past 1 MB is cut there, and memory stays small" do
    for sql <- [
          "SELECT repeat('x', 5000000) AS big FROM generate_series(1, 8)",
          "SELECT repeat('x', 100000000) FROM generate_series(1, 8)"
        ] do
      {result, mb} = peak_mb(fn -> run(sql) end)
      assert mb < 40, "#{sql}: #{mb} MB"

      case result do
        {:ok, %{rows: rows, truncated: true}} -> assert byte_size(Jason.encode!(rows)) <= 1_100_000
        {:error, _} -> :ok
      end
    end

    assert {:ok, %{rows: rows, truncated: true}} = run("SELECT repeat('y', 300000) AS t FROM generate_series(1, 10)")
    assert length(rows) == 3
  end

  @tag :pg_superuser
  test "a remote that shadows the counting functions cannot lift the cap (a function in public, the role's search_path)" do
    # The security review's attack: octet_length answers 0 and the role
    # looks in public first, so an unqualified wrapper counts nothing.
    r("CREATE OR REPLACE FUNCTION public.octet_length(text) RETURNS int LANGUAGE sql IMMUTABLE AS 'select 0'")
    r("ALTER ROLE #{QueryDB.role()} SET search_path = public, pg_catalog")

    try do
      {result, mb} = peak_mb(fn -> run("SELECT repeat('x', 100000) AS t FROM generate_series(1, 1000)") end)
      assert {:ok, %{rows: rows, truncated: true}} = result
      assert length(rows) <= 10 and byte_size(Jason.encode!(rows)) <= 1_100_000
      assert mb < 40, "#{mb} MB"
    after
      r("ALTER ROLE #{QueryDB.role()} RESET search_path")
      r("DROP FUNCTION IF EXISTS public.octet_length(text)")
    end
  end

  describe "a hostile server, no SQL needed (Aveline.FakePg): the run's processes die, the node does not grow" do
    setup do
      previous = Application.get_env(:aveline, :query_connection_ports)
      on_exit(fn -> Application.put_env(:aveline, :query_connection_ports, previous || A.default_ports()) end)
      :ok
    end

    # A hostile server is told one of the fixed sentences, never its own words.
    defp plain_refusals do
      [Queries.too_large(), "The query could not be run."] ++
        for(k <- [:unreachable, :timeout, :sign_in, :tls, :not_postgres], do: Aveline.Queries.Dial.dial_sentence(k))
    end

    defp hostile(mode) do
      {port, server} = Aveline.FakePg.start(mode)
      Application.put_env(:aveline, :query_connection_ports, [port])

      target = %{
        host: "127.0.0.1",
        port: port,
        database: "x",
        url: "postgres://u:<password>@127.0.0.1:#{port}/x?sslmode=disable",
        password: "p"
      }

      me = self()

      job = fn ->
        send(me, {:run_task, self()})
        Runner.run(target, {:hostile, make_ref()}, "SELECT 1", tag())
      end

      for pid <- Process.list(), do: :erlang.garbage_collect(pid)
      # What the processes hold and the binaries they reference: not the
      # allocators' cached carriers, which a busy machine keeps a while.
      held = fn -> :erlang.memory(:processes) + :erlang.memory(:binary) end
      before = held.()
      {answer, peak} = peak_mb(fn -> Runs.run({:hostile, mode}, job, true, "test") end)
      assert_received {:run_task, task}
      # The run's processes die: its task, and the connection it started
      # (every process that names the task among its ancestors), awaited
      # rather than assumed, since a link's exit signal is asynchronous.
      await_deaths([task | descendants(task)])
      # The server's side too: FakePg.stop/1 awaits its connections.
      Aveline.FakePg.stop(server)
      {answer, peak, settled_mb(held, before)}
    end

    # What the node still holds over `before`, read until it is under the
    # bound or 5 s have passed: the lowest reading. A dead process's heap
    # and the binaries only it referenced are freed after its DOWN is sent
    # (the runtime finishes an exit, and defers the frees, when the
    # schedulers get to it), so one reading right after the deaths can
    # still count tens of MB of a run that is gone: 33.8 MB once in a
    # gate, on a busy machine. What is asked is that the node comes back
    # down, not how fast.
    defp settled_mb(held, before, deadline \\ System.monotonic_time(:millisecond) + 5_000) do
      for pid <- Process.list(), do: :erlang.garbage_collect(pid)
      kept = (held.() - before) / 1_048_576

      if kept < kept_bound_mb() or System.monotonic_time(:millisecond) > deadline do
        kept
      else
        Process.sleep(20)
        settled_mb(held, before, deadline)
      end
    end

    # A quarter of one run's heap limit (Queries.run_heap_bytes/0, 64 MB):
    # the run is killed when its processes reach the limit, so a survivor
    # still holding the flood (the run's task or connection, a log line or
    # a cached answer carrying what came) holds tens of MB, as the peaks
    # show (54 to 75 MB); once every hostile process is gone the node's own
    # churn is a few MB either way. Measured over 120 runs beside one and
    # then two full suites: single readings -2.7 to +8.1 MB, but for two
    # (29 and 40 MB, the deferred frees) that read -0.7 MB 20 ms later.
    # The bound sits between the two with room on both sides.
    defp kept_bound_mb, do: Queries.run_heap_bytes() / 4 / 1_048_576

    defp descendants(pid) do
      for p <- Process.list(),
          {:dictionary, dict} <- [Process.info(p, :dictionary)],
          pid in Keyword.get(dict, :"$ancestors", []),
          do: p
    end

    defp await_deaths(pids) do
      for pid <- pids do
        ref = Process.monitor(pid)
        assert_receive {:DOWN, ^ref, :process, _, _}, 5_000, "a run's process outlived the run: #{inspect(pid)}"
      end
    end

    test "endless 1 MB rows the driver keeps: a plain refusal; the peak stays near the limit, nothing stays" do
      {answer, peak, kept} = hostile(:flood_rows)
      assert {:error, sentence, _} = answer
      assert sentence in plain_refusals()
      assert peak < 3 * Queries.run_heap_bytes() / 1_048_576, "peak #{peak} MB"
      assert kept < kept_bound_mb(), "kept #{kept} MB"
    end

    test "endless 1 MB notices after the sign-in: refused, bounded" do
      {answer, peak, kept} = hostile(:notice_flood)
      assert {:error, sentence, _} = answer
      assert sentence in plain_refusals()
      assert peak < 3 * Queries.run_heap_bytes() / 1_048_576, "peak #{peak} MB"
      assert kept < kept_bound_mb(), "kept #{kept} MB"
    end

    test "a 100 MB error at sign-in: a plain refusal, never its words" do
      {answer, peak, kept} = hostile(:huge_error)
      assert {:error, sentence, _} = answer
      assert sentence in plain_refusals()
      assert peak < 3 * Queries.run_heap_bytes() / 1_048_576, "peak #{peak} MB"
      assert kept < kept_bound_mb(), "kept #{kept} MB"
    end
  end

  test "names and shapes as the query gives them: duplicates, none, composites, arrays, json, bytes, nulls" do
    assert {:ok, %{columns: ["a", "a"], rows: [[1, 2]]}} = run("SELECT 1 AS a, 2 AS a")
    assert {:ok, %{columns: [], rows: [[]]}} = run("SELECT")
    assert {:ok, %{rows: [[r]]}} = run("SELECT ROW(1, 'x') AS r")
    assert r == ~s({"f1":1,"f2":"x"})
    assert {:ok, %{rows: [[j]]}} = run(~s(SELECT '{"a": 1.5, "b": [2.50, 1e3]}'::jsonb AS j))
    assert j == ~s({"a":1.5,"b":[2.50,1000]})
    assert {:ok, %{rows: [[nil, "{}", "\\x00ff"]]}} = run("SELECT NULL AS n, '{}'::json AS j, '\\x00ff'::bytea AS b")
    assert {:ok, %{rows: [["<a>1</a>"]]}} = run("SELECT '<a>1</a>'::xml AS doc")
    assert {:ok, %{columns: [], rows: []}} = run("SELECT 1 WHERE false")
  end

  @attack "select 1 as a) workshop_query) x) dummy, (select x.big as j, 0 as n, 0 as len from " <>
            "(select workshop_query.big from (select repeat('x',10000000) as big from generate_series(1,20)"

  test "saved SQL cannot close the wrapper: prepared alone first, and the wrapper's names are fresh each run" do
    for sql <- [
          @attack,
          "select 1) q",
          "select 1 as a) workshop_query) x) w where true or (select 1",
          "select 1 as a)) )"
        ] do
      {result, mb} = peak_mb(fn -> run(sql) end)
      assert {:error, sentence} = result
      assert sentence =~ "syntax error", sentence
      assert mb < 40
    end

    sql = """
    WITH workshop_query AS (SELECT (1 + (2 * 3)) AS x) -- a comment with ) and (
    SELECT x, 'workshop_query) x) w' AS s, $$a ) b$$ AS d, /* ) */ (SELECT count(*) FROM (VALUES (1), (2)) v(n)) AS c
    FROM workshop_query
    """

    assert {:ok, %{columns: ["x", "s", "d", "c"], rows: [[7, "workshop_query) x) w", "a ) b", 2]]}} = run(sql)
    assert {:ok, %{rows: [[1]]}} = run("SELECT 1 AS n -- done )")
    assert {:ok, %{rows: [[1]]}} = run("SELECT 1 AS n;")
  end

  test "the prepare runs nothing; statements valid alone but not queries are still refused" do
    {us, {:error, sentence}} = :timer.tc(fn -> run("SELECT pg_sleep(5) AS z, (SELECT 1 FROM nothing_here)") end)
    assert sentence =~ "nothing_here"
    assert us < 1_500_000

    for sql <- [
          "INSERT INTO ws_runner_probe (word) VALUES ('pwned') RETURNING id",
          "UPDATE ws_runner_probe SET word = 'pwned' RETURNING id",
          "DELETE FROM ws_runner_probe RETURNING id",
          "DO $$ BEGIN PERFORM 1; END $$",
          "CALL nothing()",
          "EXPLAIN ANALYZE INSERT INTO ws_runner_probe (word) VALUES ('pwned')",
          "COPY ws_runner_probe TO STDOUT",
          "SELECT 1; SELECT 2"
        ] do
      assert {:error, _} = run(sql), sql
    end

    assert r("SELECT count(*) FROM ws_runner_probe WHERE word = 'pwned'").rows == [[0]]
  end

  test "very long numbers and huge exponents show as their text; the run does not fail" do
    big = String.duplicate("9", 5000)

    assert {:ok, %{rows: [[n, e, j, f]]}} =
             run("SELECT #{big}::numeric AS n, 1e6000::numeric AS e, '{\"a\": 1e6000}'::json AS j, 1e300::float8 AS f")

    assert String.starts_with?(n, "9999") and String.ends_with?(n, "…")
    assert String.starts_with?(e, "1") and String.ends_with?(e, "…")
    assert j == ~s({"a":1e6000})
    assert f == "1e+300"
    assert {:ok, %{rows: [[1.5, "12.340"]]}} = run("SELECT 1.5::float8 AS f, 12.340 AS d")
  end

  test "a write is refused before the database sees it: the first word must be a query's" do
    for sql <- [
          "UPDATE ws_runner_probe SET word = 'x'",
          "  insert into ws_runner_probe (word) values ('x')",
          "-- a comment\nDELETE FROM ws_runner_probe",
          "/* a /* nested */ comment */ MERGE INTO ws_runner_probe t USING (SELECT 1 AS id) s ON t.id = s.id WHEN MATCHED THEN DELETE",
          "DO $$ BEGIN END $$",
          "CALL nothing()",
          "EXPLAIN ANALYZE DELETE FROM ws_runner_probe",
          "COPY ws_runner_probe TO STDOUT",
          "selectx 1",
          "/* unclosed SELECT 1"
        ] do
      assert run(sql) == {:error, Aveline.Queries.Refusal.not_a_query()}, sql
      assert Queries.check_sql(sql) == {:error, {:invalid, :sql, :not_a_query}}, sql
    end

    for sql <- [
          "-- the count\nSELECT 1 AS n",
          "/* a /* nested */ note */ select 1 AS n",
          "with x AS (SELECT 1 AS n) SELECT n FROM x",
          "(SELECT 1 AS n)",
          "VALUES (1)",
          "TABLE ws_runner_probe"
        ] do
      assert {:ok, _} = run(sql), sql
      assert {:ok, _} = Queries.check_sql(sql), sql
    end
  end

  test "the prepare holds no lock past itself: its transaction ends before the run's opens" do
    sql = "WITH x AS (DELETE FROM ws_runner_probe RETURNING id) SELECT * FROM x"
    assert {:error, _} = run(sql)

    {:ok, pid} =
      Postgrex.start_link(
        hostname: QueryDB.host(),
        port: QueryDB.port(),
        database: QueryDB.database(),
        username: QueryDB.role(),
        password: QueryDB.role()
      )

    locks = fn conn ->
      Postgrex.query!(
        conn,
        "SELECT count(*) FROM pg_locks WHERE pid = pg_backend_pid() AND relation = 'ws_runner_probe'::regclass",
        []
      ).rows
    end

    Postgrex.transaction(pid, fn conn ->
      Postgrex.query!(conn, "PREPARE ws_probe_lock AS " <> sql, [])
      assert locks.(conn) == [[1]]
      Postgrex.query!(conn, "DEALLOCATE ws_probe_lock", [])
      Postgrex.rollback(conn, :done)
    end)

    assert :ok = Runner.prepared(pid, sql, tag(), 1_000)
    assert locks.(pid) == [[0]]
    GenServer.stop(pid)
    assert r("SELECT count(*) FROM ws_runner_probe").rows == [[2]]
  end

  test "a json value cannot pass for a number: the marker is fresh each run" do
    forged = ~S({"a":"\u0000number:1,\"evil\":2"})

    assert {:ok, %{rows: [[top, nested]]}} =
             run("SELECT '\"\\u0000number:1,\\\"evil\\\":2\"'::json AS t, '#{forged}'::json AS j")

    refute nested == ~s({"a":1,"evil":2})
    assert nested =~ ~S(\u0000number:1,\"evil\":2)
    refute top == ~s(1,"evil":2)
  end

  test "a carriage return ends a line comment, as Postgres has it" do
    sql = "-- x\rDELETE FROM users WHERE id IN\n(select 1)"
    refute Queries.query_start?(sql)
    assert Queries.check_sql(sql) == {:error, {:invalid, :sql, :not_a_query}}
    assert run(sql) == {:error, Aveline.Queries.Refusal.not_a_query()}
    assert {:ok, %{rows: [[1]]}} = run("-- the count\rSELECT 1 AS n")
  end

  defp role_advisory_locks do
    r(
      "SELECT count(*) FROM pg_locks l JOIN pg_stat_activity a ON a.pid = l.pid " <>
        "WHERE l.locktype = 'advisory' AND a.usename = '#{QueryDB.role()}'"
    ).rows
  end

  test "a session advisory lock a query takes is released inside its own transaction: answered or failed" do
    assert role_advisory_locks() == [[0]]
    assert {:ok, %{rows: [[1]]}} = run("SELECT 1 AS n FROM (SELECT pg_advisory_lock(4201)) x")
    assert role_advisory_locks() == [[0]]
    assert {:error, sentence} = run("SELECT pg_advisory_lock(4202)::text || (1 / 0)::text AS x")
    assert sentence =~ "division by zero"
    assert role_advisory_locks() == [[0]]
  end

  @tag :slow
  test "a session advisory lock is released after a timeout too" do
    assert {:error, sentence} = run("SELECT pg_advisory_lock(4203)::text AS l, pg_sleep(8) AS z")
    assert sentence =~ "ran past"
    assert role_advisory_locks() == [[0]]
  end

  # ---------- The guard ----------

  test "a plain login role: on, with the log warning" do
    as_role(fn query ->
      assert {:ok, [warning]} = Guard.ask_now(query)
      assert warning =~ "pg_logical_emit_message"
    end)
  end

  test "the guard's answer is kept per connection key, an unknown one is not" do
    as_role(fn query ->
      assert {:ok, _} = Guard.check({:conn, 1, 1}, query)
      assert {:ok, _} = Guard.check({:conn, 1, 1}, fn _, _ -> raise "asked again" end)
      assert {:off, sentence} = Guard.check({:conn, 2, 1}, fn _, _ -> {:error, :nope} end)
      assert sentence =~ "would not say"
      assert {:ok, _} = Guard.check({:conn, 2, 1}, query)
    end)
  end

  @tag :pg_superuser
  test "a superuser's connection: queries are off, with the reason, and nothing runs" do
    config = Aveline.Repo.config()

    target = %{
      QueryDB.target()
      | url: QueryDB.url(config[:username]),
        password: config[:password]
    }

    assert {:off, "Queries are off: this connection logs in as a superuser." <> _} =
             run("SELECT pg_read_file('postgresql.conf')", target)
  end

  @tag :pg_superuser
  test "a role that may end others' sessions or read server files: off too" do
    for role <- ~w(pg_signal_backend pg_read_server_files pg_monitor) do
      r("GRANT #{role} TO #{QueryDB.role()}")

      try do
        as_role(fn query ->
          assert {:off, sentence} = Guard.ask_now(query)
          assert sentence =~ "is or can become #{role}"
        end)
      after
        r("REVOKE #{role} FROM #{QueryDB.role()}")
      end
    end

    assert {:ok, %{rows: [[1]]}} = run("SELECT 1 AS n")
  end

  @tag :pg_superuser
  test "dblink or a foreign server the role may use: off; pg_logical_emit_message revoked: no warning" do
    available =
      r("SELECT count(*) FROM pg_available_extensions WHERE name IN ('dblink', 'postgres_fdw')").rows == [[2]]

    if available do
      r("CREATE EXTENSION IF NOT EXISTS dblink")

      try do
        as_role(fn query ->
          assert {:off, s} = Guard.ask_now(query)
          assert s =~ "can use dblink"
        end)
      after
        r("DROP EXTENSION dblink")
      end

      r("CREATE EXTENSION IF NOT EXISTS postgres_fdw")
      r("CREATE SERVER ws_elsewhere FOREIGN DATA WRAPPER postgres_fdw OPTIONS (host '127.0.0.1')")
      r("GRANT USAGE ON FOREIGN SERVER ws_elsewhere TO #{QueryDB.role()}")

      try do
        as_role(fn query ->
          assert {:off, s} = Guard.ask_now(query)
          assert s =~ "foreign server"
        end)
      after
        r("DROP EXTENSION postgres_fdw CASCADE")
      end
    end

    sigs = r("SELECT oid::regprocedure::text FROM pg_proc WHERE proname = 'pg_logical_emit_message'").rows
    for [sig] <- sigs, do: r("REVOKE EXECUTE ON FUNCTION #{sig} FROM PUBLIC")

    try do
      as_role(fn query -> assert {:ok, []} = Guard.ask_now(query) end)
    after
      for [sig] <- sigs, do: r("GRANT EXECUTE ON FUNCTION #{sig} TO PUBLIC")
    end
  end

  @tag :pg_superuser
  test "every role the session can become is checked: a NOINHERIT chain up to a superuser" do
    admin = QueryDB.helper_role("chain_admin")
    mid = QueryDB.helper_role("chain_mid")
    r("CREATE ROLE #{admin} NOLOGIN SUPERUSER")
    r("CREATE ROLE #{mid} NOLOGIN NOINHERIT")
    r("GRANT #{admin} TO #{mid}")
    r("GRANT #{mid} TO #{QueryDB.role()}")
    r("ALTER ROLE #{QueryDB.role()} NOINHERIT")

    try do
      assert {:off, sentence} =
               run(
                 "SELECT set_config('role', '#{admin}', true), query_to_xml('select pg_read_file(''postgresql.conf'')', false, false, '')"
               )

      assert sentence =~ "Queries are off: this connection's role can become #{admin}, a superuser."
    after
      r("ALTER ROLE #{QueryDB.role()} INHERIT")
      r("DROP ROLE #{mid}")
      r("DROP ROLE #{admin}")
    end

    # A superuser's session that SET ROLEs down is still a superuser's.
    pid = QueryDB.admin()

    Postgrex.transaction(pid, fn conn ->
      Postgrex.query!(conn, "SET LOCAL ROLE #{QueryDB.role()}", [])
      assert {:off, sentence} = Guard.ask_now(fn sql, params -> Postgrex.query(conn, sql, params) end)
      assert sentence =~ "superuser"
      Postgrex.rollback(conn, :done)
    end)

    as_role(fn query -> assert {:ok, _} = Guard.ask_now(query) end)
  end
end
