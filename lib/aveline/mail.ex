defmodule Aveline.Mail do
  @moduledoc """
  The only mail Aveline sends: a sign-in, with a link and the same sign-in
  as a six-digit code under it (the mail often opens on another device
  than the one waiting).

  `sign_in/4` builds it (the words are decided here, once);
  `dispatch/2` hands it to a supervised task, so the request that asked
  does no mail work (its time says nothing about the address);
  `deliver/2` posts it and never raises: a failure is logged without the
  address or the token, and the asker's answer was the same anyway.
  In development the link and code are also logged and kept for
  `GET /dev/last-login`.
  """
  require Logger
  import Swoosh.Email

  alias Aveline.Mail.LastLogin
  alias Aveline.Mailer

  @subject "Sign in to Aveline"

  @spec subject() :: String.t()
  def subject, do: @subject

  @doc "The sign-in mail to `to`: `link` opens `/login/<token>`, `code` is six digits."
  @spec sign_in(String.t(), String.t(), String.t(), %{from: String.t(), stream: String.t() | nil}) ::
          Swoosh.Email.t()
  def sign_in(to, link, code, %{from: from, stream: stream}) do
    new()
    |> to(to)
    |> from({"Aveline", from})
    |> subject(@subject)
    |> text_body(text(link, code))
    |> html_body(html(link, code))
    |> then(fn email -> if stream, do: put_provider_option(email, :message_stream, stream), else: email end)
  end

  @doc "Post a sign-in mail off the request, in a task under `Aveline.TaskSupervisor`."
  @spec dispatch(Swoosh.Email.t(), %{link: String.t(), code: String.t()}) :: :ok
  def dispatch(email, secrets) do
    {:ok, _pid} = Task.Supervisor.start_child(Aveline.TaskSupervisor, fn -> deliver(email, secrets) end)
    :ok
  end

  @doc "Post a sign-in mail. `:ok`, or `:error` (logged with neither address nor token)."
  @spec deliver(Swoosh.Email.t(), %{link: String.t(), code: String.t()}) :: :ok | :error
  def deliver(email, %{link: link, code: code}) do
    [{_name, address}] = email.to
    LastLogin.put(%{email: address, link: link, code: code})

    if Application.get_env(:aveline, Mailer, [])[:adapter] == Swoosh.Adapters.Local do
      # The one place a link may be logged: development, to click it.
      Logger.info("SIGN-IN for #{address}: #{link} (code #{spaced(code)})")
    end

    case Mailer.deliver(email) do
      {:ok, _} ->
        :ok

      {:error, :mail_off} ->
        Logger.warning("sign-in mail not sent: no mail is configured (Aveline.Release.sign_in_link/2)")
        :error

      {:error, reason} ->
        Logger.error("sign-in mail failed: #{failure(reason)}")
        :error
    end
  rescue
    error ->
      Logger.error("sign-in mail failed: #{inspect(error.__struct__)}")
      :error
  end

  # The kind of failure only: an adapter's error can quote the message.
  defp failure({kind, _detail}) when is_atom(kind) or is_integer(kind), do: inspect(kind)
  defp failure(kind) when is_atom(kind), do: inspect(kind)
  defp failure(_other), do: "unexpected answer"

  # "482 913" reads back off a screen; "482913" does not.
  defp spaced(<<first::binary-size(3), rest::binary-size(3)>>), do: first <> " " <> rest

  defp text(link, code) do
    """
    Tap to sign in to Aveline:

    #{link}

    Or enter this code: #{spaced(code)}

    Both work for 15 minutes. If you didn't ask for this, ignore it.
    """
  end

  # Mail clients read no stylesheet, so this piece of HTML carries its
  # colours inline: the light theme's ink and page (01-tokens.css).
  defp html(link, code) do
    """
    <div style="font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:16px;line-height:1.5;color:#23262e;max-width:480px">
      <p style="margin:0 0 24px">Tap to sign in to Aveline.</p>
      <p style="margin:0 0 24px">
        <a href="#{link}" style="display:inline-block;background:#23262e;color:#fafafa;text-decoration:none;padding:14px 28px;border-radius:8px;font-weight:600">Sign in</a>
      </p>
      <p style="margin:0 0 8px">Or enter this code:</p>
      <p style="margin:0 0 24px;font-size:28px;font-weight:700;letter-spacing:4px">#{spaced(code)}</p>
      <p style="margin:0;color:#5a5f6b">Both work for 15 minutes. If you didn't ask for this, ignore it.</p>
    </div>
    """
  end
end
