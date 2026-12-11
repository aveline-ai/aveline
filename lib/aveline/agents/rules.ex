defmodule Aveline.Agents.Rules do
  @moduledoc """
  Pure: data in, data out. Who an agent key is, and what an agent may do
  (docs/agents.md; lifted from the Workshop's `Workshop.Agents` and the
  door rules of `Workshop.Handlers.Agent`):

    * **a key** is `wsa_` and 32 random bytes as base64url (47
      characters), shown once when minted and kept only as its sha256; a
      header that is not `Bearer <a key of that shape>` is never looked up;
    * **a route says which kinds it admits** (`:both`, `:builder`, or the
      default, the deployer alone), and a builder at a deployer's door is
      refused by name (403: it is no stranger), never told 404;
    * **minting** the workspace's deployer key is an owner's act (a member
      is told the address is not there); the new key replaces the old.
  """

  @prefix "wsa_"
  @key_bytes 32

  @type kind :: String.t()
  @type route_kinds :: :both | :builder | :deployer
  @type gate_refusal :: :deployer_only | :builder_only

  @doc "What a key starts with."
  @spec prefix() :: String.t()
  def prefix, do: @prefix

  @doc "How many random bytes a key holds."
  @spec key_bytes() :: pos_integer()
  def key_bytes, do: @key_bytes

  @doc "A key from random bytes: `wsa_` and the bytes as base64url."
  @spec key_from_bytes(binary()) :: String.t()
  def key_from_bytes(<<_::binary-size(@key_bytes)>> = bytes), do: @prefix <> Base.url_encode64(bytes, padding: false)

  @doc "The key from an `Authorization` header: `Bearer <key>` of a key's shape, else nil."
  @spec bearer(term()) :: String.t() | nil
  def bearer("Bearer " <> key), do: if(minted_shape?(key), do: key)
  def bearer(_), do: nil

  @doc "Whether a presented key has a minted key's shape (only those are looked up)."
  @spec minted_shape?(term()) :: boolean()
  def minted_shape?(@prefix <> rest = key) when byte_size(key) == 47,
    do: match?({:ok, <<_::binary-size(@key_bytes)>>}, Base.url_decode64(rest, padding: false))

  def minted_shape?(_), do: false

  @doc "The last four characters of a key: what a page may show of it."
  @spec suffix(String.t()) :: String.t()
  def suffix(key) when is_binary(key), do: String.slice(key, -4, 4)

  @doc """
  The kind gate: whether an agent of `kind` may use a route that admits
  `route_kinds` (an unmarked route is the deployer's alone).
  """
  @spec gate(route_kinds() | nil, kind()) :: :ok | {:error, gate_refusal()}
  def gate(:both, _kind), do: :ok
  def gate(:builder, "builder"), do: :ok
  def gate(:builder, "deployer"), do: {:error, :builder_only}
  def gate(:deployer, "deployer"), do: :ok
  def gate(:deployer, "builder"), do: {:error, :deployer_only}
  def gate(nil, kind), do: gate(:deployer, kind)

  @doc "Who may mint or rotate a workspace's deployer key: an owner."
  @spec may_mint?(Aveline.Workspaces.Rules.role()) :: boolean()
  def may_mint?(:owner), do: true
  def may_mint?(:member), do: false

  @doc "The name an agent signs with: \"Agent\" for the deployer, \"<username>'s agent\" for a builder."
  @spec name(kind(), String.t() | nil) :: String.t()
  def name("deployer", _username), do: "Agent"
  def name("builder", username), do: (username || "Someone") <> "'s agent"
end
