defmodule Aveline.Photos.Rules do
  @moduledoc """
  Pure: data in, data out. A person's photo (docs/api.md, "A person's
  photo"), the one place it is decided:

    * **what**: a JPEG of exactly `side/0` by `side/0` pixels and
      `max_bytes/0` at most, judged by its length before anything is
      parsed. The page sends it so (it crops and draws it again); no
      other size or kind is a photo. What is kept is not the file sent
      but the one `Aveline.Photos.Jpeg.rebuild/1` writes from it, made
      of the parts a JPEG is drawn from and no others;
    * **which**: an account has one photo at most, served only under the
      version it has now;
    * **whose**: one's own, or someone's who is in a workspace with the
      reader now (the store asks, in the same statement that reads it).
  """

  alias Aveline.Photos.Jpeg

  @side 512
  @max_bytes 200_000

  @type invalid :: {:invalid, :photo, :missing | :too_big | :too_slow | :no_length | :not_a_jpeg | :wrong_size}
  @type refusal :: :not_found | invalid()

  @typedoc "A photo as the store writes it."
  @type upload :: %{content_type: String.t(), width: pos_integer(), height: pos_integer(), bytes: binary()}

  @doc "How many pixels wide and high a photo is."
  @spec side() :: pos_integer()
  def side, do: @side

  @doc "The most bytes a photo may be as it is sent."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc "The length sent, before anything is parsed."
  @spec check_length(non_neg_integer()) :: :ok | {:error, invalid()}
  def check_length(0), do: {:error, {:invalid, :photo, :missing}}
  def check_length(n) when n > @max_bytes, do: {:error, {:invalid, :photo, :too_big}}
  def check_length(_n), do: :ok

  @doc "The file sent as the photo to keep: rebuilt, and the right size; or why not."
  @spec check(binary()) :: {:ok, upload()} | {:error, invalid()}
  def check(bytes) when is_binary(bytes) do
    with :ok <- check_length(byte_size(bytes)),
         {:ok, %{bytes: rebuilt, size: {@side, @side}}} <- Jpeg.rebuild(bytes) do
      {:ok, %{content_type: "image/jpeg", width: @side, height: @side, bytes: rebuilt}}
    else
      {:ok, %{size: _other}} -> {:error, {:invalid, :photo, :wrong_size}}
      {:error, {:invalid, :photo, _}} = refused -> refused
      {:error, _not_one_to_keep} -> {:error, {:invalid, :photo, :not_a_jpeg}}
    end
  end

  @doc "A version named in a path: a positive integer in digits, or nothing here."
  @spec parse_version(term()) :: {:ok, pos_integer()} | {:error, :not_found}
  def parse_version(raw) when is_binary(raw) and byte_size(raw) <= 18 do
    case Integer.parse(raw) do
      {n, ""} when n > 0 -> if(Integer.to_string(n) == raw, do: {:ok, n}, else: {:error, :not_found})
      _ -> {:error, :not_found}
    end
  end

  def parse_version(_raw), do: {:error, :not_found}

  @doc "A person named in a path: their account's id as it is written everywhere, or nothing here."
  @spec parse_person(term()) :: {:ok, Ecto.UUID.t()} | {:error, :not_found}
  def parse_person(raw) do
    case Ecto.UUID.cast(raw) do
      {:ok, ^raw} -> {:ok, raw}
      _ -> {:error, :not_found}
    end
  end
end
