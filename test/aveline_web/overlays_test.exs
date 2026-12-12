defmodule AvelineWeb.OverlaysTest do
  @moduledoc """
  Every overlay over the page is in one catalogue
  (`AvelineWeb.Overlays.sites/0`), classified by what opens it: a new one
  (a dialog, the image viewer, a menu's layer) cannot arrive unlisted, and
  none opens by itself.
  """
  use ExUnit.Case, async: true

  alias AvelineWeb.Overlays

  @root Path.expand("../..", __DIR__)

  test "the catalogue is every overlay site in the Elm, each classified once" do
    found = @root |> Overlays.scan() |> MapSet.new()
    sites = Enum.map(Overlays.sites(), &elem(&1, 0))
    catalogued = MapSet.new(sites)

    assert length(sites) == MapSet.size(catalogued), "a site is catalogued twice"

    unclassified = found |> MapSet.difference(catalogued) |> Enum.sort()
    gone = catalogued |> MapSet.difference(found) |> Enum.sort()

    assert unclassified == [],
           "an overlay over the page at a site no one has classified: #{inspect(unclassified)}; " <>
             "add it to AvelineWeb.Overlays.sites/0 (test_support/overlays.ex) with what opens it"

    assert gone == [], "catalogued overlay sites the Elm no longer has: #{inspect(gone)}"
  end

  test "every site is opened by a tap or its address, never by itself" do
    for {site, kind, why} <- Overlays.sites() do
      assert kind in [:tapped, :address], "#{site} is #{inspect(kind)}"
      assert why != "", "#{site} says nothing of what opens it"
    end
  end

  test "the scan sees a dialog call and a fixed, inset-0 class" do
    dir = Path.join(System.tmp_dir!(), "overlays-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(dir, "assets/src/Page"))
    File.mkdir_p!(Path.join(dir, "assets/css/parts"))
    File.write!(Path.join(dir, "assets/css/app.css"), ~s(@import "./parts/a.css";\n))

    File.write!(
      Path.join(dir, "assets/css/parts/a.css"),
      ".x-cover { position: fixed; inset: 0; }\n.x-tip { position: fixed; top: 0; }\n"
    )

    File.write!(Path.join(dir, "assets/src/Page/A.elm"), """
    view model =
        Dialog.view { onClose = Closed } []

    cover model =
        div [ class "x-cover" ] []

    tip model =
        div [ class "x-tip" ] []
    """)

    try do
      assert Enum.sort(Overlays.scan(dir)) == ["assets/src/Page/A.elm:cover", "assets/src/Page/A.elm:view"]
    after
      File.rm_rf!(dir)
    end
  end
end
