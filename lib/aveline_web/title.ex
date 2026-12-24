defmodule AvelineWeb.Title do
  @moduledoc """
  Pure: data in, data out. The tab's title the shell says (`<title>`), in
  the words the app says once it boots (`Route.title` in
  `assets/src/Route.elm`), so the tab does not change under the reader.

  Inside a workspace: the workspace's name, then the section, and no
  product name ("Oskol · Chat"), since a narrow tab keeps only the start.
  The name is the workspace's name, never its slug, with its first letter
  in upper case ("oskol" is "Oskol"), and is not cut (the browser does
  that). What is open in a section (a thread, a doc, a query,
  a skill) is not in the title.

  Only the door's `conn.assigns.place` gives a name to this module: a
  reader who may not see a workspace never reaches it (`AvelineWeb.Unknown`
  answers them with `not_found/0`, the same bytes as an address that names
  nothing).
  """

  @typedoc "A section's label, as `Workspace.Sections` says it; the settings are no section but have a page."
  @type section :: :chat | :search | :releases | :docs | :queries | :team | :skills | :settings

  @spec home() :: String.t()
  def home, do: "Aveline"

  @spec new_workspace() :: String.t()
  def new_workspace, do: "New workspace · Aveline"

  @spec log_in() :: String.t()
  def log_in, do: "Log in · Aveline"

  @spec join(String.t()) :: String.t()
  def join(name), do: "Join " <> name <> " · Aveline"

  @spec not_found() :: String.t()
  def not_found, do: "Not found · Aveline"

  @doc """
  A workspace's page: `name` is the workspace's, `rest` the address's
  segments under `/w/<slug>`. An address no section owns says the neutral
  "Aveline": whether it names a page is the app's to say (`Route.fromUrl`).
  """
  @spec workspace(String.t(), [String.t()]) :: String.t()
  def workspace(name, rest) do
    case section(rest) do
      {:ok, section} -> capitalized(name) <> " · " <> label(section)
      :none -> home()
    end
  end

  # The name as the tab says it (and only the tab: the stored name and
  # every other place it shows are untouched): its first code point in
  # upper case when that is one code point too, the rest as written. So
  # "oskol" is "Oskol" and "iOS club" is "IOS club"; a digit, an emoji or
  # a sign has no upper case and stays; "ß" (whose upper case is "SS", two
  # code points) stays. `Route.title` (assets/src/Route.elm) has the same
  # rule and the same table.
  defp capitalized(name) do
    with {first, rest} <- String.next_codepoint(name),
         upper = String.upcase(first),
         [_one] <- String.codepoints(upper) do
      upper <> rest
    else
      _ -> name
    end
  end

  @doc "The section an address under a workspace is in (`Workspace.Sections.activeFor`)."
  @spec section([String.t()]) :: {:ok, section()} | :none
  def section([]), do: {:ok, :chat}
  def section(["t", _id]), do: {:ok, :chat}
  def section(["search"]), do: {:ok, :search}
  def section(["releases"]), do: {:ok, :releases}
  def section(["docs", "queries" | _]), do: {:ok, :queries}
  def section(["docs" | _]), do: {:ok, :docs}
  def section(["team"]), do: {:ok, :team}
  def section(["team", _member]), do: {:ok, :team}
  def section(["skills"]), do: {:ok, :skills}
  def section(["skills", _name]), do: {:ok, :skills}
  def section(["settings"]), do: {:ok, :settings}
  # "My agent" is a panel of the settings.
  def section(["agent"]), do: {:ok, :settings}
  def section(_other), do: :none

  @spec label(section()) :: String.t()
  def label(:chat), do: "Chat"
  def label(:search), do: "Search"
  def label(:releases), do: "Releases"
  def label(:docs), do: "Docs"
  def label(:queries), do: "Queries"
  def label(:team), do: "Team"
  def label(:skills), do: "Skills"
  def label(:settings), do: "Settings"
end
