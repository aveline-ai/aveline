defmodule Aveline.Limiter.Bucket do
  @moduledoc "One rate bucket: a key, how many uses a window allows, and the window."
  @enforce_keys [:key, :limit, :window_s]
  defstruct [:key, :limit, :window_s]

  @type t :: %__MODULE__{key: String.t(), limit: pos_integer(), window_s: pos_integer()}
end
