defmodule Aveline.Releases.Rules do
  @moduledoc """
  Pure: data in, data out. A workspace's releases (lifted from the
  Workshop's `Workshop.Releases`; docs/api.md, "Releases"): what a release
  entry may hold, what is live (the newest entry beside the commit this
  node runs), and both on the wire. The agent writes an entry after each
  deploy; it is information, never an approval.
  """

  import Aveline.Chat.Json, only: [object: 1]

  alias Aveline.Chat.{Rules, Text}

  @spec max_body() :: pos_integer()
  def max_body, do: 2000
  @spec max_body_bytes() :: pos_integer()
  def max_body_bytes, do: 8000
  @spec max_threads() :: pos_integer()
  def max_threads, do: 10
  @spec page_size() :: pos_integer()
  def page_size, do: 50

  @max_version_digits 9
  # An entry dated more than this past now is refused (a clock or a typo).
  @max_future_ms 600_000
  # 2026-01-01T00:00:00Z: an older time is a typo.
  @earliest_ms 1_767_225_600_000

  defp all_in?(raw, allowed) do
    raw != "" and Enum.all?(Text.graphemes(raw), &Text.contains?(allowed, &1))
  end

  @doc "`v553`: the deploy's label. `{:ok, {label, number}}`."
  @spec check_version(String.t()) :: {:ok, {String.t(), pos_integer()}} | {:error, String.t()}
  def check_version(raw) do
    raw = Text.trim(raw)
    refused = {:error, "A version is v and its number, like v553."}

    case raw do
      "v" <> digits ->
        if all_in?(digits, "0123456789") and Text.length(digits) <= @max_version_digits do
          case Text.parse_int(digits) do
            {:ok, n} when n > 0 -> {:ok, {"v" <> Integer.to_string(n), n}}
            _ -> refused
          end
        else
          refused
        end

      _ ->
        refused
    end
  end

  @doc """
  A full commit: 40 hex characters, or 64 in a SHA-256 repository, kept
  lowercase (the database's `releases_sha` check).
  """
  @spec check_sha(String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def check_sha(raw) do
    sha = raw |> Text.trim() |> Text.lowercase()

    if Text.length(sha) in [40, 64] and all_in?(sha, "0123456789abcdef"),
      do: {:ok, sha},
      else: {:error, "A sha is the full commit: 40 hex characters, or 64."}
  end

  @doc """
  A few plain sentences: trimmed, not empty, at most `max_body/0`
  characters and `max_body_bytes/0` bytes, no NUL. Line breaks stay, as `\\n`.
  """
  @spec check_body(String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def check_body(raw) do
    body = raw |> Rules.newlines() |> Text.trim()

    cond do
      body == "" ->
        {:error, "Say what shipped."}

      Text.contains?(body, <<0>>) ->
        {:error, "That text has a character it cannot hold."}

      Text.length(body) > max_body() or byte_size(body) > max_body_bytes() ->
        {:error, "A release says what shipped in at most #{max_body()} characters."}

      true ->
        {:ok, body}
    end
  end

  @doc """
  The threads that asked: each once, at most `max_threads/0`, each an id
  from 1 to `Aveline.Chat.Rules.max_number/0` (a larger one is refused here,
  never handed to Postgres). That each exists is the handler's.
  """
  @spec check_thread_ids([term()]) :: {:ok, [pos_integer()]} | {:error, String.t()}
  def check_thread_ids(ids) do
    ids = Enum.uniq(ids)

    cond do
      length(ids) > max_threads() ->
        {:error, "A release names at most #{max_threads()} threads."}

      not Enum.all?(ids, &(is_integer(&1) and &1 > 0 and &1 <= Rules.max_number())) ->
        {:error, "A thread id is a number."}

      true ->
        {:ok, ids}
    end
  end

  @doc """
  When it shipped: the agent's ISO 8601 time (`parse_time/1`), else now;
  never more than ten minutes ahead, never before 2026.
  """
  @spec check_time(String.t() | nil, integer()) :: {:ok, integer()} | {:error, String.t()}
  def check_time(nil, now_ms), do: {:ok, now_ms}

  def check_time(text, now_ms) do
    case parse_time(text) do
      {:ok, ms} when ms > now_ms + @max_future_ms -> {:error, "That time is in the future."}
      {:ok, ms} when ms < @earliest_ms -> {:error, "That time is before 2026."}
      {:ok, ms} -> {:ok, ms}
      :error -> {:error, "A time is ISO 8601, like 2026-11-29T12:40:00Z."}
    end
  end

  defp digits(raw, n) do
    if Text.length(raw) == n and all_in?(raw, "0123456789"), do: Text.parse_int(raw), else: :error
  end

  defp leap?(y), do: (rem(y, 4) == 0 and rem(y, 100) != 0) or rem(y, 400) == 0

  defp days_in(y, 2), do: if(leap?(y), do: 29, else: 28)
  defp days_in(_y, m) when m in [4, 6, 9, 11], do: 30
  defp days_in(_y, _m), do: 31

  # Days since 1970-01-01 of a civil date (Howard Hinnant's algorithm).
  defp days_from_civil(y, m, d) do
    y = if m <= 2, do: y - 1, else: y
    era = div(y, 400)
    yoe = y - era * 400
    mp = if m > 2, do: m - 3, else: m + 9
    doy = div(153 * mp + 2, 5) + d - 1
    doe = yoe * 365 + div(yoe, 4) - div(yoe, 100) + doy
    era * 146_097 + doe - 719_468
  end

  # The zone at the end of a time: `Z`, `+HH:MM`, `-HH:MM`, `+HHMM`: the
  # clock before it and the offset in minutes east of UTC.
  defp split_zone(rest) do
    n = Text.length(rest)

    if Text.ends_with?(rest, "Z") or Text.ends_with?(rest, "z") do
      {:ok, {Text.slice(rest, 0, n - 1), 0}}
    else
      colon = Text.slice(rest, n - 6, 6)
      plain = Text.slice(rest, n - 5, 5)

      cond do
        Text.starts_with?(colon, "+") or Text.starts_with?(colon, "-") ->
          case Text.split(Text.slice(colon, 1, 5), ":") do
            [h, m] -> offset(colon, h, m, Text.slice(rest, 0, n - 6))
            _ -> :error
          end

        Text.starts_with?(plain, "+") or Text.starts_with?(plain, "-") ->
          hm = Text.slice(plain, 1, 4)
          offset(plain, Text.slice(hm, 0, 2), Text.slice(hm, 2, 2), Text.slice(rest, 0, n - 5))

        true ->
          :error
      end
    end
  end

  defp offset(signed, h, m, clock) do
    with {:ok, h} <- digits(h, 2),
         {:ok, m} <- digits(m, 2),
         true <- h <= 14 and m < 60 do
      minutes = h * 60 + m
      {:ok, {clock, if(Text.starts_with?(signed, "-"), do: -minutes, else: minutes)}}
    else
      _ -> :error
    end
  end

  # `HH:MM`, `HH:MM:SS` or `HH:MM:SS.fff...` as milliseconds into the day.
  defp parse_clock(clock) do
    {whole, fraction} =
      case Text.split_once(clock, ".") do
        {:ok, {w, f}} -> {w, f}
        :error -> {clock, nil}
      end

    ms =
      case fraction do
        nil ->
          {:ok, 0}

        f ->
          if all_in?(f, "0123456789") and Text.length(f) <= 9,
            do: Text.parse_int(Text.pad_end(Text.slice(f, 0, 3), 3, "0")),
            else: :error
      end

    hms =
      case {Text.split(whole, ":"), fraction} do
        {[h, m], nil} -> {:ok, {h, m, "00"}}
        {[h, m, s], _} -> {:ok, {h, m, s}}
        _ -> :error
      end

    with {:ok, ms} <- ms,
         {:ok, {h, m, s}} <- hms,
         {:ok, h} <- digits(h, 2),
         {:ok, m} <- digits(m, 2),
         {:ok, s} <- digits(s, 2),
         true <- h < 24 and m < 60 and s < 60 do
      {:ok, ((h * 60 + m) * 60 + s) * 1000 + ms}
    else
      _ -> :error
    end
  end

  @doc """
  An ISO 8601 time with its zone, `2026-11-29T12:40:00Z`,
  `2026-11-29T07:40:00.250-05:00` or `2026-11-29 12:40Z`, as epoch
  milliseconds. Anything else (no zone, a bad date) is :error.
  """
  @spec parse_time(term()) :: {:ok, integer()} | :error
  def parse_time(raw) when is_binary(raw) do
    raw = Text.trim(raw)

    split =
      with :error <- Text.split_once(raw, "T"),
           :error <- Text.split_once(raw, "t") do
        Text.split_once(raw, " ")
      end

    with {:ok, {date, rest}} <- split,
         [y, m, d] <- Text.split(date, "-"),
         {:ok, y} <- digits(y, 4),
         {:ok, m} <- digits(m, 2),
         {:ok, d} <- digits(d, 2),
         true <- y >= 1970 and y <= 2999 and m >= 1 and m <= 12 and d >= 1 and d <= days_in(y, m),
         {:ok, {clock, offset_min}} <- split_zone(rest),
         {:ok, day_ms} <- parse_clock(clock) do
      {:ok, days_from_civil(y, m, d) * 86_400_000 + day_ms - offset_min * 60_000}
    else
      _ -> :error
    end
  end

  def parse_time(_), do: :error

  @doc """
  The commit a card's ref names when the card is a deploy's: `deploy-`
  and the full commit id as git prints it: 40 hex characters, or 64 in a
  SHA-256 repository, lowercase (the ref `bin/workshop approval` is given
  for a deploy). nil for any other ref. A deploy card reads as shipping
  once approved, and as live once a release with that commit is recorded.
  """
  @spec deploy_sha(term()) :: String.t() | nil
  def deploy_sha("deploy-" <> sha) do
    if Text.length(sha) in [40, 64] and all_in?(sha, "0123456789abcdef"), do: sha
  end

  def deploy_sha(_ref), do: nil

  @doc "The running build's commit as a node reports it: a full sha, else nil."
  @spec build(String.t()) :: String.t() | nil
  def build(raw) do
    case check_sha(raw) do
      {:ok, sha} -> sha
      _ -> nil
    end
  end

  @doc """
  What is live, as this node sees it: the newest entry's version, commit
  and time; the commit this node runs (nil: not known); whether the two
  are one commit; and whether the running build is one no entry speaks
  for (known, and not the newest entry's commit).
  """
  @spec live(map() | nil, String.t() | nil) :: map()
  def live(newest, build) do
    sha = newest && newest.sha
    matches = build != nil and build == sha

    %{
      version: newest && newest.version,
      sha: sha,
      shipped_ms: newest && newest.shipped_ms,
      build: build,
      matches: matches,
      unrecorded: build != nil and not matches
    }
  end

  @doc "`{version, sha, shipped_at_ms, build_sha, matches, unrecorded}`."
  @spec live_json(map()) :: Jason.OrderedObject.t()
  def live_json(live) do
    object([
      {"version", live.version},
      {"sha", live.sha},
      {"shipped_at_ms", live.shipped_ms},
      {"build_sha", live.build},
      {"matches", live.matches},
      {"unrecorded", live.unrecorded}
    ])
  end

  @doc """
  `{id, version, sha, body, threads: [{id, title}], links: [{kind, key,
  title}], shipped_at_ms, live}`: `links` the docs, views and saved
  queries its words reference that exist now (docs/workshop.md, "Docs in
  the chat").
  """
  @spec release_json(map(), boolean(), boolean()) :: Jason.OrderedObject.t()
  def release_json(release, live?, people? \\ true) do
    object(
      [
        {"id", release.id},
        {"version", release.version},
        {"sha", release.sha},
        {"body", release.body},
        {"threads", Enum.map(release.threads, &object([{"id", &1.id}, {"title", &1.title}]))},
        {"shipped_at_ms", release.shipped_ms},
        {"live", live?},
        # Who recorded it (docs/api.md, "Who wrote it"): always an agent.
        {"recorded_by", recorded_by_json(Map.get(release, :recorded_by))},
        # The client's short form of the same: `{kind, name}`, the agent's
        # kind (`deployer` or `builder`) and the name it signs with.
        {"by", by_json(Map.get(release, :recorded_by))}
      ] ++
        if(people?,
          # People's alone: an agent reads the words as written, never a
          # title a member may have written since.
          do: [{"links", Enum.map(Map.get(release, :links, []), &Aveline.Chat.Wire.link_json/1)}],
          else: []
        )
    )
  end

  @doc """
  A page: `{live, releases, more}`. `more` is the next page's cursor (the
  last entry's number) or nil. Only the newest entry of all can be live,
  so only the first page marks one.
  """
  @spec page_fields([map()], integer() | nil, map(), boolean(), boolean()) :: [{String.t(), term()}]
  def page_fields(page, more, live, first_page?, people? \\ true) do
    [
      {"live", live_json(live)},
      {"releases",
       page
       |> Enum.with_index()
       |> Enum.map(fn {r, i} ->
         release_json(r, first_page? and i == 0 and live.matches, people?)
       end)},
      {"more", more}
    ]
  end

  defp by_json(nil), do: nil
  defp by_json(writer), do: object([{"kind", writer.kind}, {"name", signed_name(writer)}])

  defp signed_name(%{kind: "deployer"}), do: Aveline.Chat.Wire.agent_label()
  defp signed_name(writer), do: Map.get(writer, :name)

  defp recorded_by_json(nil), do: nil

  defp recorded_by_json(writer) do
    object([{"kind", "agent"}, {"name", signed_name(writer)} | Aveline.Chat.Wire.writer_fields(writer)])
  end
end
