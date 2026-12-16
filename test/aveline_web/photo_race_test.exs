defmodule AvelineWeb.PhotoRaceTest do
  @moduledoc """
  Two changes of one person's photo at once, on REAL connections (the
  sandbox's one connection never waits on a lock): the second waits for
  the first at the account's row, one photo is left, and what the pages
  are told last is what there is. The rows are committed, and removed
  after.
  """
  use ExUnit.Case, async: false

  alias Aveline.{Jpegs, Photos, Repo}
  alias Aveline.Accounts.Reader
  alias Aveline.Files.Setting
  alias Aveline.Photos.Store
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag timeout: 60_000

  defp unboxed(fun), do: Sandbox.unboxed_run(Repo, fun)

  setup do
    Aveline.Chat.Limiter.reset()

    made =
      unboxed(fn ->
        ann = AvelineWeb.ChatCase.account("racer")
        %{ann: ann, ws: AvelineWeb.ChatCase.workspace(ann, "racing")}
      end)

    on_exit(fn ->
      unboxed(fn ->
        Repo.query!("DELETE FROM workspaces WHERE id = $1::text::uuid", [made.ws.id])
        Repo.query!("DELETE FROM users WHERE id = $1::text::uuid", [made.ann.id])
      end)
    end)

    made
  end

  defp upload(shade) do
    {:ok, upload} = Photos.Rules.check(Jpegs.photo(shade: shade))
    upload
  end

  defp count(id) do
    %{rows: [[n]]} = Repo.query!("SELECT count(*) FROM user_photos WHERE user_id = $1::text::uuid", [id])
    n
  end

  test "the second waits for the first, and takes its place: one photo, the first's handed back", %{ann: ann} do
    test = self()
    now = DateTime.utc_now()
    first = Map.put(upload(150), :object_key, "u/#{ann.id}/first")

    holder =
      Task.async(fn ->
        unboxed(fn ->
          Repo.transaction(fn ->
            set = Store.set(ann.id, first, now)
            send(test, :held)

            receive do
              :release -> set
            end
          end)
        end)
      end)

    assert_receive :held, 10_000
    waiter = Task.async(fn -> unboxed(fn -> Store.set(ann.id, upload(200), now) end) end)
    await_waiting()
    send(holder.pid, :release)

    assert {:ok, {:ok, {v1, []}}} = Task.await(holder, 30_000)
    assert {:ok, {v2, ["u/" <> _ = dropped]}} = Task.await(waiter, 30_000)
    assert dropped == first.object_key
    assert v2 > v1
    assert unboxed(fn -> {Photos.version(ann.id), count(ann.id)} end) == {v2, 1}
  end

  test "many at once, sets and removes: one photo or none, and the last line heard says which", %{ann: ann, ws: ws} do
    AvelineWeb.Endpoint.subscribe("w:" <> ws.id <> ":lobby")
    reader = %Reader{user_id: ann.id, email: ann.email, username: ann.name, session_id: Ecto.UUID.generate()}
    setting = Setting.database()

    for _round <- 1..5 do
      1..6
      |> Enum.map(fn n ->
        Task.async(fn ->
          unboxed(fn ->
            if rem(n, 3) == 0,
              do: Photos.remove_json(reader, setting),
              else: Photos.set_json(reader, Jpegs.photo(shade: 140 + n), setting, DateTime.utc_now())
          end)
        end)
      end)
      |> Task.await_many(30_000)
      |> Enum.each(&assert({:ok, _} = &1))

      {version, rows} = unboxed(fn -> {Photos.version(ann.id), count(ann.id)} end)
      assert rows == if(version, do: 1, else: 0)
      assert List.last(heard([])) == version
    end
  end

  # Everything told by now: each line is sent before its door answers.
  defp heard(acc) do
    receive do
      %Phoenix.Socket.Broadcast{payload: %{"kind" => "photo", "photo" => v}} -> heard([v | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  # Until Postgres says a session waits for a lock at the account's row.
  defp await_waiting(tries \\ 500)
  defp await_waiting(0), do: flunk("the second never waited")

  defp await_waiting(tries) do
    waiting =
      unboxed(fn ->
        Repo.query!(
          "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock' " <>
            "AND query LIKE '%FROM users WHERE id%FOR NO KEY UPDATE%'",
          []
        ).rows
      end)

    if waiting == [[0]] do
      receive do
      after
        10 -> await_waiting(tries - 1)
      end
    end
  end
end
