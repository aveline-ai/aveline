defmodule Aveline.Files.Setting do
  @moduledoc """
  Where this instance writes a new file's bytes (`FILE_STORE`):
  `:database` (the default: the row holds them) or `:s3` (the bucket
  does, the row says where). `bucket` is set whenever the bucket's
  settings are all there, whichever store new files go to: a row written
  to the bucket earlier is still read from it, and the mover reads it
  back out (`Aveline.Files.Mover`). With `:s3` it is always set
  (`Aveline.BootConfig.files/1` refuses the boot otherwise).
  """
  @enforce_keys [:store, :bucket]
  defstruct @enforce_keys

  @type store :: :database | :s3

  @type t :: %__MODULE__{store: store(), bucket: Aveline.Files.Bucket.t() | nil}

  @doc "Today's behaviour: every file's bytes in its row, no bucket."
  @spec database() :: t()
  def database, do: %__MODULE__{store: :database, bucket: nil}
end
