defmodule Aveline.Vault do
  @moduledoc """
  Symmetric encryption for secrets we must be able to use (not just
  verify), i.e. a connection's password (PR 6). AES-256-GCM; the key lives
  in the CLOAK_KEY runtime secret (base64, 32 bytes decoded) — never in
  the repo or the database, so a DB dump alone yields ciphertext only.

  The cipher tag ("AES.GCM.V1") is stored with each ciphertext, which
  is what makes key rotation an "add V2, re-encrypt lazily" operation
  instead of a migration crisis.

  Dev/test fall back to a fixed key: nothing real is encrypted there.

  Without a usable CLOAK_KEY in production the instance still starts (no
  crash loop): `usable?/0` is false, and connections answer a sentence
  saying an operator must set it (docs/queries.md, "The key"). A key that
  changed (rotated without re-encrypting) leaves passwords unreadable:
  each connection then says so, and an owner sets its password again.
  """
  use Cloak.Vault, otp_app: :aveline

  require Logger

  @impl GenServer
  def init(config) do
    key =
      case key() do
        {:ok, key} ->
          :persistent_term.put({__MODULE__, :usable}, true)
          key

        {:error, why} ->
          # Never a crash loop: the instance starts, and connections are
          # unavailable with a sentence (Aveline.Queries) until an operator
          # sets the key. The throwaway key below never encrypts anything:
          # every write and read of a password asks `usable?/0` first.
          Logger.error("Aveline.Vault: #{why}. Connections are unavailable until it is set (docs/queries.md).")
          :persistent_term.put({__MODULE__, :usable}, false)
          :crypto.strong_rand_bytes(32)
      end

    config = Keyword.put(config, :ciphers, default: {Cloak.Ciphers.AES.GCM, tag: "AES.GCM.V1", key: key, iv_length: 12})
    {:ok, config}
  end

  @doc "Whether the instance has its key (CLOAK_KEY): passwords may be written and read."
  @spec usable?() :: boolean()
  def usable?, do: :persistent_term.get({__MODULE__, :usable}, false)

  @doc false
  @spec key() :: {:ok, binary()} | {:error, String.t()}
  def key, do: key(System.get_env("CLOAK_KEY"), Application.get_env(:aveline, :env, :dev))

  @doc "The key from CLOAK_KEY's value (dev and test fall back to a fixed, public one)."
  @spec key(String.t() | nil, atom()) :: {:ok, binary()} | {:error, String.t()}
  def key(nil, env) when env in [:dev, :test], do: {:ok, :crypto.hash(:sha256, "aveline-dev-only-cloak-key")}
  def key(nil, _env), do: {:error, "CLOAK_KEY is not set"}

  def key(b64, _env) do
    case Base.decode64(b64) do
      {:ok, key} when byte_size(key) == 32 -> {:ok, key}
      _ -> {:error, "CLOAK_KEY is not base64 of exactly 32 bytes"}
    end
  end
end

defmodule Aveline.Encrypted.Binary do
  @moduledoc "Ecto type: transparent encrypt-on-write / decrypt-on-read via Aveline.Vault."
  use Cloak.Ecto.Binary, vault: Aveline.Vault
end
