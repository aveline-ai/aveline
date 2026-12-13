defmodule Aveline.Files.Bucket do
  @moduledoc """
  An S3-compatible bucket the instance keeps file bytes in (Tigris on
  Fly): its name, its endpoint (`https://host[:port]`, no path), its
  region (`auto` on Tigris), the key pair, how a request names the
  bucket (`:virtual`: `<bucket>.<host>`, what Tigris wants for buckets
  made since February 2025; `:path`: `<host>/<bucket>`, for MinIO and
  the test's fake), and how long one request may take. Parsed from the
  environment by `Aveline.BootConfig.files/1`. The keys never print: a
  bucket inspected (a log, a crash report) shows neither.
  """
  @derive {Inspect, except: [:access_key_id, :secret_access_key]}
  @enforce_keys [:name, :endpoint, :region, :access_key_id, :secret_access_key, :addressing, :timeout_ms]
  defstruct @enforce_keys

  @type addressing :: :virtual | :path

  @type t :: %__MODULE__{
          name: String.t(),
          endpoint: URI.t(),
          region: String.t(),
          access_key_id: String.t(),
          secret_access_key: String.t(),
          addressing: addressing(),
          timeout_ms: pos_integer()
        }
end
