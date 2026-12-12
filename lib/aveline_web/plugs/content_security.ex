defmodule AvelineWeb.Plugs.ContentSecurity do
  @moduledoc """
  The shell's Content-Security-Policy (every page the `:browser`
  pipeline serves): only this origin's scripts, styles, fonts, images and
  connections. The Elm client sets styles through the DOM (allowed: CSP
  governs style attributes in markup and `<style>` elements, which the
  shell has none of); a pasted or uploaded image is a `blob:` or `data:`
  URL; the socket is this host's (`ws:`/`wss:`, named because older
  browsers do not count them as 'self'); the chart library is a
  same-origin dynamic import. No frames of it anywhere, no plugins, no
  `<base>` or form elsewhere. The playwright smokes fail on any violation
  (playwright/lib/browser.js).
  """

  @behaviour Plug

  import Plug.Conn

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts), do: put_resp_header(conn, "content-security-policy", policy(conn))

  @doc "The policy for this request (its socket's origin from the request's own host)."
  @spec policy(Plug.Conn.t()) :: String.t()
  def policy(conn) do
    socket = if conn.scheme == :https, do: "wss://", else: "ws://"
    host = host(conn)

    Enum.join(
      [
        "default-src 'self'",
        "script-src 'self'",
        "style-src 'self'",
        "img-src 'self' data: blob:",
        "font-src 'self'",
        "connect-src 'self' " <> socket <> host,
        "manifest-src 'self'",
        "object-src 'none'",
        "base-uri 'self'",
        "form-action 'self'",
        "frame-ancestors 'none'"
      ],
      "; "
    )
  end

  # The host and port the browser used, kept to the characters a host has.
  defp host(conn) do
    port = if conn.port in [80, 443], do: "", else: ":" <> Integer.to_string(conn.port)
    String.replace(conn.host, ~r/[^A-Za-z0-9.\-\[\]:]/, "") <> port
  end
end
