defmodule AvelineWeb.Who do
  @moduledoc """
  Pure: data in, data out. Who is reading, in its two forms, from one
  rule so they cannot drift:

    * `shell/2`, the shell's `<meta name="me">`: signed in, username and
      workspaces, **never the email**;
    * `user/2`, the account as its own browser is told it (`/papi/me`, a
      sign-in's answer, a rename's): the same, and its email.
  """
  alias Aveline.Accounts.{Reader, User}
  alias Aveline.Workspaces.{Place, Rules}

  @spec shell(Reader.t() | nil, [Place.t()]) :: map()
  def shell(nil, _places), do: %{signed_in: false, username: nil, workspaces: []}

  def shell(%Reader{username: username}, places),
    do: %{signed_in: true, username: username, workspaces: Enum.map(places, &place/1)}

  @spec user(Reader.t() | User.t(), [Place.t()]) :: map()
  def user(%Reader{email: email, username: username}, places), do: account(email, username, places)
  def user(%User{email: email, username: username}, places), do: account(email, username, places)

  defp account(email, username, places),
    do: %{email: email, username: username, workspaces: Enum.map(places, &place/1)}

  @doc "A workspace as the reader holds it."
  @spec place(Place.t()) :: map()
  def place(%Place{} = p), do: %{id: p.id, slug: p.slug, name: p.name, role: Rules.role_name(p.role)}
end
