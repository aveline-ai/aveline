defmodule Aveline.UploadDirs do
  @moduledoc """
  Pure: data in, data out. Which upload directories of earlier boots may
  be removed (`Aveline.UploadDirs.Keeper` does it).

  Plug writes each uploaded file under a directory it makes at every
  start, `<temp root>/plug-<eight random characters>`, and removes a file
  when its request ends. A server killed outright leaves its directory,
  and the files in it, for good: plug never looks at an earlier boot's.

  A directory is removed only when all of these hold, so that it is one
  of ours and its server is gone:

    * it is beside this boot's own directory (the temp root plug uses) and
      is not this boot's own;
    * it is named as plug names them, is a real directory (never a link)
      and belongs to the user this server runs as;
    * it holds this app's mark (`marker/0`: a plain file a running server
      writes at start and touches every `beat_ms/0`), so it was made by an
      Aveline that keeps this promise, and not by another program that
      uses plug, nor by an Aveline from before the mark, whose server
      nothing here can tell from a dead one;
    * the mark was last touched more than `stale_s/0` ago: a server that
      runs touches it fifteen times in that long.
  """

  @marker "aveline-node"
  @beat_ms 60_000
  @stale_s 900

  @type seen :: %{
          required(:name) => String.t(),
          required(:type) => atom(),
          required(:uid) => non_neg_integer(),
          required(:marker) => nil | %{type: atom(), mtime: integer()}
        }

  @spec marker() :: String.t()
  def marker, do: @marker

  @spec beat_ms() :: pos_integer()
  def beat_ms, do: @beat_ms

  @spec stale_s() :: pos_integer()
  def stale_s, do: @stale_s

  @doc "Whether a name is one plug gives a boot's upload directory."
  @spec root_name?(String.t()) :: boolean()
  def root_name?(name), do: Regex.match?(~r/\Aplug-[A-Za-z0-9_-]{8}\z/, name)

  @doc """
  Whether what was seen beside this boot's directory (`own`, its name;
  `uid`, this server's user) is an earlier boot's of ours, its server
  gone at `now` (epoch seconds).
  """
  @spec removable?(seen(), String.t(), non_neg_integer(), integer()) :: boolean()
  def removable?(%{name: name, type: :directory, uid: uid, marker: %{type: :regular, mtime: mtime}}, own, uid, now)
      when name != own and is_integer(mtime),
      do: root_name?(name) and now - mtime > @stale_s

  def removable?(_seen, _own, _uid, _now), do: false
end
