defmodule AvelineWeb.Who do
  @moduledoc """
  Pure: data in, data out. Who is reading, in its two forms, from one
  rule so they cannot drift:

    * `shell/4`, the shell's `<meta name="me">`: signed in, the account's
      id, username and photo (its version, or null: never bytes),
      workspaces and the instance's sign-up mode (`signup`: `open`,
      `invite` or `closed`, so a signed-out page words itself for it; the
      same for every reader, and no secret), **never the email**;
    * `user/4`, the account as its own browser is told it (`/papi/me`, a
      sign-in's answer, a rename's): the same, its email,
      and the time zone it has (null: none said yet), so that a browser says
      its own only where that differs.
  """
  alias Aveline.Accounts.{Reader, User}
  alias Aveline.SignIn.SignupMode
  alias Aveline.Workspaces.{Place, Rules}

  @spec shell(Reader.t() | nil, [Place.t()], pos_integer() | nil, SignupMode.t()) :: map()
  def shell(nil, _places, _photo, signup),
    do: %{signed_in: false, id: nil, username: nil, photo: nil, workspaces: [], signup: signup_name(signup)}

  def shell(%Reader{user_id: id, username: username}, places, photo, signup),
    do: %{
      signed_in: true,
      id: id,
      username: username,
      photo: photo,
      workspaces: Enum.map(places, &place/1),
      signup: signup_name(signup)
    }

  defp signup_name(:open), do: "open"
  defp signup_name(:invite), do: "invite"
  defp signup_name(:closed), do: "closed"

  @spec user(Reader.t() | User.t(), [Place.t()], pos_integer() | nil, String.t() | nil) :: map()
  def user(%Reader{user_id: id, email: email, username: username}, places, photo, zone),
    do: account(id, email, username, places, photo, zone)

  def user(%User{id: id, email: email, username: username}, places, photo, zone),
    do: account(id, email, username, places, photo, zone)

  defp account(id, email, username, places, photo, zone),
    do: %{id: id, email: email, username: username, photo: photo, zone: zone, workspaces: Enum.map(places, &place/1)}

  @doc """
  A workspace as the reader holds it: `logo` is its logo's version (the
  client reads it at `/papi/workspaces/<slug>/logo/<version>`) or null,
  never bytes; `default` whether `/` opens it for this reader.
  """
  @spec place(Place.t()) :: map()
  def place(%Place{} = p),
    do: %{id: p.id, slug: p.slug, name: p.name, role: Rules.role_name(p.role), logo: p.logo, default: p.default?}
end
