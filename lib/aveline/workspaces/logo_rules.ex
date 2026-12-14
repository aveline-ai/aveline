defmodule Aveline.Workspaces.LogoRules do
  @moduledoc """
  Pure: data in, data out. A workspace's logo (docs/api.md, "A
  workspace's logo"), the one place it is decided:

    * **who**: any member reads it; an owner sets and removes it; a
      member at an owner's door is `:owners_only` (the unknown answer);
    * **what**: one file, `max_bytes/0` at most (a chat image's cap),
      judged by its size before a byte is read, then by its bytes
      (`Aveline.Chat.Image.sniff/1`, as a chat image is, with its limits
      on sides and pixels): a PNG, JPEG or WebP. Never the name or the
      type the browser gave it; never SVG, never GIF;
    * **which**: the logo is the newest change's file. It is served only
      under that file's id (its version), so an address of a replaced or
      removed logo names nothing.

  Every clause is exhaustive over the closed sets (`roles`, `actions/0`).
  """

  alias Aveline.Chat.{Image, Rules}
  alias Aveline.Workspaces.LogoChange

  @type role :: :owner | :member
  @type action :: :read | :set | :remove

  @type invalid :: {:invalid, :logo, :missing | :one | :too_big | :not_an_image}
  @type refusal :: :owners_only | :not_found | invalid()

  @typedoc "An image as the store writes it: its sniffed type and size, and its bytes."
  @type upload :: %{content_type: String.t(), width: pos_integer(), height: pos_integer(), bytes: binary()}

  @types ~w(image/png image/jpeg image/webp)

  @doc "The types a logo may be, as sniffed."
  @spec types() :: [String.t()]
  def types, do: @types

  @doc "The most bytes a logo may be: a chat image's cap."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: Rules.max_image_bytes()

  @doc """
  The most bytes a set's whole request body may be: the one image and
  its multipart wrapping, a margin and no more. A body past it is not
  read to its end.
  """
  @spec max_body_bytes() :: pos_integer()
  def max_body_bytes, do: max_bytes() + 500_000

  @doc "Every action there is."
  @spec actions() :: [action()]
  def actions, do: [:read, :set, :remove]

  @doc "Whether someone holding `role` may do `action`."
  @spec may(role(), action()) :: :ok | {:error, :owners_only}
  def may(:owner, :read), do: :ok
  def may(:owner, :set), do: :ok
  def may(:owner, :remove), do: :ok
  def may(:member, :read), do: :ok
  def may(:member, :set), do: {:error, :owners_only}
  def may(:member, :remove), do: {:error, :owners_only}

  @doc "The uploaded files' sizes, before a byte of them is read: exactly one, not empty, within the cap."
  @spec check_sizes([non_neg_integer()]) :: :ok | {:error, invalid()}
  def check_sizes([]), do: {:error, {:invalid, :logo, :missing}}
  def check_sizes([_, _ | _]), do: {:error, {:invalid, :logo, :one}}

  def check_sizes([size]) do
    cond do
      size == 0 -> {:error, {:invalid, :logo, :not_an_image}}
      size > max_bytes() -> {:error, {:invalid, :logo, :too_big}}
      true -> :ok
    end
  end

  @doc "The file by its bytes: a PNG, JPEG or WebP within the image limits, or not a logo."
  @spec check_image(binary()) :: {:ok, upload()} | {:error, invalid()}
  def check_image(bytes) when is_binary(bytes) do
    with :ok <- check_sizes([byte_size(bytes)]),
         {:ok, %{content_type: type} = sniffed} when type in @types <- Image.sniff(bytes) do
      {:ok, Map.put(sniffed, :bytes, bytes)}
    else
      {:error, _} = refused -> refused
      _other -> {:error, {:invalid, :logo, :not_an_image}}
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

  @doc "The logo's version now, from the newest change (nil: no change yet): its file's id, or nil for none."
  @spec current(LogoChange.t() | nil) :: pos_integer() | nil
  def current(nil), do: nil
  def current(%LogoChange{kind: :removed}), do: nil
  def current(%LogoChange{kind: :set, file_id: file_id}), do: file_id

  @doc "Whether `version` is the logo now: only the newest change's file is ever served."
  @spec decide_read(LogoChange.t() | nil, pos_integer()) :: :ok | {:error, :not_found}
  def decide_read(latest, version) do
    if current(latest) == version, do: :ok, else: {:error, :not_found}
  end

  @doc "What removing does: a logo is removed; with none there is nothing to record."
  @spec decide_remove(LogoChange.t() | nil) :: :remove | :unchanged
  def decide_remove(latest), do: if(current(latest) == nil, do: :unchanged, else: :remove)
end
