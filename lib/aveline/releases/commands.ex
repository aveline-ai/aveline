defmodule Aveline.Releases.Commands do
  @moduledoc """
  Pure: data in, data out. The parse and decide steps of `POST
  agent/releases` (`Aveline.Releases`; docs/api.md, "Releases"): the body
  as a typed command or a reason (`Aveline.Chat.Refusal`), checked in the
  order the door always answered (the shape, the version, the sha, the
  words, the threads, the time), then the release to write once the
  threads it names are known to be this workspace's.

      parse_post(body, now_ms)        -> %PostRelease{} | refusal      pure
      the agent's view of each thread  -> [boolean()]                  load (IO)
      decide_post(cmd, found)          -> %PostRelease{} | refusal      pure
      Store.Releases.put_release(...)  -> the row (an upsert by version) write
  """

  alias Aveline.Releases.Rules

  defmodule PostRelease do
    @moduledoc "A deploy's entry as the deployer sends it, checked."
    @enforce_keys [:version, :number, :sha, :text, :thread_ids, :shipped_ms]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            version: String.t(),
            number: pos_integer(),
            sha: String.t(),
            text: String.t(),
            thread_ids: [pos_integer()],
            shipped_ms: integer()
          }
  end

  @doc "`{version, sha, text, thread_ids?, shipped_at?}`, each of its type and in shape."
  @spec parse_post(term(), integer()) :: {:ok, PostRelease.t()} | {:error, Rules.refusal()}
  def parse_post(body, now_ms) do
    with {:ok, {version, sha, text, thread_ids, shipped_at}} <- decode(body),
         {:ok, {version, number}} <- Rules.check_version(version),
         {:ok, sha} <- Rules.check_sha(sha),
         {:ok, text} <- Rules.check_body(text),
         {:ok, thread_ids} <- Rules.check_thread_ids(thread_ids),
         {:ok, shipped_ms} <- Rules.check_time(shipped_at, now_ms) do
      {:ok,
       %PostRelease{
         version: version,
         number: number,
         sha: sha,
         text: text,
         thread_ids: thread_ids,
         shipped_ms: shipped_ms
       }}
    end
  end

  defp decode(%{"version" => version, "sha" => sha, "text" => text} = body)
       when is_binary(version) and is_binary(sha) and is_binary(text) do
    thread_ids = Map.get(body, "thread_ids", [])
    shipped_at = Map.get(body, "shipped_at")

    if is_list(thread_ids) and Enum.all?(thread_ids, &is_integer/1) and (is_nil(shipped_at) or is_binary(shipped_at)),
      do: {:ok, {version, sha, text, thread_ids, shipped_at}},
      else: {:error, {:invalid, :release, :shape}}
  end

  defp decode(_), do: {:error, {:invalid, :release, :shape}}

  @doc "The release to write, once the load found whether each thread it names is the agent's to see."
  @spec decide_post(PostRelease.t(), [boolean()]) :: {:ok, PostRelease.t()} | {:error, Rules.refusal()}
  def decide_post(%PostRelease{} = release, found) do
    if Enum.all?(found), do: {:ok, release}, else: {:error, {:invalid, :release, :no_thread}}
  end
end
