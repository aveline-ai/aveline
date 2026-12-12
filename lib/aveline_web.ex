defmodule AvelineWeb do
  @moduledoc """
  The web edge: `use AvelineWeb, :controller` and `:router`. There are no
  LiveViews and no components: the one HTML document is
  `AvelineWeb.Shell`, and every other answer is JSON
  (`AvelineWeb.Envelope`).
  """

  @spec static_paths() :: [String.t()]
  def static_paths,
    do: ~w(assets fonts images vendor favicon.ico favicon.svg favicon-96x96.png apple-touch-icon.png
           site.webmanifest web-app-manifest-192x192.png web-app-manifest-512x512.png logo.svg robots.txt)

  @spec router() :: Macro.t()
  def router do
    quote do
      use Phoenix.Router, helpers: false
      import Plug.Conn
      import Phoenix.Controller
    end
  end

  @spec controller() :: Macro.t()
  def controller do
    quote do
      use Phoenix.Controller, formats: [:html, :json]
      import Plug.Conn
    end
  end

  defmacro __using__(which) when is_atom(which), do: apply(__MODULE__, which, [])
end
