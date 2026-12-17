defmodule AvelineWeb.Envelope do
  @moduledoc """
  Pure: data in, data out. The one JSON envelope every `/papi` answer
  speaks:

      {"ok": true, ...payload}
      {"ok": false, "error": {"code": "...", "message": "..."}}

  `explain/1` is the only place a refusal becomes a status, a code and the
  sentence a person reads: every reason a door can return has its clause
  here, and a reason without one crashes in a test.
  """

  @type reason ::
          :not_an_address
          | :dead
          | :wrong_code
          | :signup_closed
          | :signed_out
          | :username_taken
          | Aveline.Accounts.UsernameRules.refusal()
          | Aveline.Workspaces.Rules.refusal()
          | :slug_taken
          | :workspace_cap
          | :workspace_rate
          | :default_rate
          | :news_rate
          | :zone_invalid
          | :zone_rate
          | :csrf
          | :not_found

  @doc "A success: `ok` and the payload's fields."
  @spec ok(map()) :: {200, iodata()}
  def ok(payload) when is_map(payload), do: {200, Jason.encode_to_iodata!(Map.put(payload, :ok, true))}

  @doc "A refusal: its status and body."
  @spec error(reason()) :: {pos_integer(), iodata()}
  def error(reason) do
    {status, code, message} = explain(reason)
    {status, Jason.encode_to_iodata!(%{ok: false, error: %{code: code, message: message}})}
  end

  @dead "That sign-in link has expired. Ask for a new one."

  @spec explain(reason()) :: {pos_integer(), String.t(), String.t()}
  def explain(:not_an_address), do: invalid("That doesn't look like an email address")
  # Expired, spent, never issued, another browser's, out of tries: one sentence.
  def explain(:dead), do: invalid(@dead)
  def explain(:wrong_code), do: invalid("That code is not right. Check the mail, or ask for a new one.")
  def explain(:signup_closed), do: {422, "signup_closed", "Sign-up is closed on this instance."}
  def explain(:signed_out), do: {401, "signed_out", "Log in first."}
  def explain(:username_taken), do: invalid("That name is taken.")
  def explain(:blank), do: invalid("Pick a username first")
  def explain(:too_long), do: invalid("Usernames are 24 characters at most")
  def explain(:too_short), do: invalid("Usernames are 3 characters at least")
  def explain(:unprintable), do: invalid("A username can't have that character in it")
  def explain(:has_at), do: invalid("A username can't have @ in it")
  def explain(:site_voice), do: invalid("That name is taken by the site itself")
  def explain(:name_blank), do: invalid("Give the workspace a name")
  def explain(:name_too_long), do: invalid("A workspace name is 80 characters at most")
  def explain(:name_unprintable), do: invalid("A workspace name can't have that character in it")

  def explain(:slug_invalid),
    do: invalid("An address is lowercase letters, digits and dashes, starting with a letter or digit")

  def explain(:slug_taken), do: {409, "slug_taken", "That address is taken. Pick another."}

  def explain(:workspace_cap),
    do: {422, "workspace_cap", "You have made 20 workspaces, the most one account may."}

  def explain(:workspace_rate),
    do: {429, "rate_limited", "That is five new workspaces this hour. Try again in a while."}

  def explain(:default_rate), do: {429, "rate_limited", "That's a lot at once. Try again in a minute."}
  def explain(:news_rate), do: {429, "rate_limited", "That's a lot at once. Try again in a minute."}
  def explain(:zone_rate), do: {429, "rate_limited", "That's a lot at once. Try again in a while."}
  def explain(:zone_invalid), do: invalid("That is not the name of a time zone")
  def explain(:csrf), do: {403, "csrf", "This page was open a while. Try again."}
  def explain(:not_found), do: {404, "not_found", "Nothing is here."}

  defp invalid(message), do: {422, "validation_failed", message}
end
