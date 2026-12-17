defmodule Aveline.Accounts.ZoneRules do
  @moduledoc """
  Pure: data in, data out. The name of a time zone as a browser says it
  (`Intl`: `Europe/Lisbon`, `America/Argentina/Buenos_Aires`, `UTC`).

  Only its length and shape are asked. Which names there are, and what
  time it is there, is the reading browser's to know: the server keeps no
  zones, and a name nobody's browser knows shows no time.
  """

  @type refusal :: :zone_invalid

  @max_bytes 64

  @doc "The most bytes a zone's name has."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc "The zone a browser sent, or why it is none. Nothing is trimmed or guessed."
  @spec clean(term()) :: {:ok, String.t()} | {:error, refusal()}
  def clean(zone) when is_binary(zone) and byte_size(zone) <= @max_bytes do
    if zone =~ ~r/\A[A-Za-z][A-Za-z0-9_+-]*(\/[A-Za-z0-9_+-]+){0,2}\z/,
      do: {:ok, zone},
      else: {:error, :zone_invalid}
  end

  def clean(_zone), do: {:error, :zone_invalid}
end
