defmodule Aveline.ZoneRulesTest do
  use ExUnit.Case, async: true

  alias Aveline.Accounts.ZoneRules

  test "the names browsers say pass as they are" do
    for zone <-
          ~w(UTC Europe/Lisbon America/Argentina/Buenos_Aires America/Port-au-Prince Etc/GMT+9 Etc/GMT-14 EST5EDT GB-Eire),
        do: assert(ZoneRules.clean(zone) == {:ok, zone})

    assert {:ok, _} = ZoneRules.clean("A/" <> String.duplicate("b", ZoneRules.max_bytes() - 2))
  end

  test "anything else is refused, whole" do
    for bad <- [
          nil,
          7,
          %{},
          [],
          "",
          " ",
          "Europe/Lisbon\n",
          " Europe/Lisbon",
          "/Lisbon",
          "Europe/",
          "Europe//Lisbon",
          "a/b/c/d",
          "+05:30",
          "../etc/passwd",
          "<b>x</b>",
          "Éurope/Lisbon",
          "Europe/Lisbon\0",
          <<255>>,
          "A/" <> String.duplicate("b", ZoneRules.max_bytes() - 1)
        ],
        do: assert(ZoneRules.clean(bad) == {:error, :zone_invalid}, inspect(bad))
  end
end
