defmodule AvelineWeb.DevRoutesTest do
  @moduledoc """
  The development routes are compiled out of every build without
  `:dev_routes`, prod included: a GET that signs anybody in
  (`/dev/login-as/...`) must not exist there at all. `mix test` builds
  with it off, as prod does, so the router here is the one without them.
  """
  use ExUnit.Case, async: true

  test "no dev route is declared in a build without :dev_routes" do
    refute Application.get_env(:aveline, :dev_routes, false)

    for path <- ["/dev/login-as/arie", "/dev/login-as/arie@example.com", "/dev/last-login", "/dev/mailbox"] do
      assert %{plug: AvelineWeb.SpaController, plug_opts: :not_found} =
               Phoenix.Router.route_info(AvelineWeb.Router, "GET", path, ""),
             path
    end

    refute Enum.any?(
             AvelineWeb.Router.__routes__(),
             &(&1.plug in [AvelineWeb.DevController, Plug.Swoosh.MailboxPreview])
           )
  end

  test "prod's config never turns :dev_routes on; only dev's does" do
    refute dev_routes?(Config.Reader.read!("config/config.exs", env: :prod))
    refute dev_routes?(Config.Reader.read!("config/config.exs", env: :test))
    assert dev_routes?(Config.Reader.read!("config/config.exs", env: :dev))
    refute File.read!("config/runtime.exs") =~ "dev_routes"
  end

  defp dev_routes?(config), do: config |> Keyword.get(:aveline, []) |> Keyword.get(:dev_routes, false) == true
end
