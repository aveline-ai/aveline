defmodule AvelineWeb.Who do
  @moduledoc """
  Pure: data in, data out. Who is reading, in its two forms, from one
  rule so they cannot drift:

    * `shell/3`, the shell's `<meta name="me">`: signed in, username,
      workspaces and the instance's sign-up mode (`signup`: `open`,
      `invite` or `closed`, so a signed-out page words itself for it; the
      same for every reader, and no secret), **never the email**;
    * `user/2`, the account as its own browser is told it (`/papi/me`, a
      sign-in's answer, a rename's): the same, and its email.
  """
  alias Aveline.Accounts.{Reader, User}
  alias Aveline.SignIn.SignupMode
  alias Aveline.Workspaces.{Place, Rules}

  @spec shell(Reader.t() | nil, [Place.t()], SignupMode.t()) :: map()
  def shell(nil, _places, signup), do: %{signed_in: false, username: nil, workspaces: [], signup: signup_name(signup)}

  def shell(%Reader{username: username}, places, signup),
    do: %{signed_in: true, username: username, workspaces: Enum.map(places, &place/1), signup: signup_name(signup)}

  defp signup_name(:open), do: "open"
  defp signup_name(:invite), do: "invite"
  defp signup_name(:closed), do: "closed"

  @spec user(Reader.t() | User.t(), [Place.t()]) :: map()
  def user(%Reader{email: email, username: username}, places), do: account(email, username, places)
  def user(%User{email: email, username: username}, places), do: account(email, username, places)

  defp account(email, username, places),
    do: %{email: email, username: username, workspaces: Enum.map(places, &place/1)}

  @doc """
  A workspace as the reader holds it: `logo` is its logo's version (the
  client reads it at `/papi/workspaces/<slug>/logo/<version>`) or null,
  never bytes; `default` whether `/` opens it for this reader.
  """
  @spec place(Place.t()) :: map()
  def place(%Place{} = p),
    do: %{id: p.id, slug: p.slug, name: p.name, role: Rules.role_name(p.role), logo: p.logo, default: p.default?}
end
