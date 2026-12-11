defmodule AvelineWeb.Shell do
  @moduledoc """
  Pure: data in, data out. The one HTML document: the shell the Elm app
  boots into, with what the server has to say in its head:

    * `csrf`: the page's CSRF token (none on the unknown page, so two of
      them for one reader are byte-equal: `AvelineWeb.Unknown`);
    * `me`: who is reading (`AvelineWeb.Who`): signed in, username,
      workspaces; **never the email**, since a page is HTML a cache or a
      saved copy can keep;
    * `scheme`: light, dark or device on `<html data-theme>`, so the first
      frame is right;
    * `login`: only on the page a mailed link opens, what its token names.

  It is the reader's own page: served `private, no-store` (the controller).
  """

  @type assigns :: %{
          required(:title) => String.t(),
          required(:me) => map() | nil,
          required(:csrf) => String.t() | nil,
          required(:scheme) => String.t(),
          required(:login) => map() | nil,
          required(:no_index) => boolean(),
          required(:css) => String.t(),
          required(:js) => String.t()
        }

  @spec render(assigns()) :: iodata()
  def render(a) do
    [
      "<!DOCTYPE html>\n<html lang=\"en\" data-theme=\"",
      escape(a.scheme),
      "\">\n<head>\n",
      "<meta charset=\"utf-8\">\n",
      "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n",
      "<meta name=\"referrer\" content=\"no-referrer\">\n",
      meta("csrf-token", a.csrf),
      meta("scheme", a.scheme),
      meta("me", a.me && Jason.encode!(a.me)),
      meta("login", a.login && Jason.encode!(a.login)),
      meta("robots", if(a.no_index, do: "noindex")),
      "<title>",
      escape(a.title),
      "</title>\n",
      "<link rel=\"icon\" href=\"/favicon.ico\" sizes=\"32x32\">\n",
      "<link rel=\"icon\" href=\"/favicon.svg\" type=\"image/svg+xml\">\n",
      "<link rel=\"apple-touch-icon\" href=\"/apple-touch-icon.png\">\n",
      "<link rel=\"manifest\" href=\"/site.webmanifest\">\n",
      for font <- ~w(ibm-plex-sans-latin-400 ibm-plex-sans-latin-500 ibm-plex-sans-latin-600) do
        ["<link rel=\"preload\" href=\"/fonts/", font, ".woff2\" as=\"font\" type=\"font/woff2\" crossorigin>\n"]
      end,
      "<link rel=\"stylesheet\" href=\"",
      escape(a.css),
      "\">\n<script defer src=\"",
      escape(a.js),
      "\"></script>\n</head>\n<body>\n",
      # What the app replaces on boot, and what a reader with no
      # JavaScript keeps: the bar with the mark, the same box the app
      # draws (`Ui.Shell`), so nothing moves when the app takes over.
      "<div id=\"elm-app\"><header class=\"av-bar\"><a href=\"/\" class=\"av-mark\" aria-label=\"Aveline home\">",
      "<img src=\"/favicon.svg\" width=\"24\" height=\"24\" alt=\"\"><span class=\"av-mark-word\">Aveline</span></a></header></div>\n",
      "</body>\n</html>\n"
    ]
  end

  @doc "The reader's scheme from the `avl_scheme` cookie app.js keeps: light unless it says dark or device."
  @spec scheme(term()) :: String.t()
  def scheme("dark"), do: "dark"
  def scheme("device"), do: "device"
  def scheme(_other), do: "light"

  defp meta(_name, nil), do: []
  defp meta(name, content), do: ["<meta name=\"", name, "\" content=\"", escape(content), "\">\n"]

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
